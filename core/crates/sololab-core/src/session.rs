use super::{
    Command, Decision, HistoryEntry, NativeSession, Output, Program, Provider, Shared, history,
    prompt, update,
};
use serde_json::{Value, json};
use sololab_acp::Connection;
use std::{
    collections::{HashMap, HashSet, VecDeque},
    path::{Path, PathBuf},
    time::Duration,
};
use tokio::{
    sync::mpsc::Receiver,
    time::{Instant, sleep_until, timeout},
};

type Result<T> = std::result::Result<T, String>;

struct Link {
    io: Connection,
    session: String,
    resources: bool,
    request: u64,
    can_load: bool,
    can_list: bool,
}

struct Permission {
    id: Value,
    decision: Decision,
    keys: Vec<String>,
}

struct Turn {
    tools: HashMap<String, usize>,
    permissions: VecDeque<Permission>,
    cancel_deadline: Option<Instant>,
}

fn finish(state: &Shared, message: Option<String>) {
    update(state, |v| {
        v.running = false;
        v.decision = None;
        if let Some(text) = message {
            v.blocks.push(Output::Note { text });
        }
    });
}

pub async fn run(
    program: Program,
    directory: Option<String>,
    mut rx: Receiver<Command>,
    state: Shared,
) {
    let mut link: Option<Link> = None;
    let mut token = 0;
    while let Some(command) = rx.recv().await {
        let Command::Send(text, files, native, cached) = command else {
            continue;
        };
        let setup = async {
            let blocks = prompt::prepare(text, files).await?;
            if link.is_none() {
                let cwd = match native.as_ref().map(|n| &n.cwd).or(directory.as_ref()) {
                    Some(path) => PathBuf::from(path),
                    None => {
                        let dir =
                            PathBuf::from(std::env::var_os("HOME").ok_or("无法定位用户主目录")?)
                                .join("Library/Application Support/Sololab/Sessions")
                                .join(uuid::Uuid::new_v4().to_string());
                        tokio::fs::create_dir_all(&dir)
                            .await
                            .map_err(|e| e.to_string())?;
                        dir
                    }
                };
                let cwd = program.cwd(&cwd)?;
                link = Some(Link::spawn(&program, &cwd)?);
                let client = link.as_mut().unwrap();
                let replay = client.initialize(&cwd, &state, native.as_ref()).await?;
                let target = NativeSession {
                    session_id: client.session.clone(),
                    cwd: cwd.to_string_lossy().into_owned(),
                };
                let merged = if native.is_some() {
                    Some(history::reconcile_history(cached, replay).map_err(|e| e.to_string())?)
                } else {
                    None
                };
                update(&state, |view| {
                    view.native = Some(target);
                    view.replay = merged;
                });
            }
            Ok::<_, String>(blocks)
        };
        let result = tokio::select! {
            biased;
            cmd = rx.recv() => match cmd {
                None => break,
                Some(_) => Err("已停止".into()),
            },
            result = timeout(Duration::from_secs(30), setup) => {
                result.unwrap_or_else(|_| Err("ACP 启动超时。".into()))
            }
        };
        let blocks = match result {
            Ok(blocks) => blocks,
            Err(message) => {
                if link
                    .as_ref()
                    .is_some_and(|l| l.session.is_empty() || l.can_load)
                {
                    link.take().unwrap().io.close().await;
                }
                finish(&state, Some(message));
                continue;
            }
        };
        let client = link.as_mut().unwrap();
        if blocks.len() > 1 && !client.resources {
            finish(&state, Some("当前 ACP 入口 不支持文本附件。".into()));
            continue;
        }
        let result = client.prompt(blocks, &mut rx, &state, &mut token).await;
        // Release the native session between turns so a terminal can append to it.
        let client_can_reload = client.can_load;
        if client_can_reload {
            link.take().unwrap().io.close().await;
        }
        match result {
            Ok(reason) => finish(&state, reason),
            Err(message) => {
                if client_can_reload {
                    finish(&state, Some(message));
                    continue;
                }
                rx.close();
                finish(&state, Some(message));
                break;
            }
        }
    }
    if let Some(link) = link {
        link.io.close().await
    }
}

impl Link {
    fn spawn(program: &Program, cwd: &Path) -> Result<Self> {
        let args: &[&str] = match program.provider {
            Provider::Antigravity => &["acp"],
            Provider::Codex => &[],
        };
        let io = Connection::spawn(&program.path, args, cwd)?;
        Ok(Self {
            io,
            session: String::new(),
            request: 0,
            can_load: false,
            can_list: false,
            resources: false,
        })
    }

    fn send(&mut self, method: &str, params: Value) -> Result<()> {
        self.request += 1;
        self.io
            .send(json!({"id":self.request,"method":method,"params":params}))
    }

    fn reject_request(&self, frame: &Value) -> Result<()> {
        if frame["method"] == "session/request_permission" {
            self.cancel_permission(&frame["id"])
        } else {
            self.io.send(
                json!({"id":frame["id"],"error":{"code":-32601,"message":"Method not supported"}}),
            )
        }
    }

    fn cancel_permission(&self, id: &Value) -> Result<()> {
        self.io
            .send(json!({"id":id,"result":{"outcome":{"outcome":"cancelled"}}}))
    }

    async fn response(&mut self) -> Result<Value> {
        self.receive_result(None).await
    }
    async fn receive_result(&mut self, replay: Option<(&str, &Shared)>) -> Result<Value> {
        let mut turn = Turn {
            tools: HashMap::new(),
            permissions: VecDeque::new(),
            cancel_deadline: None,
        };
        loop {
            let mut frame = self.io.receive().await?;
            if frame.get("method").is_some() {
                if frame.get("id").is_some() {
                    self.reject_request(&frame)?
                } else if let Some((id, state)) = replay {
                    let params = &frame["params"];
                    if frame["method"] == "session/update" && params["sessionId"] == id {
                        let u = &params["update"];
                        if u["sessionUpdate"] == "user_message_chunk" {
                            if let Some(text) = u["content"]["text"].as_str() {
                                turn.tools.clear();
                                update(state, |v| {
                                    v.blocks.push(Output::Prompt {
                                        text: text.into(),
                                        files: vec![],
                                    })
                                });
                            }
                        } else {
                            turn.apply(state, u)
                        }
                    }
                }
            } else if frame["id"] == self.request {
                if !frame["error"].is_null() {
                    return Err(error_text(&frame["error"]));
                }
                if !frame["result"].is_object() {
                    return Err("ACP 响应缺少结果。".into());
                }
                return Ok(frame["result"].take());
            }
        }
    }

    async fn handshake(&mut self) -> Result<()> {
        self.send(
            "initialize",
            json!({"protocolVersion":1,"clientCapabilities":{}}),
        )?;
        let init = self.response().await?;
        if init["protocolVersion"] != 1 {
            return Err("需要支持 ACP v1 的入口。".into());
        }
        self.resources = init["agentCapabilities"]["promptCapabilities"]["embeddedContext"] == true;
        self.can_load = init["agentCapabilities"]["loadSession"] == true;
        self.can_list = init["agentCapabilities"]["sessionCapabilities"]["list"].is_object();
        Ok(())
    }

    async fn entries(&mut self, cwd: Option<&str>) -> Result<Vec<HistoryEntry>> {
        if !self.can_list {
            return Err("当前 CLI 不支持列出历史会话。".into());
        }
        let mut seen = HashSet::new();
        let mut cursors = HashSet::new();
        let mut params = json!({});
        if let Some(dir) = cwd {
            params["cwd"] = dir.into();
        }
        let mut entries = Vec::new();
        loop {
            self.send("session/list", params.clone())?;
            let page = self.response().await?;
            for row in page["sessions"].as_array().ok_or("CLI 历史列表格式异常")? {
                let (Some(id), Some(dir)) = (row["sessionId"].as_str(), row["cwd"].as_str()) else {
                    continue;
                };
                if id.is_empty() || !Path::new(dir).is_absolute() || !seen.insert(id.to_string()) {
                    continue;
                }
                entries.push(HistoryEntry {
                    native: NativeSession {
                        session_id: id.into(),
                        cwd: dir.into(),
                    },
                    title: row["title"].as_str().unwrap_or("未命名会话").to_string(),
                    updated_at: row["updatedAt"].as_str().unwrap_or("").into(),
                });
            }
            let Some(cursor) = page["nextCursor"].as_str().filter(|s| !s.is_empty()) else {
                break;
            };
            if !cursors.insert(cursor.to_owned()) {
                return Err("CLI 历史分页重复。".into());
            }
            params["cursor"] = cursor.into();
        }
        entries.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        Ok(entries)
    }

    async fn initialize(
        &mut self,
        cwd: &Path,
        state: &Shared,
        native: Option<&NativeSession>,
    ) -> Result<Vec<Output>> {
        self.handshake().await?;
        let replay = Shared::default();
        let session = if let Some(target) = native {
            if !self.can_load {
                return Err("当前 ACP 入口 不支持续接，历史仍可查看。".into());
            }
            if self.can_list
                && !self
                    .entries(Some(&cwd.to_string_lossy()))
                    .await?
                    .iter()
                    .any(|e| {
                        e.native.session_id == target.session_id
                            && history::same_dir(&e.native.cwd, &target.cwd)
                    })
            {
                return Err("在原目录未找到该 CLI 会话，已保留本地记录。".into());
            }
            self.send(
                "session/load",
                json!({"sessionId":target.session_id,"cwd":cwd,"mcpServers":[]}),
            )?;
            let session = self
                .receive_result(Some((&target.session_id, &replay)))
                .await?;
            if session
                .get("sessionId")
                .is_some_and(|id| id != &target.session_id)
            {
                return Err("CLI 会话 ID 不一致，已中止续接。".into());
            }
            session
        } else {
            self.send("session/new", json!({"cwd":cwd,"mcpServers":[]}))?;
            self.response().await?
        };
        self.session = session["sessionId"]
            .as_str()
            .or_else(|| native.map(|t| t.session_id.as_str()))
            .filter(|s| !s.is_empty())
            .ok_or("缺少 ACP 会话 ID")?
            .to_owned();
        let models = &session["models"];
        if let Some(id) = models["currentModelId"].as_str() {
            let name = models["availableModels"]
                .as_array()
                .and_then(|list| list.iter().find(|m| m["modelId"] == id))
                .and_then(|m| m["name"].as_str())
                .unwrap_or(id);
            update(state, |v| v.model = Some(name.to_owned()));
        }
        Ok(std::mem::take(&mut replay.lock().unwrap().view.blocks))
    }

    async fn prompt(
        &mut self,
        blocks: Vec<Value>,
        rx: &mut Receiver<Command>,
        state: &Shared,
        token: &mut u64,
    ) -> Result<Option<String>> {
        self.send(
            "session/prompt",
            json!({"sessionId":self.session,"prompt":blocks}),
        )?;
        update(state, |v| v.submitted = true);
        let mut turn = Turn {
            tools: HashMap::new(),
            permissions: VecDeque::new(),
            cancel_deadline: None,
        };
        let mut closing = false;
        loop {
            let frame = tokio::select! {
                cmd = rx.recv(), if !closing => {
                    closing = cmd.is_none();
                    match cmd {
                        Some(Command::Answer(key, choice)) => turn.answer(self, state, key, &choice)?,
                        Some(Command::Cancel) | None if turn.cancel_deadline.is_none() => {
                            turn.cancel_deadline = Some(Instant::now() + Duration::from_secs(2));
                            for p in turn.permissions.drain(..) {
                                self.cancel_permission(&p.id)?;
                            }
                            update(state, |v| v.decision = None);
                            self.io.send(json!({"method":"session/cancel","params":{"sessionId":self.session}}))?;
                        }
                        _ => {}
                    }
                    continue;
                }
                frame = self.io.receive() => frame?,
                _ = async {
                    if let Some(end) = turn.cancel_deadline {
                        sleep_until(end).await
                    } else {
                        std::future::pending().await
                    }
                } => return Err("停止超时，已断开会话。".into()),
            };
            if let Some(method) = frame["method"].as_str() {
                let params = &frame["params"];
                let active = params["sessionId"] == self.session && turn.cancel_deadline.is_none();
                if let Some(id) = frame.get("id") {
                    if active && method == "session/request_permission" {
                        if turn.permissions.iter().any(|pending| pending.id == *id) {
                            return Err("重复的 ACP 审批请求 ID。".into());
                        }
                        *token += 1;
                        if let Some(p) = Permission::parse(id, params, *token) {
                            if turn.permissions.is_empty() {
                                update(state, |v| v.decision = Some(p.decision.clone()));
                            }
                            turn.permissions.push_back(p);
                        } else {
                            self.cancel_permission(id)?
                        }
                    } else {
                        self.reject_request(&frame)?
                    }
                } else if active && method == "session/update" {
                    turn.apply(state, &params["update"]);
                }
            } else if frame["id"] == self.request {
                if turn.cancel_deadline.is_some() {
                    return Ok(Some("已停止".into()));
                }
                if !frame["error"].is_null() {
                    return Ok(Some(error_text(&frame["error"])));
                }
                return Ok(match frame["result"]["stopReason"].as_str() {
                    Some("end_turn") => None,
                    Some("cancelled") => Some("已停止".into()),
                    Some("max_tokens" | "max_turn_requests") => Some("已达到本轮输出限制。".into()),
                    other => Some(format!("Agent 已结束本轮：{}", other.unwrap_or("未知原因"))),
                });
            }
        }
    }
}

fn error_text(error: &Value) -> String {
    let message = error["message"].as_str().unwrap_or("ACP 请求失败");
    if error["code"] == -32000 {
        format!("{message}，请先通过对应 CLI 完成登录。")
    } else {
        message.into()
    }
}

fn details(call: &Value) -> Option<String> {
    if let Some(parts) = call["content"].as_array() {
        return Some(
            parts
                .iter()
                .filter_map(|part| part["content"]["text"].as_str())
                .collect::<Vec<_>>()
                .join("\n"),
        );
    }
    call.get("rawInput")
        .or_else(|| call.get("rawOutput"))
        .and_then(|raw| serde_json::to_string_pretty(raw).ok())
}

impl Permission {
    fn parse(id: &Value, params: &Value, token: u64) -> Option<Self> {
        let call = params.get("toolCall")?.as_object()?;
        let mut title = call
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("请求权限")
            .to_string();
        if let Some(detail) = details(&params["toolCall"]) {
            title.push('\n');
            title.push_str(&detail);
        }
        let mut keys = Vec::new();
        let mut choices = Vec::new();
        for option in params["options"].as_array()? {
            keys.push(option["optionId"].as_str()?.to_string());
            choices.push(option["name"].as_str()?.to_string());
        }
        if keys.is_empty() || keys.iter().collect::<HashSet<_>>().len() != keys.len() {
            return None;
        }
        if choices.iter().collect::<HashSet<_>>().len() != choices.len() {
            for (index, label) in choices.iter_mut().enumerate() {
                *label = format!("{}. {label}", index + 1);
            }
        }
        Some(Self {
            id: id.clone(),
            decision: Decision {
                token,
                title,
                choices,
            },
            keys,
        })
    }
}

impl Turn {
    fn answer(&mut self, link: &Link, state: &Shared, token: u64, choice: &str) -> Result<()> {
        let Some(p) = self
            .permissions
            .front()
            .filter(|p| p.decision.token == token)
        else {
            return Ok(());
        };
        let Some(i) = p.decision.choices.iter().position(|label| label == choice) else {
            return Ok(());
        };
        link.io.send(
            json!({"id":p.id,"result":{"outcome":{"outcome":"selected","optionId":p.keys[i]}}}),
        )?;
        let text = format!("{} · {choice}", p.decision.title);
        self.permissions.pop_front();
        update(state, |v| {
            v.blocks.push(Output::Note { text });
            v.decision = self.permissions.front().map(|p| p.decision.clone());
        });
        Ok(())
    }

    fn apply(&mut self, state: &Shared, event: &Value) {
        match event["sessionUpdate"].as_str() {
            Some("agent_message_chunk") => {
                if let Some(chunk) = event["content"]["text"].as_str() {
                    update(state, |v| match v.blocks.last_mut() {
                        Some(Output::Text { text }) => text.push_str(chunk),
                        _ => v.blocks.push(Output::Text { text: chunk.into() }),
                    })
                }
            }
            Some("tool_call" | "tool_call_update") => {
                let Some(id) = event["toolCallId"].as_str() else {
                    return;
                };
                let content = details(event);
                update(state, |v| {
                    let index = *self.tools.entry(id.into()).or_insert_with(|| {
                        v.blocks.push(Output::Tool {
                            title: "工具调用".into(),
                            status: "pending".into(),
                            detail: String::new(),
                        });
                        v.blocks.len() - 1
                    });
                    if let Output::Tool {
                        title,
                        status,
                        detail,
                    } = &mut v.blocks[index]
                    {
                        if let Some(name) = event["title"].as_str() {
                            *title = name.into()
                        }
                        if let Some(value) = event["status"].as_str() {
                            *status = value.into()
                        }
                        if let Some(value) = content {
                            *detail = value
                        }
                    }
                })
            }
            _ => {}
        }
    }
}

// A warm, read-only ACP connection handles discovery. It never owns a prompt
// or a loaded session, so switching projects cannot leak a working directory.
#[derive(Default)]
pub(super) struct Catalog {
    link: tokio::sync::Mutex<Option<Link>>,
    stopped: tokio::sync::watch::Sender<bool>,
}

impl Catalog {
    pub async fn fetch(&self, program: &Program, list: bool) -> Result<Vec<HistoryEntry>> {
        let mut stopped = self.stopped.subscribe();
        let mut slot = self.link.lock().await;
        if *stopped.borrow() {
            return Err("引擎已关闭".into());
        }
        let reuse = slot.is_some();
        for attempt in 0..=1 {
            let fresh = slot.is_none();
            let mut client = match slot.take() {
                Some(link) => link,
                None => Link::spawn(program, &std::env::temp_dir())?,
            };
            let request = async {
                if fresh {
                    client.handshake().await?;
                }
                if list {
                    client.entries(None).await
                } else {
                    Ok(Vec::new())
                }
            };
            let result = tokio::select! {
                _ = stopped.changed() => Err("引擎已关闭".into()),
                reply = timeout(Duration::from_secs(15), request) =>
                    reply.unwrap_or_else(|_| Err("连接 CLI 或读取列表超时".into())),
            };
            if result.is_ok() {
                *slot = Some(client);
                return result;
            }
            client.io.close().await;
            // Retry a stale connection once, only for read-only discovery.
            if !reuse || attempt != 0 || *stopped.borrow() {
                return result;
            }
        }
        unreachable!()
    }

    pub async fn shutdown(&self) {
        self.stopped.send_replace(true);
        if let Some(link) = self.link.lock().await.take() {
            link.io.close().await;
        }
    }
}

pub async fn read(program: &Program, native: &NativeSession) -> Result<history::HistoryReplay> {
    let cwd = Path::new(&native.cwd);
    if !cwd.is_absolute() || !cwd.is_dir() {
        return Err("原工作目录不可访问。".into());
    }
    let cwd = program.cwd(cwd)?;
    let mut link = Link::spawn(program, &cwd)?;
    let state = Shared::default();
    let result = link.initialize(&cwd, &state, Some(native)).await;
    link.io.close().await;
    Ok(history::HistoryReplay {
        blocks: result?,
        model: state.lock().unwrap().view.model.take(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn permission_ids_and_duplicate_labels_are_not_conflated() {
        let params = json!({"toolCall":{"title":"write"},"options":[
            {"name":"OK","optionId":"once"},{"name":"OK","optionId":"always"}
        ]});
        let first = Permission::parse(&json!(7), &params, 1).unwrap();
        let second = Permission::parse(&json!("7"), &params, 2).unwrap();
        assert_ne!(first.id, second.id);
        assert_ne!(first.decision.choices[0], first.decision.choices[1]);
        assert_eq!(first.keys, ["once", "always"]);
        assert!(Permission::parse(&json!(7), &json!({"toolCall":{},"options":[]}), 3).is_none());
    }

    #[test]
    fn updates_keep_their_own_tool_slot() {
        let state = Shared::default();
        let mut turn = Turn {
            tools: HashMap::new(),
            permissions: VecDeque::new(),
            cancel_deadline: None,
        };
        for id in ["a", "b"] {
            turn.apply(
                &state,
                &json!({"sessionUpdate":"tool_call","toolCallId":id,"title":id}),
            );
        }
        turn.apply(
            &state,
            &json!({"sessionUpdate":"tool_call_update","toolCallId":"a","status":"completed"}),
        );
        let state = state.lock().unwrap();
        assert!(matches!(state.view.blocks.as_slice(),
            [Output::Tool{title,status,..},Output::Tool{title:other,..}]
            if title=="a" && status=="completed" && other=="b"));
    }
}
