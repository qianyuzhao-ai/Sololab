//! A session owns the grant. An injected connection keeps it alive during teardown.
mod failure;
pub(crate) use failure::BrowserCall;
pub use failure::BrowserFailure;

use super::{Engine, Provider};
use serde_json::{Value, json};
use std::{
    fs::{File, OpenOptions},
    io::{Read, Seek, Write},
    os::unix::fs::{OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum BrowserStatus {
    Available,
    Authorized { id: String, provider: Provider },
    Releasing { id: String, provider: Provider },
    Unconfirmed,
}

const VERSION: &str = "1.17.0";
const MCP_SOURCE: &str = "node_modules/chrome-devtools-mcp/out/Default/gen/src";
static STATUS: Mutex<BrowserStatus> = Mutex::new(BrowserStatus::Available);
const WARNING: &str = "尚未确认旧浏览器连接已释放，请关闭 Chrome 远程调试并检查旧进程。";

pub(crate) struct Grant {
    package: PathBuf,
    // A crash leaves the last injected ACP process group in the locked file.
    marker: File,
}

impl Grant {
    fn check_installation(package: &Path) -> Result<PathBuf, String> {
        let command = package.join("chrome-devtools-mcp");
        let executable = |path: &Path| {
            path.is_absolute()
                && path
                    .metadata()
                    .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        };
        if !executable(&command)
            || !package
                .join("node_modules/.bin/chrome-devtools-mcp")
                .is_file()
        {
            return Err("浏览器服务缺失或安装不完整。请在 SoloLab 仓库根目录运行 ./scripts/install-browser-mcp.sh 后重试。".into());
        }
        // A pre-adaptation installation can reuse a closed tab's number for
        // a different page after reconnecting. Do not silently fall back to it.
        let source = package.join(MCP_SOURCE);
        if !source.join("sololab-page-id.mjs").is_file()
            || !std::fs::read_to_string(source.join("McpContext.js"))
                .is_ok_and(|s| s.contains("from './sololab-page-id.mjs'"))
        {
            return Err("Chrome 服务缺少跨轮页面编号支持。请在 SoloLab 仓库根目录重新运行 ./scripts/install-browser-mcp.sh。".into());
        }
        // Never execute a CLI to probe it.
        let node = package.join("node-path");
        if node.exists()
            && !std::fs::read_to_string(node).is_ok_and(|s| executable(Path::new(s.trim_end())))
        {
            return Err("找不到安装时使用的 Node.js。请恢复 Node.js 后重新运行 ./scripts/install-browser-mcp.sh。".into());
        }
        Ok(command)
    }

    fn acquire(dir: &Path, id: String, provider: Provider) -> Result<Arc<Self>, String> {
        let mut status = STATUS.lock().unwrap();
        match &*status {
            BrowserStatus::Authorized { id, .. } | BrowserStatus::Releasing { id, .. } => {
                return Err(format!("Chrome 正由会话 {id} 占用或释放中。"));
            }
            _ => {}
        }
        let package = dir.join(VERSION);
        Self::check_installation(&package)?;
        let mut marker = OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(dir.join("owner"))
            .map_err(|e| format!("无法打开浏览器占用记录：{e}"))?;
        marker
            .try_lock()
            .map_err(|_| "其他应用实例正在占用 Chrome。")?;
        let mut previous = String::new();
        marker.read_to_string(&mut previous).map_err(|_| WARNING)?;
        if !previous.is_empty()
            && !previous
                .parse()
                .is_ok_and(sololab_acp::Connection::group_exited)
        {
            *status = BrowserStatus::Unconfirmed;
            return Err(WARNING.into());
        }
        *status = BrowserStatus::Authorized { id, provider };
        Ok(Arc::new(Self { package, marker }))
    }

    pub fn servers(&self, pid: u32) -> Result<Value, String> {
        if !matches!(*STATUS.lock().unwrap(), BrowserStatus::Authorized { .. }) {
            return Err(WARNING.into());
        }
        // A grant can span many ACP connections and outlive an installation.
        let command = Self::check_installation(&self.package)?;
        let mut file = &self.marker;
        file.rewind()
            .and_then(|_| file.set_len(0))
            .and_then(|_| write!(file, "{pid}"))
            .and_then(|_| file.sync_data())
            .map_err(|_| "无法记录浏览器进程组，已停止授权。")?;
        Ok(json!([{"name":"sololab-browser","command": command,
            "args":["--autoConnect","--no-usage-statistics","--no-performance-crux",
                    "--redactNetworkHeaders","--no-javascript-evaluation","--no-category-network"],
            "env":[]}]))
    }

    pub fn released(&self, confirmed: bool) {
        let mut status = STATUS.lock().unwrap();
        if *status != BrowserStatus::Unconfirmed && (!confirmed || self.marker.set_len(0).is_err())
        {
            *status = BrowserStatus::Unconfirmed;
        }
    }

    pub fn revoke(self: Arc<Self>) {
        let mut status = STATUS.lock().unwrap();
        if let BrowserStatus::Authorized { id, provider } = &*status {
            *status = BrowserStatus::Releasing {
                id: id.clone(),
                provider: *provider,
            };
        }
    }
}

impl Drop for Grant {
    fn drop(&mut self) {
        let mut status = STATUS.lock().unwrap();
        let _ = self.marker.unlock();
        if *status != BrowserStatus::Unconfirmed {
            *status = BrowserStatus::Available;
        }
    }
}

pub fn compatible(provider: Provider, info: &Value) -> bool {
    let (name, version) = match provider {
        Provider::Codex => ("@agentclientprotocol/codex-acp", "2.16.1"),
        Provider::Antigravity => ("Antigravity ACP Server", "1.6.2"),
        _ => return false,
    };
    info["name"] == name && info["version"] == version
}

#[uniffi::export]
impl Engine {
    pub fn browser_status(&self) -> BrowserStatus {
        STATUS.lock().unwrap().clone()
    }

    pub fn authorize_browser(&self, id: String) -> Option<String> {
        let Some(home) = std::env::var_os("HOME") else {
            return Some("无法定位用户主目录。".into());
        };
        self.grant_browser(
            id,
            &PathBuf::from(home).join(".local/share/sololab/browser"),
        )
        .err()
    }

    pub fn revoke_browser(&self, id: String) {
        if let Some(s) = self.sessions.lock().unwrap().get_mut(&id)
            && let Some(grant) = s.browser.take()
        {
            grant.revoke();
            let mut state = s.state.lock().unwrap();
            if state.view.running && !state.cancel_requested {
                state.cancel_requested = s.commands.try_send(super::Command::Cancel).is_ok();
            }
        }
    }
}

impl Engine {
    fn grant_browser(&self, id: String, dir: &Path) -> Result<(), String> {
        let program = self.program.as_ref().map_err(Clone::clone)?;
        if !matches!(program.provider, Provider::Antigravity | Provider::Codex)
            || id.trim().is_empty()
        {
            return Err("仅支持已验证的 Codex 和反重力会话。".into());
        }
        let mut sessions = self.sessions.lock().unwrap();
        if let Some(s) = sessions.get(&id) {
            if s.state.lock().unwrap().view.running {
                return Err("请等待当前轮次结束。".into());
            }
            if s.browser.is_some() && self.browser_status() == BrowserStatus::Unconfirmed {
                return Err(WARNING.into());
            }
            if s.browser.is_some() {
                return Ok(());
            }
        }
        let grant = Grant::acquire(dir, id.clone(), program.provider)?;
        sessions
            .entry(id)
            .or_insert_with(|| self.start_session(program))
            .browser = Some(grant);
        Ok(())
    }
}

#[cfg(test)]
mod live;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{NativeSession, TurnView};
    use std::{fs, thread, time::Duration};

    fn finished(engine: &Engine, id: &str) -> TurnView {
        for _ in 0..500 {
            if let Some(view) = engine.take_update(id.into())
                && !view.running
            {
                return view;
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("turn did not finish")
    }

    #[test]
    fn browser_lifecycle_across_engines() {
        let dir = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        fs::create_dir_all(dir.join(VERSION)).unwrap();
        let dir = dir.canonicalize().unwrap();
        let mock = dir.join("mock-acp");
        fs::write(&mock,r#"#!/usr/bin/env python3
import json, sys, os, time
for line in sys.stdin:
    req=json.loads(line)
    method=req['method']
    result={}
    if method=='initialize':
        version='unknown' if os.path.exists('unknown') else '2.16.1'
        result={'protocolVersion':1,'agentCapabilities':{'loadSession':True},
                'agentInfo':{'name':'@agentclientprotocol/codex-acp','version':version}}
    elif method in ('session/new','session/load'):
        with open('requests','a') as out: out.write(line)
        result={'sessionId':'original'}
    elif method=='session/prompt':
        if os.path.exists('orphan'):
            import signal
            if not os.fork():
                signal.signal(signal.SIGTERM,signal.SIG_IGN)
                open('ready','w').close()
                for _ in range(1000):
                    if not os.path.exists('orphan'): break
                    time.sleep(.01)
                os._exit(0)
            while not os.path.exists('ready'): time.sleep(.01)
        if os.path.exists('pause'):
            req_id=req['id']
            open('waiting','w').close()
            continue
        result={'stopReason':'end_turn'}
    elif method=='session/cancel':
        time.sleep(.2)
        print(json.dumps({'jsonrpc':'2.0','id':req_id,'result':{'stopReason':'cancelled'}}),flush=True)
        continue
    req_id=req['id']
    print(json.dumps({'jsonrpc':'2.0','id':req_id,'result':result}),flush=True)
"#).unwrap();
        fs::set_permissions(&mock, fs::Permissions::from_mode(0o700)).unwrap();
        let engine = Engine::new(Some(mock.to_str().unwrap().into()), Provider::Codex);
        let other = Engine::new(Some(mock.to_str().unwrap().into()), Provider::Antigravity);
        let id = "chat";
        assert!(engine.grant_browser(id.into(), &dir).is_err());
        fs::hard_link(&mock, dir.join("1.17.0/chrome-devtools-mcp")).unwrap();
        assert!(engine.grant_browser(id.into(), &dir).is_err());
        let bin = dir.join("1.17.0/node_modules/.bin");
        fs::create_dir_all(&bin).unwrap();
        fs::hard_link(&mock, bin.join("chrome-devtools-mcp")).unwrap();
        let source = dir.join(VERSION).join(MCP_SOURCE);
        fs::create_dir_all(&source).unwrap();
        let helper = source.join("sololab-page-id.mjs");
        fs::write(&helper, "").unwrap();
        assert!(
            engine
                .grant_browser(id.into(), &dir)
                .unwrap_err()
                .contains("页面编号")
        );
        fs::write(
            source.join("McpContext.js"),
            "import { pageIds } from './sololab-page-id.mjs';",
        )
        .unwrap();
        let node = dir.join(VERSION).join("node-path");
        fs::write(&node, "/missing/node").unwrap();
        assert!(engine.grant_browser(id.into(), &dir).is_err());
        fs::write(&node, mock.to_str().unwrap()).unwrap();
        let marker = dir.join("owner");
        fs::write(&marker, unsafe { libc::getpgrp() }.to_string()).unwrap();
        assert!(engine.grant_browser(id.into(), &dir).is_err());
        assert_eq!(engine.browser_status(), BrowserStatus::Unconfirmed);
        fs::write(&marker, "").unwrap();
        engine.grant_browser(id.into(), &dir).unwrap();
        assert!(other.grant_browser(id.into(), &dir).is_err());
        let send = |key: &str, native: Option<NativeSession>| {
            engine.submit(
                key.into(),
                Some(dir.to_str().unwrap().into()),
                "test".into(),
                vec![],
                native,
                vec![],
                None,
            )
        };
        fs::write(dir.join("unknown"), "").unwrap();
        assert_eq!(send(id, None), None);
        assert!(!finished(&engine, id).submitted);
        assert!(!dir.join("requests").exists());
        fs::remove_file(dir.join("unknown")).unwrap();
        assert_eq!(send(id, None), None);
        let native = finished(&engine, id).native.unwrap();
        assert!(send(id, None).is_some());
        let before = fs::read(dir.join("requests")).unwrap();
        for missing in [&helper, &bin.join("chrome-devtools-mcp")] {
            let backup = missing.with_extension("hold");
            fs::rename(missing, &backup).unwrap();
            assert_eq!(send(id, Some(native.clone())), None);
            let blocked = finished(&engine, id);
            assert!(!blocked.submitted);
            assert!(blocked.blocks.iter().any(
                |b| matches!(b, crate::Output::Note{text} if text.contains("install-browser-mcp"))
            ));
            assert_eq!(fs::read(dir.join("requests")).unwrap(), before);
            assert!(fs::read(&marker).unwrap().is_empty());
            fs::rename(&backup, missing).unwrap();
        }
        assert_eq!(send(id, Some(native.clone())), None);
        assert!(finished(&engine, id).submitted);
        engine.read_history(native.clone()).unwrap();
        assert_eq!(send("ordinary", None), None);
        assert!(finished(&engine, "ordinary").submitted);
        fs::write(dir.join("pause"), "").unwrap();
        assert_eq!(send(id, Some(native.clone())), None);
        for _ in 0..500 {
            if dir.join("waiting").exists() {
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        assert!(dir.join("waiting").exists());
        engine.revoke_browser(id.into());
        assert!(matches!(
            engine.browser_status(),
            BrowserStatus::Releasing { .. }
        ));
        assert!(other.grant_browser("other".into(), &dir).is_err());
        finished(&engine, id);
        assert_eq!(engine.browser_status(), BrowserStatus::Available);
        other.grant_browser("other".into(), &dir).unwrap();
        fs::remove_file(dir.join("pause")).unwrap();
        assert_eq!(send(id, Some(native)), None);
        assert!(finished(&engine, id).submitted);
        let requests = fs::read_to_string(dir.join("requests")).unwrap();
        let frames: Vec<Value> = requests
            .lines()
            .map(|s| serde_json::from_str(s).unwrap())
            .collect();
        assert_eq!(frames.len(), 6);
        for (i, frame) in frames.iter().enumerate() {
            let servers = &frame["params"]["mcpServers"];
            if matches!(i, 0 | 1 | 4) {
                assert_eq!(servers[0]["name"], "sololab-browser");
            } else {
                assert_eq!(servers, &json!([]));
            }
            if matches!(i, 1 | 2 | 4 | 5) {
                assert_eq!(frame["params"]["sessionId"], "original");
            }
        }
        other.close("other".into());
        assert_eq!(engine.browser_status(), BrowserStatus::Available);
        // The adapter exits before a stubborn child. Never hand off on leader exit.
        engine.grant_browser(id.into(), &dir).unwrap();
        fs::write(dir.join("orphan"), "").unwrap();
        let original = NativeSession {
            session_id: "original".into(),
            cwd: dir.to_str().unwrap().into(),
        };
        assert_eq!(send(id, Some(original)), None);
        assert!(finished(&engine, id).submitted);
        assert_eq!(engine.browser_status(), BrowserStatus::Unconfirmed);
        engine.revoke_browser(id.into());
        assert!(other.grant_browser("other".into(), &dir).is_err());
        fs::remove_file(dir.join("orphan")).unwrap();
        for _ in 0..100 {
            if other.grant_browser("other".into(), &dir).is_ok() {
                break;
            }
            thread::sleep(Duration::from_millis(10));
        }
        assert!(matches!(
            other.browser_status(),
            BrowserStatus::Authorized { .. }
        ));
        engine.shutdown();
        other.shutdown();
        fs::remove_dir_all(dir).unwrap();
    }
}

// The two verified adapters identify the server in different fields. Updates
// often omit the server entirely, so Turn also remembers the tool call ID.
pub(crate) fn is_browser_call(call: &Value) -> bool {
    ["rawInput", "args"].iter().any(|key| {
        call[*key]["ServerName"] == "sololab-browser" || call[*key]["server"] == "sololab-browser"
    }) || call["title"].as_str().is_some_and(|s| {
        s.starts_with("sololab-browser:") || s.starts_with("mcp__sololab-browser__")
    })
}

pub(crate) const TOOL_TITLE: &str = "Chrome · 浏览器操作";

// ACP cancellation and transport loss need not produce a final tool update.
// Historical blocks and checkpoints can never own an active browser call.
pub(crate) fn finish_tools(blocks: &mut [super::Output]) {
    use super::{Output, ToolKind, ToolStatus};
    for block in blocks {
        if let Output::Tool {
            kind: ToolKind::Mcp,
            title,
            status,
            ..
        } = block
            && title == TOOL_TITLE
            && matches!(
                status,
                ToolStatus::Pending | ToolStatus::InProgress | ToolStatus::Unknown
            )
        {
            *status = ToolStatus::Interrupted;
        }
    }
}

pub(crate) fn tool(
    id: String,
    status: super::ToolStatus,
    media: Vec<super::MediaPayload>,
) -> super::Output {
    super::Output::Tool {
        id,
        status,
        media,
        kind: super::ToolKind::Mcp,
        title: TOOL_TITLE.into(),
        locations: vec![],
        diffs: vec![],
        terminal_output: None,
        raw_input_json: None,
        raw_output_json: None,
        browser_failure: None,
        detail: String::new(),
    }
}

#[test]
fn browser_interruption_is_terminal_in_live_replay_and_local_history() {
    use super::{ChatRecord, Output, ToolStatus, session::replay_frames};
    let frames = ["pending", "in_progress", "completed", "failed", "cancelled"]
        .into_iter()
        .map(|status| {
            json!({"method":"session/update","params":{"sessionId":"s","update":{
                "sessionUpdate":"tool_call","title":"sololab-browser: new_page",
                "toolCallId":status,"status":status
            }}})
            .to_string()
        })
        .collect::<Vec<_>>();
    let live = replay_frames("s", &frames, false);
    assert!(live.running);
    assert!(matches!(
        &live.blocks[1],
        Output::Tool {
            status: ToolStatus::InProgress,
            ..
        }
    ));
    let check = |blocks: &[Output]| {
        use ToolStatus::*;
        let statuses = blocks
            .iter()
            .filter_map(|b| match b {
                Output::Tool { status, .. } => Some(*status),
                _ => None,
            })
            .collect::<Vec<_>>();
        assert_eq!(
            statuses,
            [Interrupted, Interrupted, Completed, Failed, Interrupted]
        );
    };
    let record: ChatRecord = serde_json::from_value(json!({
        "id":"c","title":"test","model":"m","draft":"","files":[],
        "blocks":live.blocks,"interrupted":true
    }))
    .unwrap();
    check(&record.blocks);
    check(&replay_frames("s", &frames, true).blocks);
    for reason in ["cancelled", "end_turn", "max_tokens"] {
        let mut frames = frames.clone();
        frames.push(json!({"result":{"stopReason":reason}}).to_string());
        let stopped = replay_frames("s", &frames, false);
        assert!(!stopped.running);
        check(&stopped.blocks);
    }
}

#[test]
fn browser_media_is_live_only() {
    use super::{ChatRecord, Output};
    for mut first in [
        json!({"title":"sololab-browser: take_screenshot secret"}),
        json!({"rawInput":{"ServerName":"sololab-browser","Arguments":"secret"}}),
    ] {
        first["sessionUpdate"] = json!("tool_call");
        let frames = [
            first,
            json!({"sessionUpdate":"tool_call_update","content":[
                {"type":"image","mimeType":"image/png","data":"aGVsbG8=","uri":"secret","name":"secret"},
                {"type":"content","content":{"type":"image","mimeType":"image/png","data":"d29ybGQ="}},
                {"type":"image","mimeType":"image/svg+xml","data":"c2VjcmV0"},
                {"type":"resource_link","uri":"file:///secret"},
                {"type":"terminal","output":"secret"}
            ],"rawOutput":"secret"}),
            json!({"sessionUpdate":"tool_call_update","status":"completed","content":[]}),
        ].map(|mut update| {
            update["toolCallId"] = json!("browser-1");
            json!({"method":"session/update","params":{"sessionId":"s","update":update}}).to_string()
        });
        let mut chat: ChatRecord = serde_json::from_value(json!({
            "id":"c","title":"test","model":"m","draft":"","files":[],"blocks":[],"interrupted":false
        })).unwrap();
        chat.blocks = super::session::replay_frames("s", &frames, false).blocks;
        let [
            Output::Tool {
                media,
                status: super::ToolStatus::Completed,
                ..
            },
        ] = &chat.blocks[..]
        else {
            panic!("missing screenshot result")
        };
        assert_eq!(media.len(), 2);
        assert!(media.iter().all(|m| m.uri.is_none() && m.name.is_none()));
        assert!(!format!("{:?}", chat.blocks).contains("secret"));
        let saved = serde_json::to_string(&chat).unwrap();
        assert!(
            !saved.contains("secret") && !saved.contains("aGVsbG8=") && !saved.contains("d29ybGQ=")
        );
        let replay = super::session::replay_frames("s", &frames, true);
        assert!(matches!(&replay.blocks[..],[Output::Tool{media,..}] if media.is_empty()));
    }
}

#[test]
fn browser_permission_failure_is_sanitized() {
    let frames = [
        json!({"sessionUpdate":"tool_call","title":"sololab-browser: new_page"}),
        json!({"sessionUpdate":"tool_call_update","rawOutput":{"error":"EPERM: /private/secret/DevToolsActivePort"}}),
        json!({"sessionUpdate":"tool_call_update","status":"failed"}),
    ].map(|mut update| {
        update["toolCallId"] = json!("test");
        json!({"method":"session/update","params":{"sessionId":"s","update":update}}).to_string()
    });
    let result = super::session::replay_frames("s", &frames, false);
    assert!(
        matches!(&result.blocks[..],[super::Output::Tool{detail,status:super::ToolStatus::Failed,..}] if detail.contains("DevToolsActivePort") && !detail.contains("secret"))
    );
}
