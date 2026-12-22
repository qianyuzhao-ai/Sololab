use super::{
    Command, ConfigOptionChoice, ContextUsage, Decision, DecisionCategory, DecisionChoice,
    DecisionOutcomeState, FileDiff, HistoryEntry, ModeOption, ModelOption, NativeSession, Output,
    PlanEntry, PlanStatus, Program, Provider, SessionCatalog, Shared, ToolKind, ToolStatus,
    TurnConfig, history, prompt, update,
};
use serde_json::{Value, json};
use sololab_acp::Connection;
use std::{
    collections::{HashSet, VecDeque},
    path::{Path, PathBuf},
    time::Duration,
};
use tokio::{
    sync::mpsc::Receiver,
    time::{Instant, sleep_until, timeout},
};

type Result<T> = std::result::Result<T, String>;

const AGY_FULL_ACCESS_MODE_ID: &str = "dangerously-skip-permissions";

struct Link {
    io: Connection,
    provider: Provider,
    session: String,
    resources: bool,
    request: u64,
    can_load: bool,
    can_list: bool,
    skip_permissions: bool,
    new_session: bool,
    previous_cost: Option<super::UsageCost>,
}

struct Permission {
    id: Value,
    decision: Decision,
    keys: Vec<String>,
}

struct Turn {
    turn_start: usize,
    permissions: VecDeque<Permission>,
    cancel_deadline: Option<Instant>,
}

fn finish(state: &Shared, message: Option<String>) {
    update(state, |v| {
        v.running = false;
        v.decision = None;
        if let Some(text) = message {
            v.blocks.push(Output::Note { text });
        } else if v.submitted
            && v.blocks.iter().any(|block| match block {
                Output::Text { text } => !text.trim().is_empty(),
                Output::Code { source, .. } => !source.trim().is_empty(),
                _ => false,
            })
        {
            // Only a successful ACP end_turn reaches finish without a message.
            v.reply_completed_at = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .ok()
                .map(|elapsed| elapsed.as_secs_f64());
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
        let Command::Send(text, files, native, cached, config) = command else {
            continue;
        };
        let want_skip_permissions = program.provider == Provider::Antigravity
            && config.as_deref().and_then(|c| c.mode_id.as_deref())
                == Some(AGY_FULL_ACCESS_MODE_ID);
        let setup = async {
            let blocks = prompt::prepare(text, files).await?;
            if let Some(existing) = &link
                && existing.skip_permissions != want_skip_permissions
                && (existing.can_load || native.is_none())
            {
                link.take().unwrap().io.close().await;
            }
            if let Some(client) = &mut link {
                if let Some(cfg) = config.as_deref() {
                    client.apply_config(cfg, &state).await?;
                }
            } else {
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
                link = Some(Link::spawn_with_options(
                    &program,
                    &cwd,
                    want_skip_permissions,
                )?);
                let client = link.as_mut().unwrap();
                let replay = client
                    .initialize(&cwd, &state, native.as_ref(), config.as_deref())
                    .await?;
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
        Self::spawn_with_options(program, cwd, false)
    }

    fn spawn_with_options(program: &Program, cwd: &Path, skip_permissions: bool) -> Result<Self> {
        let args: &[&str] = match (program.provider, skip_permissions) {
            (Provider::Antigravity, true) => &["acp", "--dangerously-skip-permissions"],
            (Provider::Antigravity, false) => &["acp"],
            (Provider::Codex, _) => &[],
        };
        let io = Connection::spawn(&program.path, args, cwd)?;
        Ok(Self {
            io,
            provider: program.provider,
            session: String::new(),
            request: 0,
            can_load: false,
            can_list: false,
            new_session: false,
            previous_cost: None,
            resources: false,
            skip_permissions,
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
        let mut turn = Turn::new(0);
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
                            if let Some(text) = extract_message_text(&u["content"]) {
                                update(state, |v| {
                                    v.blocks.push(Output::Prompt {
                                        text,
                                        files: vec![],
                                    });
                                    turn.turn_start = v.blocks.len();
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
        config: Option<&TurnConfig>,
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
        let mut catalog = parse_session_catalog_for(Some(self.provider), &session);
        if self.skip_permissions {
            // Ensure a reloaded session previously in `plan` mode resets to `default` under full access.
            if catalog.current_mode_id.as_deref() == Some("plan")
                && let Some(config_id) = catalog.mode_config_id.clone()
            {
                self.send(
                    "session/set_config_option",
                    json!({"sessionId": self.session, "configId": config_id, "value": "default"}),
                )?;
                let _ = self.response().await?;
            }
            catalog.current_mode_id = Some(AGY_FULL_ACCESS_MODE_ID.to_owned());
        }
        apply_catalog_to_state(state, &catalog);
        if let Some(cfg) = config
            && let Some(mut updated) = self.apply_config_against(cfg, &catalog).await?
        {
            if self.skip_permissions {
                updated.current_mode_id = Some(AGY_FULL_ACCESS_MODE_ID.to_owned());
            }
            catalog = updated;
            apply_catalog_to_state(state, &catalog);
        }
        let mut replay = replay.lock().unwrap();
        self.new_session = native.is_none();
        self.previous_cost = replay.session_cost.take();
        Ok(std::mem::take(&mut replay.view.blocks))
    }

    async fn apply_config(&mut self, cfg: &TurnConfig, state: &Shared) -> Result<()> {
        let current = state
            .lock()
            .unwrap()
            .view
            .catalog
            .clone()
            .unwrap_or_default();
        if let Some(updated) = self.apply_config_against(cfg, &current).await? {
            apply_catalog_to_state(state, &updated);
        }
        Ok(())
    }

    async fn apply_config_against(
        &mut self,
        cfg: &TurnConfig,
        current: &SessionCatalog,
    ) -> Result<Option<SessionCatalog>> {
        let mut latest: Option<SessionCatalog> = None;
        if let (Some(config_id), Some(model_id)) = (
            cfg.model_config_id
                .as_deref()
                .or(current.model_config_id.as_deref()),
            cfg.model_id.as_deref().filter(|s| !s.is_empty()),
        ) {
            let active_model = latest
                .as_ref()
                .unwrap_or(current)
                .current_model_id
                .as_deref();
            if active_model != Some(model_id) {
                self.send(
                    "session/set_config_option",
                    json!({"sessionId": self.session, "configId": config_id, "value": model_id}),
                )?;
                let res = self.response().await?;
                let parsed = merge_catalog(
                    latest.as_ref().unwrap_or(current),
                    parse_session_catalog_for(Some(self.provider), &res),
                );
                if !parsed.models.is_empty() || parsed.current_model_id.is_some() {
                    latest = Some(parsed);
                }
            }
        }
        if let (Some(config_id), Some(level)) = (
            cfg.thought_config_id.as_deref().or(latest
                .as_ref()
                .and_then(|c| c.thought_config_id.as_deref())
                .or(current.thought_config_id.as_deref())),
            cfg.thought_level.as_deref().filter(|s| !s.is_empty()),
        ) {
            let active_level = latest
                .as_ref()
                .unwrap_or(current)
                .current_thought_level
                .as_deref();
            if active_level != Some(level) {
                self.send(
                    "session/set_config_option",
                    json!({"sessionId": self.session, "configId": config_id, "value": level}),
                )?;
                let res = self.response().await?;
                let parsed = merge_catalog(
                    latest.as_ref().unwrap_or(current),
                    parse_session_catalog_for(Some(self.provider), &res),
                );
                if !parsed.models.is_empty() || parsed.current_thought_level.is_some() {
                    latest = Some(parsed);
                }
            }
        }
        if let Some(mode_id) = cfg.mode_id.as_deref().filter(|s| !s.is_empty()) {
            if self.skip_permissions && mode_id == AGY_FULL_ACCESS_MODE_ID {
                return Ok(latest);
            }
            let active_mode = latest
                .as_ref()
                .unwrap_or(current)
                .current_mode_id
                .as_deref();
            if active_mode != Some(mode_id) {
                if let Some(config_id) = cfg.mode_config_id.as_deref().or(latest
                    .as_ref()
                    .and_then(|c| c.mode_config_id.as_deref())
                    .or(current.mode_config_id.as_deref()))
                {
                    self.send(
                        "session/set_config_option",
                        json!({"sessionId": self.session, "configId": config_id, "value": mode_id}),
                    )?;
                    let res = self.response().await?;
                    let mut parsed = merge_catalog(
                        latest.as_ref().unwrap_or(current),
                        parse_session_catalog_for(Some(self.provider), &res),
                    );
                    if parsed.current_mode_id.is_none() {
                        parsed.current_mode_id = Some(mode_id.to_owned());
                    }
                    latest = Some(parsed);
                } else {
                    self.send(
                        "session/set_mode",
                        json!({"sessionId": self.session, "modeId": mode_id}),
                    )?;
                    let _ = self.response().await?;
                    let mut updated = latest.unwrap_or_else(|| current.clone());
                    updated.current_mode_id = Some(mode_id.to_owned());
                    latest = Some(updated);
                }
            }
        }
        Ok(latest)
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
        state.lock().unwrap().session_cost = None;
        update(state, |v| v.submitted = true);
        let start_idx = state.lock().unwrap().view.blocks.len();
        let mut turn = Turn::new(start_idx);
        let mut closing = false;
        loop {
            let frame = tokio::select! {
                cmd = rx.recv(), if !closing => {
                    closing = cmd.is_none();
                    match cmd {
                        Some(Command::Answer(key, choice)) => turn.answer(self, state, key, &choice)?,
                        Some(Command::Cancel) | None if turn.cancel_deadline.is_none() => {
                            turn.cancel_deadline = Some(Instant::now() + Duration::from_secs(2));
                            let cancelled: Vec<_> = turn.permissions.drain(..).collect();
                            for p in &cancelled {
                                self.cancel_permission(&p.id)?;
                            }
                            update(state, |v| {
                                v.decision = None;
                                for p in cancelled {
                                    v.blocks.push(Output::DecisionRecord {
                                        category: p.decision.category,
                                        title: p.decision.title,
                                        choice: None,
                                        outcome: DecisionOutcomeState::Cancelled,
                                    });
                                }
                            });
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
                let current = state.lock().unwrap().session_cost.take();
                let cost = current
                    .as_ref()
                    .and_then(|c| c.since(self.previous_cost.as_ref(), self.new_session));
                self.previous_cost = current;
                self.new_session = false;
                if frame["result"]["stopReason"].is_string() && frame["error"].is_null() {
                    update(state, |v| {
                        v.turn_usage = Some(super::TurnUsage::from_response(
                            &frame["result"]["usage"],
                            v.model_id.clone().or_else(|| v.model.clone()),
                            cost,
                        ));
                    });
                }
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

fn strip_ansi(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == 0x1B {
            i += 1;
            if i >= bytes.len() {
                break;
            }
            match bytes[i] {
                b'[' => {
                    // CSI sequence: ESC [ ... final byte (0x40..=0x7E)
                    i += 1;
                    while i < bytes.len() && !(0x40..=0x7E).contains(&bytes[i]) {
                        i += 1;
                    }
                    if i < bytes.len() {
                        i += 1;
                    }
                }
                b']' => {
                    // OSC sequence: ESC ] ... (BEL 0x07 or ST ESC \)
                    i += 1;
                    while i < bytes.len() {
                        if bytes[i] == 0x07 {
                            i += 1;
                            break;
                        }
                        if bytes[i] == 0x1B && i + 1 < bytes.len() && bytes[i + 1] == b'\\' {
                            i += 2;
                            break;
                        }
                        i += 1;
                    }
                }
                _ => {
                    i += 1;
                }
            }
        } else if bytes[i] == b'\r' && i + 1 < bytes.len() && bytes[i + 1] == b'\n' {
            i += 1;
        } else {
            let Some(ch) = input[i..].chars().next() else {
                break;
            };
            if ch != '\u{0007}' && ch != '\u{0008}' {
                out.push(ch);
            }
            i += ch.len_utf8();
        }
    }
    out
}

fn is_sensitive_key(key: &str) -> bool {
    let lower = key.to_ascii_lowercase();
    [
        "token",
        "secret",
        "password",
        "passwd",
        "api_key",
        "apikey",
        "authorization",
        "cookie",
        "credential",
        "private_key",
    ]
    .iter()
    .any(|needle| lower.contains(needle))
}

fn redact_value(value: &Value) -> Value {
    match value {
        Value::Object(map) => {
            let mut clean = serde_json::Map::with_capacity(map.len());
            for (k, v) in map {
                if is_sensitive_key(k) {
                    clean.insert(k.clone(), Value::String("[已脱敏]".into()));
                } else {
                    clean.insert(k.clone(), redact_value(v));
                }
            }
            Value::Object(clean)
        }
        Value::Array(items) => Value::Array(items.iter().map(redact_value).collect()),
        other => other.clone(),
    }
}

fn format_raw_payload(raw: &Value) -> Option<String> {
    match raw {
        Value::Null => None,
        Value::String(text) => {
            let cleaned = strip_ansi(text);
            (!cleaned.trim().is_empty()).then_some(cleaned)
        }
        Value::Object(map) if map.is_empty() => None,
        Value::Array(arr) if arr.is_empty() => None,
        other => serde_json::to_string_pretty(&redact_value(other)).ok(),
    }
}

fn parse_tool_kind(raw: Option<&str>) -> Option<ToolKind> {
    match raw? {
        "read" => Some(ToolKind::Read),
        "edit" | "delete" | "move" | "write" => Some(ToolKind::Edit),
        "execute" | "command" | "bash" | "shell" => Some(ToolKind::Execute),
        "search" | "fetch" => Some(ToolKind::Search),
        "mcp" => Some(ToolKind::Mcp),
        "other" | "think" | "switch_mode" => Some(ToolKind::Other),
        _ => Some(ToolKind::Other),
    }
}

fn parse_tool_status(raw: &str) -> ToolStatus {
    match raw {
        "pending" => ToolStatus::Pending,
        "in_progress" | "running" => ToolStatus::InProgress,
        "completed" | "succeeded" | "done" => ToolStatus::Completed,
        "failed" | "error" | "cancelled" => ToolStatus::Failed,
        _ => ToolStatus::Unknown,
    }
}

fn parse_plan_status(raw: Option<&str>) -> PlanStatus {
    match raw.unwrap_or("pending") {
        "pending" => PlanStatus::Pending,
        "in_progress" | "active" | "running" => PlanStatus::InProgress,
        "completed" | "done" => PlanStatus::Completed,
        _ => PlanStatus::Unknown,
    }
}

fn parse_locations(call: &Value) -> Vec<String> {
    let Some(items) = call.get("locations").and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for item in items {
        if let Some(path) = item
            .as_str()
            .or_else(|| item.get("path").and_then(Value::as_str))
            .filter(|s| !s.is_empty())
        {
            let owned = path.to_owned();
            if !out.contains(&owned) {
                out.push(owned);
            }
        }
    }
    out
}

struct ParsedToolContent {
    diffs: Vec<FileDiff>,
    terminal_output: Option<String>,
    text_detail: String,
}

fn parse_tool_content_array(parts: &[Value]) -> ParsedToolContent {
    let mut diffs = Vec::new();
    let mut terminals: Vec<String> = Vec::new();
    let mut terminal_unavailable = false;
    let mut texts: Vec<String> = Vec::new();

    for part in parts {
        match part.get("type").and_then(Value::as_str) {
            Some("diff") => {
                let path = part
                    .get("path")
                    .and_then(Value::as_str)
                    .unwrap_or("未命名文件")
                    .to_owned();
                let old_text = part
                    .get("oldText")
                    .and_then(Value::as_str)
                    .map(ToOwned::to_owned);
                let new_text = part
                    .get("newText")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                diffs.push(FileDiff {
                    path,
                    old_text,
                    new_text,
                });
            }
            Some("terminal") => {
                let buf = part
                    .get("output")
                    .and_then(Value::as_str)
                    .or_else(|| part.get("text").and_then(Value::as_str))
                    .or_else(|| {
                        part.get("content")
                            .and_then(|c| c.get("text"))
                            .and_then(Value::as_str)
                    });
                if let Some(raw) = buf {
                    terminals.push(strip_ansi(raw));
                } else if part.get("terminalId").is_some() {
                    terminal_unavailable = true;
                }
            }
            Some("content") => {
                if let Some(inner) = part.get("content") {
                    if let Some(text) = extract_message_text(inner) {
                        texts.push(strip_ansi(&text));
                    } else if let Some(kind) = inner.get("type").and_then(Value::as_str) {
                        texts.push(format!("暂不支持的内容（{kind}）"));
                    }
                }
            }
            Some("text") | None => {
                if let Some(text) = part.get("text").and_then(Value::as_str).or_else(|| {
                    part.get("content")
                        .and_then(|c| c.get("text"))
                        .and_then(Value::as_str)
                }) {
                    texts.push(strip_ansi(text));
                }
            }
            Some(other) => {
                texts.push(format!("暂不支持的内容（{other}）"));
            }
        }
    }

    let terminal_output = if !terminals.is_empty() {
        Some(terminals.join("\n"))
    } else if terminal_unavailable {
        Some("输出不可用".into())
    } else {
        None
    };

    ParsedToolContent {
        diffs,
        terminal_output,
        text_detail: texts.join("\n"),
    }
}

fn extract_message_text(content: &Value) -> Option<String> {
    let kind = content.get("type").and_then(Value::as_str);
    match kind {
        Some("text") | None => content
            .get("text")
            .and_then(Value::as_str)
            .map(ToOwned::to_owned),
        Some("resource") => {
            let res = content.get("resource")?;
            if let Some(text) = res.get("text").and_then(Value::as_str) {
                let label = res.get("uri").and_then(Value::as_str).unwrap_or("嵌入资源");
                Some(format!("`{label}`\n{text}"))
            } else {
                let label = res.get("uri").and_then(Value::as_str).unwrap_or("未知资源");
                let mime = res
                    .get("mimeType")
                    .and_then(Value::as_str)
                    .unwrap_or("未知类型");
                Some(format!("资源：{label}（{mime}）"))
            }
        }
        Some("resource_link") => {
            let name = content
                .get("name")
                .or_else(|| content.get("title"))
                .or_else(|| content.get("uri"))
                .and_then(Value::as_str)
                .unwrap_or("资源引用");
            Some(format!("资源引用：`{name}`"))
        }
        Some(_) => None,
    }
}

fn fallback_raw_detail(call: &Value) -> Option<String> {
    let input = call.get("rawInput").and_then(format_raw_payload);
    let output = call.get("rawOutput").and_then(format_raw_payload);
    match (input, output) {
        (Some(i), Some(o)) => Some(format!("{i}\n\n{o}")),
        (Some(i), None) => Some(i),
        (None, Some(o)) => Some(o),
        (None, None) => None,
    }
}

fn detect_decision_category(call: &Value) -> DecisionCategory {
    let method = call
        .get("rawInput")
        .and_then(|r| r.get("method"))
        .and_then(Value::as_str);
    if matches!(method, Some("select" | "confirm"))
        || call.get("kind").and_then(Value::as_str) == Some("question")
    {
        DecisionCategory::ExtensionQuestion
    } else {
        DecisionCategory::Permission
    }
}

impl Permission {
    fn parse(id: &Value, params: &Value, token: u64) -> Option<Self> {
        let call_val = params.get("toolCall")?;
        let call = call_val.as_object()?;
        let category = detect_decision_category(call_val);
        let default_title = match category {
            DecisionCategory::ExtensionQuestion => "扩展询问",
            DecisionCategory::Permission => "请求权限",
        };
        let title = call
            .get("title")
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(default_title)
            .to_string();

        let parsed_content = call_val
            .get("content")
            .and_then(Value::as_array)
            .map(|parts| parse_tool_content_array(parts));
        let diffs = parsed_content
            .as_ref()
            .map(|p| p.diffs.clone())
            .unwrap_or_default();
        let detail = if let Some(parsed) = &parsed_content {
            if let Some(term) = &parsed.terminal_output {
                Some(term.clone())
            } else if !parsed.text_detail.trim().is_empty() {
                Some(parsed.text_detail.clone())
            } else if diffs.is_empty() {
                fallback_raw_detail(call_val)
            } else {
                None
            }
        } else if category == DecisionCategory::ExtensionQuestion {
            call_val
                .get("rawInput")
                .and_then(|r| r.get("description").or_else(|| r.get("message")))
                .and_then(Value::as_str)
                .filter(|s| !s.trim().is_empty())
                .map(ToOwned::to_owned)
        } else {
            fallback_raw_detail(call_val)
        };

        let mut tool_kind =
            parse_tool_kind(call.get("kind").and_then(Value::as_str)).unwrap_or(ToolKind::Other);
        if tool_kind == ToolKind::Other && !diffs.is_empty() {
            tool_kind = ToolKind::Edit;
        }

        let mut keys = Vec::new();
        let mut choices = Vec::new();
        let mut kinds = Vec::new();
        for option in params["options"].as_array()? {
            keys.push(option["optionId"].as_str()?.to_string());
            choices.push(option["name"].as_str()?.to_string());
            kinds.push(
                option
                    .get("kind")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string(),
            );
        }
        if keys.is_empty() || keys.iter().collect::<HashSet<_>>().len() != keys.len() {
            return None;
        }
        if choices.iter().collect::<HashSet<_>>().len() != choices.len() {
            for (index, label) in choices.iter_mut().enumerate() {
                *label = format!("{}. {label}", index + 1);
            }
        }
        let options = keys
            .iter()
            .zip(choices.iter())
            .zip(kinds)
            .map(|((option_id, label), kind)| DecisionChoice {
                option_id: option_id.clone(),
                label: label.clone(),
                kind,
            })
            .collect();
        Some(Self {
            id: id.clone(),
            decision: Decision {
                token,
                category,
                title,
                tool_kind,
                detail,
                diffs,
                choices,
                options,
            },
            keys,
        })
    }
}

impl Turn {
    fn new(turn_start: usize) -> Self {
        Self {
            turn_start,
            permissions: VecDeque::new(),
            cancel_deadline: None,
        }
    }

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
        let category = p.decision.category;
        let title = p.decision.title.clone();
        let selected = choice.to_owned();
        self.permissions.pop_front();
        update(state, |v| {
            v.blocks.push(Output::DecisionRecord {
                category,
                title,
                choice: Some(selected),
                outcome: DecisionOutcomeState::Selected,
            });
            v.decision = self.permissions.front().map(|p| p.decision.clone());
        });
        Ok(())
    }

    fn apply(&mut self, state: &Shared, event: &Value) {
        match event["sessionUpdate"].as_str() {
            Some("agent_message_chunk") => {
                let content = &event["content"];
                if let Some(chunk) = extract_message_text(content) {
                    if chunk.is_empty() {
                        return;
                    }
                    update(state, |v| match v.blocks.last_mut() {
                        Some(Output::Text { text }) => text.push_str(&chunk),
                        _ => v.blocks.push(Output::Text { text: chunk }),
                    });
                } else if let Some(kind) = content.get("type").and_then(Value::as_str) {
                    update(state, |v| {
                        v.blocks.push(Output::Note {
                            text: format!("暂不支持的内容（{kind}）"),
                        });
                    });
                }
            }
            Some("agent_thought_chunk") => {
                let Some(chunk) = extract_message_text(&event["content"]) else {
                    return;
                };
                if chunk.is_empty() {
                    return;
                }
                let floor = self.turn_start;
                update(state, |v| {
                    let start = floor.min(v.blocks.len());
                    if let Some(Output::Thought { text }) = v.blocks.last_mut() {
                        text.push_str(&chunk);
                        return;
                    }
                    // Late thinking deltas during prose streaming append to the active
                    // post-tool thought block rather than fracturing or overwriting prose.
                    if matches!(v.blocks.last(), Some(Output::Text { .. })) {
                        let last_boundary = v.blocks[start..]
                            .iter()
                            .rposition(|b| {
                                matches!(b, Output::Tool { .. } | Output::DecisionRecord { .. })
                            })
                            .map(|rel| start + rel + 1)
                            .unwrap_or(start);
                        if let Some(Output::Thought { text }) = v.blocks[last_boundary..]
                            .iter_mut()
                            .rev()
                            .find(|b| matches!(b, Output::Thought { .. }))
                        {
                            text.push_str(&chunk);
                            return;
                        }
                    }
                    v.blocks.push(Output::Thought { text: chunk });
                });
            }
            Some("tool_call" | "tool_call_update") => {
                let Some(tool_id) = event["toolCallId"].as_str().filter(|s| !s.is_empty()) else {
                    return;
                };
                let parsed_kind = parse_tool_kind(event.get("kind").and_then(Value::as_str));
                let parsed_status = event
                    .get("status")
                    .and_then(Value::as_str)
                    .map(parse_tool_status);
                let parsed_title = event
                    .get("title")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let parsed_locs = parse_locations(event);
                let has_locations_field = event.get("locations").is_some();
                let parsed_content = event
                    .get("content")
                    .and_then(Value::as_array)
                    .map(|parts| parse_tool_content_array(parts));
                let raw_fallback = fallback_raw_detail(event);
                let floor = self.turn_start;

                update(state, |v| {
                    let start = floor.min(v.blocks.len());
                    let existing_pos = v.blocks[start..]
                        .iter()
                        .rposition(|b| matches!(b, Output::Tool { id, .. } if id == tool_id))
                        .map(|rel| start + rel);
                    let pos = existing_pos.unwrap_or_else(|| {
                        v.blocks.push(Output::Tool {
                            id: tool_id.to_owned(),
                            kind: ToolKind::Other,
                            title: "工具调用".into(),
                            status: ToolStatus::Pending,
                            locations: Vec::new(),
                            diffs: Vec::new(),
                            terminal_output: None,
                            detail: String::new(),
                        });
                        v.blocks.len() - 1
                    });

                    if let Output::Tool {
                        kind,
                        title,
                        status,
                        locations,
                        diffs,
                        terminal_output,
                        detail,
                        ..
                    } = &mut v.blocks[pos]
                    {
                        if let Some(k) = parsed_kind {
                            *kind = k;
                        }
                        if let Some(t) = parsed_title {
                            *title = t;
                        }
                        if let Some(s) = parsed_status {
                            *status = s;
                        }
                        if has_locations_field {
                            *locations = parsed_locs;
                        }
                        if let Some(content) = parsed_content {
                            *diffs = content.diffs;
                            *terminal_output = content.terminal_output;
                            *detail = content.text_detail;
                        }
                        if diffs.is_empty()
                            && terminal_output.is_none()
                            && detail.is_empty()
                            && let Some(raw) = raw_fallback
                        {
                            *detail = raw;
                        }
                        if *kind == ToolKind::Other {
                            if !diffs.is_empty() {
                                *kind = ToolKind::Edit;
                            } else if terminal_output.is_some() {
                                *kind = ToolKind::Execute;
                            }
                        }
                    }
                });
            }
            Some("plan" | "plan_update") => {
                let container = event.get("plan").unwrap_or(event);
                let plan_id = container
                    .get("planId")
                    .or_else(|| event.get("planId"))
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let markdown = container
                    .get("markdown")
                    .and_then(Value::as_str)
                    .or_else(|| {
                        (container.get("type").and_then(Value::as_str) == Some("markdown"))
                            .then(|| container.get("content").and_then(Value::as_str))
                            .flatten()
                    })
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let entries_raw = container
                    .get("entries")
                    .or_else(|| container.get("items"))
                    .or_else(|| event.get("entries"))
                    .or_else(|| event.get("items"))
                    .and_then(Value::as_array);
                let entries: Vec<PlanEntry> = entries_raw
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|item| {
                                let content = item
                                    .get("content")
                                    .or_else(|| item.get("title"))
                                    .or_else(|| item.get("text"))
                                    .and_then(Value::as_str)?
                                    .trim();
                                if content.is_empty() {
                                    return None;
                                }
                                Some(PlanEntry {
                                    content: content.to_owned(),
                                    status: parse_plan_status(
                                        item.get("status").and_then(Value::as_str),
                                    ),
                                })
                            })
                            .collect()
                    })
                    .unwrap_or_default();

                let floor = self.turn_start;
                update(state, |v| {
                    let start = floor.min(v.blocks.len());
                    let existing = v.blocks[start..]
                        .iter()
                        .rposition(
                            |b| matches!(b, Output::Plan { plan_id: pid, .. } if *pid == plan_id),
                        )
                        .map(|rel| start + rel);
                    if markdown.is_none() && entries.is_empty() {
                        if let Some(idx) = existing {
                            v.blocks.remove(idx);
                        }
                        return;
                    }
                    let updated = Output::Plan {
                        plan_id,
                        markdown,
                        entries,
                    };
                    if let Some(idx) = existing {
                        v.blocks[idx] = updated;
                    } else {
                        v.blocks.push(updated);
                    }
                });
            }
            Some("usage_update") => {
                if let Some(cost) = super::UsageCost::parse(&event["cost"]) {
                    state.lock().unwrap().session_cost = Some(cost);
                }
                if let (Some(used), Some(size)) = (
                    event.get("used").and_then(Value::as_u64),
                    event.get("size").and_then(Value::as_u64),
                ) && size > 0
                {
                    update(state, |v| {
                        v.context_usage = Some(ContextUsage { used, size });
                    });
                }
            }
            Some("current_mode_update") => {
                if let Some(mode_id) = event["currentModeId"].as_str().filter(|s| !s.is_empty()) {
                    update(state, |v| {
                        v.mode_id = Some(mode_id.to_owned());
                        if let Some(cat) = &mut v.catalog {
                            cat.current_mode_id = Some(mode_id.to_owned());
                        }
                    });
                }
            }
            Some("session_info_update" | "available_commands_update" | "config_option_update") => {}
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

    pub async fn probe_session_catalog(&self, program: &Program) -> Result<SessionCatalog> {
        let mut stopped = self.stopped.subscribe();
        let mut slot = self.link.lock().await;
        if *stopped.borrow() {
            return Err("引擎已关闭".into());
        }
        let fresh = slot.is_none();
        let probe_dir = program.cwd(&std::env::temp_dir())?;
        let mut client = match slot.take() {
            Some(link) => link,
            None => Link::spawn(program, &probe_dir)?,
        };
        let request = async {
            if fresh {
                client.handshake().await?;
            }
            client.send("session/new", json!({"cwd": probe_dir, "mcpServers": []}))?;
            let session = client.response().await?;
            let mut catalog = parse_session_catalog_for(Some(program.provider), &session);
            // Antigravity returns effort options only for the active model. Switch
            // models on this disposable session, never on a user's conversation.
            if program.provider == Provider::Antigravity
                && let Some(key) = catalog.model_config_id.as_deref()
                && let Some(id) = session["sessionId"].as_str()
            {
                for model in &mut catalog.models {
                    let effort = if Some(&model.id) == catalog.current_model_id.as_ref() {
                        super::ModelEffort {
                            current: catalog.current_thought_level.clone(),
                            levels: catalog.thought_levels.clone(),
                        }
                    } else {
                        client.send(
                            "session/set_config_option",
                            json!({"sessionId":id,"configId":key,"value":model.id}),
                        )?;
                        let selected = parse_session_catalog(&client.response().await?);
                        if selected.current_model_id.as_ref() != Some(&model.id) {
                            return Err(format!("ACP 未确认切换至 {}", model.name));
                        }
                        super::ModelEffort {
                            current: selected.current_thought_level,
                            levels: selected.thought_levels,
                        }
                    };
                    model.effort = Some(effort);
                }
            }
            Ok::<_, String>(catalog)
        };
        let result = tokio::select! {
            _ = stopped.changed() => Err("引擎已关闭".into()),
            reply = timeout(Duration::from_secs(15), request) =>
                reply.unwrap_or_else(|_| Err("读取模型列表超时".into())),
        };
        if result.is_ok() {
            *slot = Some(client);
        } else {
            client.io.close().await;
        }
        result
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
    let result = link.initialize(&cwd, &state, Some(native), None).await;
    link.io.close().await;
    let mut guard = state.lock().unwrap();
    Ok(history::HistoryReplay {
        blocks: result?,
        model: guard.view.model.take(),
        model_id: guard.view.model_id.take(),
        thought_level: guard.view.thought_level.take(),
        mode_id: guard.view.mode_id.take(),
        catalog: guard.view.catalog.take(),
    })
}

fn parse_session_catalog(payload: &Value) -> SessionCatalog {
    parse_session_catalog_for(None, payload)
}

fn parse_session_catalog_for(provider: Option<Provider>, payload: &Value) -> SessionCatalog {
    let mut out = SessionCatalog::default();
    if let Some(configs) = payload["configOptions"].as_array() {
        for item in configs {
            let Some(id) = item["id"].as_str() else {
                continue;
            };
            let category = item["category"].as_str().unwrap_or("");
            if category == "model" || (category.is_empty() && id == "model") {
                out.model_config_id = Some(id.to_owned());
                out.current_model_id = item["currentValue"].as_str().map(ToOwned::to_owned);
                if let Some(options) = item["options"].as_array() {
                    out.models = options
                        .iter()
                        .filter_map(|opt| {
                            let val = opt["value"].as_str()?;
                            let name = opt["name"].as_str().unwrap_or(val);
                            Some(ModelOption {
                                effort: None,
                                id: val.to_owned(),
                                name: name.to_owned(),
                            })
                        })
                        .collect();
                }
            } else if category == "thought_level"
                || id == "thought_level"
                || id == "reasoning_effort"
            {
                out.thought_config_id = Some(id.to_owned());
                out.current_thought_level = item["currentValue"].as_str().map(ToOwned::to_owned);
                if let Some(options) = item["options"].as_array() {
                    out.thought_levels = options
                        .iter()
                        .filter_map(|opt| {
                            let val = opt["value"].as_str()?;
                            let name = opt["name"].as_str().unwrap_or(val);
                            Some(ConfigOptionChoice {
                                value: val.to_owned(),
                                name: name.to_owned(),
                            })
                        })
                        .collect();
                }
            } else if category == "mode" || (category.is_empty() && id == "mode") {
                out.mode_config_id = Some(id.to_owned());
                out.current_mode_id = item["currentValue"].as_str().map(ToOwned::to_owned);
                if let Some(options) = item["options"].as_array() {
                    out.modes = options
                        .iter()
                        .filter_map(|opt| {
                            let val = opt["value"].as_str()?;
                            let name = opt["name"].as_str().unwrap_or(val);
                            let description = opt["description"]
                                .as_str()
                                .filter(|s| !s.is_empty())
                                .map(ToOwned::to_owned);
                            Some(ModeOption {
                                id: val.to_owned(),
                                name: name.to_owned(),
                                description,
                            })
                        })
                        .collect();
                }
            }
        }
    }
    if out.models.is_empty() && out.current_model_id.is_none() {
        let models = &payload["models"];
        out.current_model_id = models["currentModelId"].as_str().map(ToOwned::to_owned);
        if let Some(list) = models["availableModels"].as_array() {
            out.models = list
                .iter()
                .filter_map(|m| {
                    let id = m["modelId"].as_str()?;
                    let name = m["name"].as_str().unwrap_or(id);
                    Some(ModelOption {
                        effort: None,
                        id: id.to_owned(),
                        name: name.to_owned(),
                    })
                })
                .collect();
        }
    }
    if out.modes.is_empty() && out.current_mode_id.is_none() {
        let modes = &payload["modes"];
        out.current_mode_id = modes["currentModeId"].as_str().map(ToOwned::to_owned);
        if let Some(list) = modes["availableModes"].as_array() {
            out.modes = list
                .iter()
                .filter_map(|m| {
                    let id = m["id"].as_str()?;
                    let name = m["name"].as_str().unwrap_or(id);
                    let description = m["description"]
                        .as_str()
                        .filter(|s| !s.is_empty())
                        .map(ToOwned::to_owned);
                    Some(ModeOption {
                        id: id.to_owned(),
                        name: name.to_owned(),
                        description,
                    })
                })
                .collect();
        }
    }
    if provider == Some(Provider::Antigravity)
        && !out.modes.is_empty()
        && !out.modes.iter().any(|m| m.id == AGY_FULL_ACCESS_MODE_ID)
    {
        out.modes.push(ModeOption {
            id: AGY_FULL_ACCESS_MODE_ID.to_owned(),
            name: "Full access".to_owned(),
            description: Some(
                "Auto-approve all tool permission requests (agy acp --dangerously-skip-permissions)."
                    .to_owned(),
            ),
        });
    }
    out
}

fn merge_catalog(base: &SessionCatalog, mut incoming: SessionCatalog) -> SessionCatalog {
    if incoming.model_config_id.is_none() {
        incoming.model_config_id.clone_from(&base.model_config_id);
    }
    if incoming.current_model_id.is_none() {
        incoming.current_model_id.clone_from(&base.current_model_id);
    }
    if incoming.models.is_empty() {
        incoming.models.clone_from(&base.models);
    }
    if incoming.thought_config_id.is_none() {
        incoming
            .thought_config_id
            .clone_from(&base.thought_config_id);
    }
    if incoming.current_thought_level.is_none() {
        incoming
            .current_thought_level
            .clone_from(&base.current_thought_level);
    }
    if incoming.thought_levels.is_empty() {
        incoming.thought_levels.clone_from(&base.thought_levels);
    }
    if incoming.mode_config_id.is_none() {
        incoming.mode_config_id.clone_from(&base.mode_config_id);
    }
    if incoming.current_mode_id.is_none() {
        incoming.current_mode_id.clone_from(&base.current_mode_id);
    }
    if incoming.modes.is_empty() {
        incoming.modes.clone_from(&base.modes);
    }
    incoming
}

fn apply_catalog_to_state(state: &Shared, catalog: &SessionCatalog) {
    let display_model = catalog.current_model_id.as_deref().map(|id| {
        catalog
            .models
            .iter()
            .find(|m| m.id == id)
            .map(|m| m.name.as_str())
            .unwrap_or(id)
            .to_owned()
    });
    update(state, |v| {
        if let Some(name) = display_model {
            v.model = Some(name);
        }
        if let Some(id) = &catalog.current_model_id {
            v.model_id = Some(id.clone());
        }
        if catalog.current_model_id.is_some() || catalog.current_thought_level.is_some() {
            v.thought_level.clone_from(&catalog.current_thought_level);
        }
        if let Some(mode_id) = &catalog.current_mode_id {
            v.mode_id = Some(mode_id.clone());
        }
        if !catalog.models.is_empty()
            || !catalog.thought_levels.is_empty()
            || !catalog.modes.is_empty()
        {
            v.catalog = Some(catalog.clone());
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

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
        let mut turn = Turn::new(0);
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
        assert!(matches!(
            state.view.blocks.as_slice(),
            [
                Output::Tool {
                    title,
                    status: ToolStatus::Completed,
                    ..
                },
                Output::Tool { title: other, .. }
            ] if title == "a" && other == "b"
        ));
    }

    #[test]
    fn synthetic_cli_fixtures_reduce_to_expected_blocks() {
        let raw = include_str!("../../../../docs/V1/fixtures/cli-output.synthetic.jsonl");
        let mut by_session: HashMap<String, Shared> = HashMap::new();
        let mut turns: HashMap<String, Turn> = HashMap::new();

        for line in raw.lines().filter(|l| !l.trim().is_empty()) {
            let frame: Value = serde_json::from_str(line).unwrap();
            let method = frame["method"].as_str().unwrap_or("");
            let Some(sid) = frame["params"]["sessionId"].as_str() else {
                // Connection-level settings notification (e.g. Grok _x.ai/settings/update)
                continue;
            };
            let state = by_session.entry(sid.to_owned()).or_default();
            let turn = turns.entry(sid.to_owned()).or_insert_with(|| Turn::new(0));
            if method == "session/update" {
                turn.apply(state, &frame["params"]["update"]);
            } else if method == "session/request_permission" {
                let perm = Permission::parse(&frame["id"], &frame["params"], 1).unwrap();
                update(state, |v| v.decision = Some(perm.decision));
            }
        }

        // 1. agy-demo: one completed edit preserving title & single final diff
        let agy = by_session["agy-demo"].lock().unwrap();
        assert_eq!(agy.view.blocks.len(), 1);
        assert!(matches!(
            &agy.view.blocks[0],
            Output::Tool {
                kind: ToolKind::Edit,
                title,
                status: ToolStatus::Completed,
                diffs,
                ..
            } if title == "编辑 a.txt"
                && diffs.len() == 1
                && diffs[0].old_text.as_deref() == Some("原文")
                && diffs[0].new_text == "完成"
        ));

        // 2. codex-demo: single plan snapshot + merged fenced code text
        let codex = by_session["codex-demo"].lock().unwrap();
        assert_eq!(codex.view.blocks.len(), 2);
        assert!(matches!(
            &codex.view.blocks[0],
            Output::Plan {
                plan_id: Some(pid),
                markdown: Some(md),
                ..
            } if pid == "p1" && md == "# 计划\n读取、验证"
        ));
        assert!(matches!(
            &codex.view.blocks[1],
            Output::Text { text } if text == "```swift\nprint(1)\n```"
        ));

        // 3. grok-demo: thought, 2-step plan, and prose distinct; settings notice ignored
        let grok = by_session["grok-demo"].lock().unwrap();
        assert_eq!(grok.view.blocks.len(), 3);
        assert!(
            matches!(&grok.view.blocks[0], Output::Thought { text } if text == "检查测试结果。")
        );
        assert!(matches!(
            &grok.view.blocks[1],
            Output::Plan { entries, .. } if entries.len() == 2 && entries[0].status == PlanStatus::Completed
        ));
        assert!(matches!(&grok.view.blocks[2], Output::Text { text } if text == "验证通过。"));

        // 4. pi-demo: extension question recognized, 25% context usage recorded off-stream
        let pi = by_session["pi-demo"].lock().unwrap();
        assert!(pi.view.blocks.is_empty());
        assert_eq!(
            pi.view.context_usage,
            Some(ContextUsage {
                used: 250,
                size: 1000
            })
        );
        let decision = pi.view.decision.as_ref().unwrap();
        assert_eq!(decision.category, DecisionCategory::ExtensionQuestion);
        assert_eq!(decision.title, "选择输出格式");
        assert_eq!(decision.options.len(), 2);
        assert_eq!(decision.options[0].kind, "allow_once");
    }

    #[test]
    fn strips_ansi_and_preserves_empty_vs_missing_diff_old_text() {
        assert_eq!(
            strip_ansi("\u{1b}[32mPASS\u{1b}[0m \u{1b}]0;title\u{07}ok\r\n"),
            "PASS ok\n"
        );
        let parts = vec![
            json!({"type": "diff", "path": "new.swift", "oldText": "", "newText": "let x = 1"}),
            json!({"type": "diff", "path": "pi.swift", "newText": "let y = 2"}),
            json!({"type": "terminal", "terminalId": "term-1"}),
        ];
        let parsed = parse_tool_content_array(&parts);
        assert_eq!(parsed.diffs[0].old_text.as_deref(), Some(""));
        assert_eq!(parsed.diffs[1].old_text, None);
        assert_eq!(parsed.terminal_output.as_deref(), Some("输出不可用"));
    }

    #[test]
    fn parses_config_options_and_legacy_models() {
        let payload = json!({
            "configOptions": [
                {
                    "id": "model",
                    "category": "model",
                    "currentValue": "gpt-6.3-astra",
                    "options": [
                        {"value": "gpt-6.3-astra", "name": "6.3 Astra"},
                        {"value": "gpt-6.2-sol", "name": "6.2 Sol"}
                    ]
                },
                {
                    "id": "reasoning_effort",
                    "category": "thought_level",
                    "currentValue": "medium",
                    "options": [
                        {"value": "low", "name": "Low"},
                        {"value": "medium", "name": "Medium"},
                        {"value": "high", "name": "High"}
                    ]
                },
                {
                    "id": "mode",
                    "category": "mode",
                    "currentValue": "workspace-write",
                    "options": [
                        {"value": "read-only", "name": "Read-only", "description": "Ask before edits"},
                        {"value": "workspace-write", "name": "Workspace access", "description": "Edit workspace files"}
                    ]
                }
            ]
        });
        let catalog = parse_session_catalog(&payload);
        assert_eq!(catalog.model_config_id.as_deref(), Some("model"));
        assert_eq!(catalog.current_model_id.as_deref(), Some("gpt-6.3-astra"));
        assert_eq!(catalog.models.len(), 2);
        assert_eq!(
            catalog.thought_config_id.as_deref(),
            Some("reasoning_effort")
        );
        assert_eq!(catalog.current_thought_level.as_deref(), Some("medium"));
        assert_eq!(catalog.thought_levels.len(), 3);
        assert_eq!(catalog.mode_config_id.as_deref(), Some("mode"));
        assert_eq!(catalog.current_mode_id.as_deref(), Some("workspace-write"));
        assert_eq!(catalog.modes.len(), 2);
        assert_eq!(catalog.modes[1].name, "Workspace access");
        assert_eq!(
            catalog.modes[1].description.as_deref(),
            Some("Edit workspace files")
        );

        let fallback = parse_session_catalog(&json!({
            "models": {
                "currentModelId": "cached-model",
                "availableModels": [{"modelId": "cached-model", "name": "Cached Model"}]
            },
            "modes": {
                "currentModeId": "default",
                "availableModes": [{"id": "default", "name": "Default", "description": "Ask first"}]
            }
        }));
        assert_eq!(fallback.current_model_id.as_deref(), Some("cached-model"));
        assert_eq!(fallback.models.len(), 1);
        assert_eq!(fallback.models[0].name, "Cached Model");
        assert_eq!(fallback.mode_config_id, None);
        assert_eq!(fallback.current_mode_id.as_deref(), Some("default"));
        assert_eq!(fallback.modes.len(), 1);
        assert_eq!(fallback.modes[0].name, "Default");

        let agy_catalog = parse_session_catalog_for(
            Some(Provider::Antigravity),
            &json!({
                "modes": {
                    "currentModeId": "default",
                    "availableModes": [{"id": "default", "name": "Default"}]
                }
            }),
        );
        assert_eq!(agy_catalog.modes.len(), 2);
        assert_eq!(agy_catalog.modes[1].id, AGY_FULL_ACCESS_MODE_ID);
    }
}
