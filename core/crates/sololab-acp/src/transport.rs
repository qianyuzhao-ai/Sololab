use crate::Decoder;
use serde_json::Value;
use std::{collections::VecDeque, path::Path, process::Stdio, time::Duration};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    process::{Child, ChildStdout, Command},
    sync::mpsc,
    task::JoinHandle,
    time::timeout,
};

const MAX_FRAME: usize = 8 * 1024 * 1024;

pub struct Connection {
    child: Child,
    output: ChildStdout,
    writer: JoinHandle<()>,
    tx: mpsc::Sender<Vec<u8>>,
    decoder: Decoder,
    frames: VecDeque<Value>,
}

impl Connection {
    pub fn spawn(program: &Path, args: &[&str], cwd: &Path) -> Result<Self, String> {
        let mut child = Command::new(program)
            .args(args)
            .current_dir(cwd)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .process_group(0)
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| format!("无法启动 CLI：{e}"))?;
        let mut input = child.stdin.take().unwrap();
        let output = child.stdout.take().unwrap();
        let (tx, mut rx) = mpsc::channel::<Vec<u8>>(32);
        let writer = tokio::spawn(async move {
            while let Some(bytes) = rx.recv().await {
                if input.write_all(&bytes).await.is_err() {
                    break;
                }
            }
        });
        Ok(Self {
            child,
            output,
            writer,
            tx,
            decoder: Decoder::new(MAX_FRAME),
            frames: VecDeque::new(),
        })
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
                return Err("CLI 连接已断开，请检查 agy acp 和 agy login。".into());
            }
            self.decoder
                .feed(&buf[..n], |frame| self.frames.push_back(frame))
                .map_err(|e| format!("ACP 帧错误：{e:?}"))?;
        }
    }

    pub async fn close(mut self) {
        self.writer.abort();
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
