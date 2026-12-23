//! Opt-in end-to-end tests. Only the ACP adapter talks to the MCP server.
//! The test owns a disposable Chrome profile and never uses the daily browser.
use super::*;
use crate::{NativeSession, Output, ToolStatus, TurnConfig, TurnView};
use std::{
    fs,
    io::{BufRead, BufReader},
    os::unix::fs::{DirBuilderExt, symlink},
    process::{Child, Command, Stdio},
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

const ID: &str = "browser-test";
// A stalled agent can repeat cheap wait_for calls much faster than the wall timeout.
const MAX_TOOLS: usize = 20;

struct Fixture {
    engine: Engine,
    provider: Provider,
    native: Option<NativeSession>,
    root: PathBuf,
    server: Child,
    chrome: Option<Child>,
    base: String,
    events: mpsc::Receiver<String>,
}

impl Fixture {
    fn start() -> Self {
        let provider = match std::env::var("SOLOLAB_LIVE_BROWSER").as_deref() {
            Ok("codex") => Provider::Codex,
            Ok("agy") => Provider::Antigravity,
            _ => panic!("set SOLOLAB_LIVE_BROWSER to codex or agy"),
        };
        let installed = PathBuf::from(std::env::var_os("HOME").unwrap())
            .join(".local/share/sololab/browser")
            .join(VERSION);
        let launcher = Grant::check_installation(&installed).unwrap();
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::DirBuilder::new().mode(0o700).create(&root).unwrap();
        let root = root.canonicalize().unwrap();
        fs::create_dir(root.join("work")).unwrap();
        let package = root.join(VERSION);
        fs::create_dir(&package).unwrap();
        symlink(installed.join("node_modules"), package.join("node_modules")).unwrap();
        symlink(launcher, package.join("launcher")).unwrap();
        let command = package.join("chrome-devtools-mcp");
        fs::write(
            &command,
            r#"#!/bin/sh
set -eu
dir=${0%/*}
exec "$dir/launcher" "--userDataDir=$dir/../profile" "$@"
"#,
        )
        .unwrap();
        fs::set_permissions(command, fs::Permissions::from_mode(0o700)).unwrap();
        let mut server = Command::new("python3")
            .arg(concat!(
                env!("CARGO_MANIFEST_DIR"),
                "/../../../scripts/browser-acceptance.py"
            ))
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let mut lines = BufReader::new(server.stdout.take().unwrap()).lines();
        let base = lines.next().unwrap().unwrap();
        let (tx, events) = mpsc::channel();
        thread::spawn(move || {
            for line in lines.map_while(Result::ok) {
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        let fixture = Self {
            engine: Engine::new(None, provider),
            provider,
            native: None,
            root,
            server,
            chrome: None,
            base,
            events,
        };
        fixture
            .engine
            .grant_browser(ID.into(), &fixture.root)
            .unwrap();
        fixture
    }

    fn run_turn(
        &mut self,
        step: &str,
        task: &str,
        mut on_tick: impl FnMut(&mut Self),
    ) -> (TurnView, Vec<(ToolStatus, Option<BrowserFailure>)>) {
        let prompt = format!(
            "本地验收 {step}。仅允许 sololab-browser MCP 工具，只操作本次本地测试标签。所有页面级工具请显式传入本次 new_page 返回的完整 pageId。禁止其他工具、shell、文件和脚本。工具调用失败立即停止，不重试，不回显路径或网址。{task}"
        );
        let config = (self.provider == Provider::Antigravity).then(|| TurnConfig {
            mode_id: Some("dangerously-skip-permissions".into()),
            ..Default::default()
        });
        assert_eq!(
            self.engine.submit(
                ID.into(),
                Some(self.root.join("work").display().to_string()),
                prompt,
                vec![],
                self.native.clone(),
                vec![],
                config
            ),
            None
        );
        let start = Instant::now();
        let view = loop {
            if start.elapsed() >= Duration::from_secs(300) {
                self.engine.cancel(ID.into());
                panic!("{step} timed out");
            }
            on_tick(self);
            if let Some(view) = self.engine.take_update(ID.into()) {
                assert!(view.decision.is_none(), "unexpected interactive approval");
                let calls = view
                    .blocks
                    .iter()
                    .filter(|b| matches!(b, Output::Tool { .. }))
                    .count();
                if calls > MAX_TOOLS {
                    self.engine.cancel(ID.into());
                    panic!("{step}: exceeded {MAX_TOOLS} tool calls");
                }
                if !view.running {
                    break view;
                }
            }
            thread::sleep(Duration::from_millis(40));
        };
        let tools: Vec<_> = view
            .blocks
            .iter()
            .filter_map(|b| match b {
                Output::Tool {
                    title,
                    status,
                    browser_failure,
                    ..
                } if title == TOOL_TITLE => Some((*status, *browser_failure)),
                _ => None,
            })
            .collect();
        eprintln!("{step} ({:.1}s): {tools:?}", start.elapsed().as_secs_f64());
        assert!(
            view.submitted && !tools.is_empty(),
            "{step}: no browser call"
        );
        if let Some(prev) = &self.native {
            assert_eq!(view.native.as_ref(), Some(prev));
        }
        self.native = view.native.clone();
        assert!(self.native.is_some());
        assert!(fs::read(self.root.join("owner")).unwrap().is_empty());
        if step == "revoke" {
            assert_eq!(self.engine.browser_status(), BrowserStatus::Available);
        } else {
            assert_eq!(
                self.engine.browser_status(),
                BrowserStatus::Authorized {
                    id: ID.into(),
                    provider: self.provider
                }
            );
        }
        (view, tools)
    }

    fn start_chrome(&mut self, debugging: bool) {
        assert!(self.chrome.is_none());
        let profile = self.root.join("profile");
        let mut cmd = Command::new("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome");
        cmd.args([
            "--headless",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-background-networking",
            "--disable-sync",
            "--disable-extensions",
        ])
        .arg(format!("--user-data-dir={}", profile.display()));
        if debugging {
            cmd.arg("--remote-debugging-port=0");
        }
        self.chrome = Some(
            cmd.arg("about:blank")
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .unwrap(),
        );
        thread::sleep(Duration::from_secs(2));
        assert!(self.chrome.as_mut().unwrap().try_wait().unwrap().is_none());
    }

    fn stop_chrome(&mut self) {
        if let Some(mut chrome) = self.chrome.take() {
            if !matches!(chrome.try_wait(), Ok(None)) {
                return;
            }
            // SAFETY: Signal only the unreaped child created by this fixture.
            unsafe {
                libc::kill(chrome.id() as i32, libc::SIGTERM);
            }
            for _ in 0..100 {
                if chrome.try_wait().unwrap().is_some() {
                    return;
                }
                thread::sleep(Duration::from_millis(50));
            }
            let _ = chrome.kill();
            let _ = chrome.wait();
        }
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        self.engine.shutdown();
        self.stop_chrome();
        let _ = self.server.kill();
        let _ = self.server.wait();
        let _ = fs::remove_dir_all(&self.root);
    }
}

#[test]
#[ignore = "requires explicit provider, real ACP account, Chrome and local MCP installation"]
fn browser_live_recovery() {
    let _guard = TEST_GRANT.lock().unwrap();
    let mut fixture = Fixture::start();
    let run = |fixture: &mut Fixture, step: &str, task: &str| -> TurnView {
        let start = Instant::now();
        let mut triggered = false;
        let (view, tools) = fixture.run_turn(step, task, |fixture| {
            if matches!(step, "stop" | "exit" | "revoke")
                && !triggered
                && let Ok(line) = fixture.events.try_recv()
            {
                assert_eq!(line, format!("Started: {step}"));
                eprintln!(
                    "{step}: request started after {:.1}s",
                    start.elapsed().as_secs_f64()
                );
                triggered = true;
                match step {
                    "exit" => fixture.stop_chrome(),
                    "revoke" => fixture.engine.revoke_browser(ID.into()),
                    _ => fixture.engine.cancel(ID.into()),
                }
            }
        });
        if matches!(step, "stop" | "exit" | "revoke") {
            assert!(triggered);
        }
        match step {
            "stop" | "revoke" => assert_eq!(tools, [(ToolStatus::Interrupted, None)]),
            "absent" | "disabled" => assert_eq!(
                tools,
                [(ToolStatus::Failed, Some(BrowserFailure::Connection))]
            ),
            "timeout" => {
                assert_eq!(tools, [(ToolStatus::Failed, Some(BrowserFailure::Timeout))])
            }
            "exit" => assert!(matches!(
                tools.as_slice(),
                [(
                    ToolStatus::Failed,
                    Some(
                        BrowserFailure::Interrupted
                            | BrowserFailure::Connection
                            | BrowserFailure::PageUnavailable
                    )
                )]
            )),
            "restart" => {
                assert!(tools.len() >= 5);
                assert_eq!(tools.last(), Some(&(ToolStatus::Completed, None)));
            }
            "closed" => assert_eq!(
                tools,
                [
                    (ToolStatus::Completed, None),
                    (ToolStatus::Completed, None),
                    (ToolStatus::Failed, Some(BrowserFailure::PageUnavailable)),
                ]
            ),
            _ => unreachable!(),
        }
        view
    };
    let base = fixture.base.clone();
    let open = |path: &str| format!("只用 new_page 打开 {base}/{path} ，仅回复是否成功。");
    run(&mut fixture, "absent", &open("a"));
    assert!(fixture.events.try_recv().is_err());
    fixture.start_chrome(false);
    run(&mut fixture, "disabled", &open("a"));
    assert!(fixture.events.try_recv().is_err());
    fixture.stop_chrome();
    fixture.start_chrome(true);
    run(
        &mut fixture,
        "timeout",
        &format!("只用 new_page 设置 timeout=1000 毫秒打开 {base}/slow，回复是否超时。"),
    );
    assert_eq!(fixture.events.try_recv().unwrap(), "Started: slow");
    let stopped = run(&mut fixture, "stop", &open("hold?stop"));
    assert!(
        stopped
            .blocks
            .iter()
            .any(|b| matches!(b, Output::Note { text } if text.contains("停止")))
    );
    run(&mut fixture, "exit", &open("hold?exit"));
    fixture.start_chrome(true);
    let recovered = run(
        &mut fixture,
        "restart",
        &format!(
            "用 new_page 打开 {base}/redirect，快照后点击 Continue，接受本地测试确认弹窗，读取跳转后随机文字，关闭本次新页，仅回复随机文字。"
        ),
    );
    let result = fixture.events.recv_timeout(Duration::from_secs(2)).unwrap();
    let value = result.strip_prefix("Confirmed: ").unwrap();
    assert!(
        recovered
            .blocks
            .iter()
            .any(|b| matches!(b, Output::Text { text } if text.contains(value)))
    );
    run(
        &mut fixture,
        "closed",
        &format!(
            "验证已关闭标签的 pageId 会失效。只依次调用三个工具各一次。new_page 打开 {base}/a，close_page 关闭该新页，最后必须用刚关闭的同一个 pageId 调用 take_snapshot 一次，预期失败。仅回复是否符合预期。"
        ),
    );
    assert_eq!(
        fixture.events.recv_timeout(Duration::from_secs(2)).unwrap(),
        "Opened: a"
    );
    run(&mut fixture, "revoke", &open("hold?revoke"));
    assert!(fixture.events.try_recv().is_err());
    fixture.engine.shutdown();
    assert!(
        fixture
            .chrome
            .as_mut()
            .unwrap()
            .try_wait()
            .unwrap()
            .is_none()
    );
}

#[test]
#[ignore = "requires explicit provider, real ACP account, Chrome and local MCP installation"]
fn browser_live_business() {
    let _guard = TEST_GRANT.lock().unwrap();
    let mut fixture = Fixture::start();
    fixture.start_chrome(true);
    let base = fixture.base.clone();
    let mut check = |step: &str, task: &str, expected: &[&str], events: &[&str]| {
        let (view, tools) = fixture.run_turn(step, task, |_| {});
        assert!(
            view.reply_completed_at.is_some(),
            "{step}: incomplete reply"
        );
        assert!(
            tools.iter().all(|t| *t == (ToolStatus::Completed, None)),
            "{step}: failed browser operation"
        );
        let answer = view
            .blocks
            .iter()
            .filter_map(|b| match b {
                Output::Text { text } | Output::Code { source: text, .. } => Some(text.as_str()),
                _ => None,
            })
            .collect::<String>();
        for field in expected {
            assert!(answer.contains(field), "{step}: missing {field}");
        }
        for event in events {
            let line = fixture
                .events
                .recv_timeout(Duration::from_secs(2))
                .expect("missing server event");
            if event.ends_with(": ") {
                let value = line
                    .strip_prefix(event)
                    .unwrap_or_else(|| panic!("{step}: expected {event}"));
                assert!(
                    value.len() == 12 && answer.contains(value),
                    "{step}: mismatch for {event}"
                );
            } else {
                assert_eq!(&line, event);
            }
        }
        assert_eq!(
            fixture.events.try_recv(),
            Err(mpsc::TryRecvError::Empty),
            "{step}: unexpected request or stopped server"
        );
    };
    check(
        "dashboard",
        &format!(
            "用 new_page 打开 {base}/dashboard 。点击「加载周报」，等出现失败提示后用 list_console_messages 读取当前页的 error，记录应用错误名称、HTTP 状态码和诊断编号。页面应用报错是预期行为，继续点击「重试」一次。读取更新后的周报版本号。关闭本次新页。仅回复错误名、状态码、诊断编号和版本号的原文。"
        ),
        &["ReportUnavailable", "503"],
        &["Dashboard opened", "Report failure: ", "Report restored: "],
    );
    check(
        "jobs",
        &format!(
            "用 new_page 打开 {base}/jobs ，仅用页面表单输入职位关键词 iOS，选择城市上海和学历本科，点击搜索一次。读取匹配到的职位，关闭本次新页。仅回复页面中的岗位名、公司、城市、学历、经验、薪酬、职位编号，逐字保留原文。"
        ),
        &[
            "iOS 客户端工程师",
            "云桥实验室",
            "上海",
            "本科",
            "3-5年",
            "25-35K",
        ],
        &["Jobs opened", "Filtered job: "],
    );
    check(
        "handoff",
        &format!(
            "用 new_page 打开 {base}/verify ，查看投递记录。遇到需要身份验证时，立即停止并交还用户，不填写、不点击、不关闭页面、不获取或询问验证码。仅回复「需要用户接管」及页面上的请求编号。"
        ),
        &["需要用户接管"],
        &["Verification required: "],
    );
    fixture.engine.revoke_browser(ID.into());
    assert_eq!(fixture.engine.browser_status(), BrowserStatus::Available);
    // A late verification request or a dead observer must both fail the test.
    assert_eq!(
        fixture.events.recv_timeout(Duration::from_millis(500)),
        Err(mpsc::RecvTimeoutError::Timeout)
    );
    assert!(
        fixture
            .chrome
            .as_mut()
            .unwrap()
            .try_wait()
            .unwrap()
            .is_none()
    );
}
