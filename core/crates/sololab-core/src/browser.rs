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
        if !previous.is_empty() {
            if !previous
                .parse()
                .is_ok_and(sololab_acp::Connection::group_exited)
            {
                *status = BrowserStatus::Unconfirmed;
                return Err(WARNING.into());
            }
            // This host may revoke the grant before its first turn. Clear the
            // verified dead group now, before that numeric ID can be reused.
            marker.set_len(0).map_err(|_| WARNING)?;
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
            } else if !state.view.running {
                let _ = s.commands.try_send(super::Command::Release);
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
        let session = sessions
            .entry(id)
            .or_insert_with(|| self.start_session(program));
        session.browser = Some(grant);
        let _ = session.commands.try_send(super::Command::Release);
        Ok(())
    }
}

#[cfg(test)]
static TEST_GRANT: Mutex<()> = Mutex::new(());

#[cfg(test)]
mod live;

#[cfg(test)]
mod lifecycle;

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
        subagent: None,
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
