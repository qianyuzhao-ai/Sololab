use crate::Decoder;
use serde_json::Value;
use std::{
    collections::VecDeque,
    path::Path,
    process::Stdio,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    process::{Child, ChildStdout, Command},
    sync::mpsc,
    task::JoinHandle,
    time::timeout,
};

const MAX_FRAME: usize = 8 * 1024 * 1024;
const MAX_STDERR_BYTES: usize = 16 * 1024;

pub struct Connection {
    child: Child,
    output: ChildStdout,
    writer: JoinHandle<()>,
    stderr_reader: JoinHandle<()>,
    stderr_buf: Arc<Mutex<Vec<u8>>>,
    tx: mpsc::Sender<Vec<u8>>,
    decoder: Decoder,
    frames: VecDeque<Value>,
}

impl Connection {
    pub fn spawn(program: &Path, args: &[&str], cwd: &Path) -> Result<Self, String> {
        Self::spawn_with_env(program, args, cwd, &[])
    }

    pub fn spawn_with_env(
        program: &Path,
        args: &[&str],
        cwd: &Path,
        env: &[(&str, &str)],
    ) -> Result<Self, String> {
        let mut child = Command::new(program)
            .envs(env.iter().copied())
            .args(args)
            .current_dir(cwd)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .process_group(0)
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| format!("无法启动 CLI：{e}"))?;
        let mut input = child.stdin.take().unwrap();
        let output = child.stdout.take().unwrap();
        let mut err_stream = child.stderr.take().unwrap();
        let (tx, mut rx) = mpsc::channel::<Vec<u8>>(32);
        let writer = tokio::spawn(async move {
            while let Some(bytes) = rx.recv().await {
                if input.write_all(&bytes).await.is_err() {
                    break;
                }
            }
        });
        let stderr_buf = Arc::new(Mutex::new(Vec::new()));
        let stderr_target = stderr_buf.clone();
        let stderr_reader = tokio::spawn(async move {
            let mut chunk = [0u8; 2048];
            while let Ok(n) = err_stream.read(&mut chunk).await {
                if n == 0 {
                    break;
                }
                let mut guard = stderr_target.lock().unwrap();
                let incoming = &chunk[..n];
                if incoming.len() >= MAX_STDERR_BYTES {
                    guard.clear();
                    guard.extend_from_slice(&incoming[incoming.len() - MAX_STDERR_BYTES..]);
                } else {
                    let overflow = (guard.len() + incoming.len()).saturating_sub(MAX_STDERR_BYTES);
                    if overflow > 0 {
                        guard.drain(..overflow);
                    }
                    guard.extend_from_slice(incoming);
                }
            }
        });
        Ok(Self {
            child,
            output,
            writer,
            stderr_reader,
            stderr_buf,
            tx,
            decoder: Decoder::new(MAX_FRAME),
            frames: VecDeque::new(),
        })
    }

    pub fn stderr_tail(&self) -> Option<String> {
        let guard = self.stderr_buf.lock().unwrap();
        if guard.is_empty() {
            return None;
        }
        let text = String::from_utf8_lossy(&guard).trim().to_owned();
        (!text.is_empty()).then_some(text)
    }

    pub fn send(&self, mut frame: Value) -> Result<(), String> {
        frame["jsonrpc"] = "2.0".into();
        let mut data = serde_json::to_vec(&frame).map_err(|e| e.to_string())?;
        if data.len() > MAX_FRAME {
            return Err("ACP 请求过大".into());
        }
        data.push(b'\n');
        self.tx
            .try_send(data)
            .map_err(|_| "CLI 写入通道不可用".to_owned())
    }

    // All partial reads live on the connection, so select! can cancel this future.
    pub async fn receive(&mut self) -> Result<Value, String> {
        let mut buf = [0; 8192];
        loop {
            if let Some(frame) = self.frames.pop_front() {
                return Ok(frame);
            }
            let n = tokio::select! {
                n = self.output.read(&mut buf) => n.map_err(|e| e.to_string())?,
                _ = &mut self.writer => return Err("CLI 输入管道已关闭".into())
            };
            if n == 0 {
                std::mem::replace(&mut self.decoder, Decoder::new(MAX_FRAME))
                    .finish()
                    .map_err(|_| "ACP 帧不完整".to_owned())?;
                return Err("CLI 连接已断开，请检查 ACP 入口和 CLI 登录状态。".into());
            }
            self.decoder
                .feed(&buf[..n], |frame| self.frames.push_back(frame))
                .map_err(|e| format!("ACP 帧错误：{e:?}"))?;
        }
    }

    pub fn process_group(&self) -> u32 {
        self.child.id().expect("ACP child has not been reaped")
    }

    pub fn group_exited(pid: u32) -> bool {
        // Signal zero only checks existence. EPERM is not evidence of exit.
        (2..=i32::MAX as u32).contains(&pid)
            && unsafe { libc::kill(-(pid as i32), 0) } == -1
            && std::io::Error::last_os_error().raw_os_error() == Some(libc::ESRCH)
    }

    pub async fn close_verified(self) -> bool {
        let pid = self.process_group();
        self.close().await;
        // Do not signal a numeric group again after reaping its leader.
        for _ in 0..40 {
            if Self::group_exited(pid) {
                return true;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        Self::group_exited(pid)
    }

    pub async fn close(mut self) {
        self.writer.abort();
        self.stderr_reader.abort();
        if let Some(pid) = self.child.id() {
            // SAFETY: the child is unreaped and was spawned as its own group leader.
            unsafe {
                libc::kill(-(pid as i32), libc::SIGTERM);
            }
            if timeout(Duration::from_secs(1), self.child.wait())
                .await
                .is_err()
            {
                // SAFETY: the group still belongs to our unreaped child.
                unsafe {
                    libc::kill(-(pid as i32), libc::SIGKILL);
                }
                let _ = self.child.wait().await;
            }
        }
    }
}
