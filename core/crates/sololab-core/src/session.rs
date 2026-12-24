pub(crate) mod pi;
mod steering;
use super::history::HistoryError;
use super::{
    AcpBackgroundTask, Command, ConfigOptionChoice, ContextUsage, Decision, DecisionCategory,
    DecisionChoice, DecisionOutcomeState, EndpointHealth, EndpointProbe, FileDiff, ForkedSession,
    HistoryEntry, MediaKind, MediaPayload, ModeOption, ModelOption, NativeSession, Output,
    PlanEntry, PlanStatus, Program, Provider, QuestionPromptItem, SessionCatalog, Shared,
    SlashCommandItem, SubagentSnapshot, ToolKind, ToolStatus, TurnConfig, TurnView, history,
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

const AGY_FULL_ACCESS_MODE_ID: &str = "dangerously-skip-permissions";
const WARM_LINK_IDLE_TIMEOUT: Duration = Duration::from_secs(90);

fn set_warm_link(state: &Shared, warm: bool) {
    let mut guard = state.lock().unwrap();
    guard.warm_link = warm;
    if !warm {
        guard.can_steer = false;
    }
}

fn set_can_steer(state: &Shared, can_steer: bool) {
    let mut guard = state.lock().unwrap();
    guard.can_steer = can_steer;
    guard.view.can_steer = can_steer;
    guard.dirty = true;
}

fn set_can_fork(state: &Shared, can_fork: bool) {
    let mut guard = state.lock().unwrap();
    guard.can_fork = can_fork;
    guard.view.can_fork = can_fork;
    guard.dirty = true;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ArchiveProtocol {
    None,
    Standard,
    SessionIndex,
}

struct Link {
    browser: Option<std::sync::Arc<super::browser::Grant>>,
    browser_supported: bool,
    io: Connection,
    provider: Provider,
    session: String,
    resources: bool,
    images: bool,
    request: u64,
    can_load: bool,
    can_list: bool,
    can_query_quota: bool,
    can_query_auth_status: bool,
    grok_shell: bool,
    pi_session_stats: bool,
    pi_startup_echo: Option<String>,
    pi_prompt_names: HashSet<String>,
    pi_baseline: Option<pi::Report>,
    discard_after_turn: bool,
    can_read_session: bool,
    can_close_session: bool,
    can_steer: bool,
    can_fork_session: bool,
    archive_protocol: ArchiveProtocol,
    skip_permissions: bool,
    new_session: bool,
    previous_cost: Option<super::UsageCost>,
    commands_session: Option<String>,
    pending_commands: Vec<SlashCommandItem>,
    has_pending_commands: bool,
}

struct Permission {
    id: Value,
    decision: Decision,
    keys: Vec<String>,
}

struct SubagentTrack {
    session_id: String,
    parent_session_id: Option<String>,
    title: String,
    role: Option<String>,
    status: ToolStatus,
    current_step: Option<String>,
    recent_steps: Vec<String>,
    summary_buf: String,
    can_cancel: bool,
}

impl SubagentTrack {
    fn display_title(&self) -> String {
        if let Some(role) = self.role.as_deref().filter(|s| !s.is_empty())
            && !self.title.eq_ignore_ascii_case(role)
            && self.title != "Agent"
        {
            format!("子 Agent · {}（{}）", self.title, role)
        } else if !self.title.is_empty() && self.title != "Agent" {
            format!("子 Agent · {}", self.title)
        } else if let Some(role) = self.role.as_deref().filter(|s| !s.is_empty()) {
            format!("子 Agent · {role}")
        } else {
            "子 Agent".into()
        }
    }

    fn summary_preview(&self) -> Option<String> {
        let trimmed = self.summary_buf.trim();
        if trimmed.is_empty() {
            return None;
        }
        const MAX_SUMMARY_BYTES: usize = 4096;
        if trimmed.len() <= MAX_SUMMARY_BYTES {
            Some(trimmed.to_owned())
        } else {
            let end = trimmed.floor_char_boundary(MAX_SUMMARY_BYTES);
            Some(format!("{}…", &trimmed[..end]))
        }
    }

    fn snapshot(&self, is_replay: bool) -> SubagentSnapshot {
        SubagentSnapshot {
            session_id: self.session_id.clone(),
            parent_session_id: self.parent_session_id.clone(),
            title: self.title.clone(),
            role: self.role.clone(),
            status: self.status,
            current_step: self.current_step.clone(),
            recent_steps: self.recent_steps.clone(),
            summary: self.summary_preview(),
            can_cancel: !is_replay
                && self.can_cancel
                && matches!(self.status, ToolStatus::Pending | ToolStatus::InProgress),
        }
    }
}

struct Turn {
    browser_calls: HashMap<String, super::browser::BrowserCall>,
    subagents: HashMap<String, SubagentTrack>,
    turn_start: usize,
    is_replay: bool,
    provider: Option<Provider>,
    skip_permissions: bool,
    last_user_msg_id: Option<String>,
    last_agent_msg_id: Option<String>,
    permissions: VecDeque<Permission>,
    approval_batch_completed: u32,
    approval_tool_counts: HashMap<String, u32>,
    cancel_deadline: Option<Instant>,
}

fn finish_subagents(blocks: &mut [Output], interrupted: bool) {
    for block in blocks {
        if let Output::Tool {
            status,
            subagent: Some(sub),
            ..
        } = block
        {
            sub.can_cancel = false;
            if matches!(
                *status,
                ToolStatus::Pending | ToolStatus::InProgress | ToolStatus::Unknown
            ) {
                let final_status = if interrupted {
                    ToolStatus::Interrupted
                } else {
                    ToolStatus::Completed
                };
                *status = final_status;
                sub.status = final_status;
            }
        }
    }
}

fn finish(state: &Shared, message: Option<String>, diagnostic: Option<String>) {
    update(state, |v| {
        v.running = false;
        super::browser::finish_tools(&mut v.blocks);
        finish_subagents(&mut v.blocks, message.is_some());
        if let Some(pending) = v.decision.take() {
            v.blocks.push(Output::DecisionRecord {
                category: pending.category,
                title: pending.title,
                choice: None,
                outcome: DecisionOutcomeState::Expired,
            });
        }
        if let Some(diag) = diagnostic {
            v.diagnostic = Some(diag);
        }
        if let Some(text) = message {
            v.blocks.push(Output::Note { text });
        } else if v.submitted
            && v.blocks.iter().any(|block| match block {
                Output::Text { text } => !text.trim().is_empty(),
                Output::Code { source, .. } => !source.trim().is_empty(),
                Output::Media { .. } => true,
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

pub async fn run(program: Program, mut rx: Receiver<Command>, state: Shared) {
    let mut link: Option<Link> = None;
    loop {
        let command = if link.is_some() {
            match timeout(WARM_LINK_IDLE_TIMEOUT, rx.recv()).await {
                Ok(Some(cmd)) => cmd,
                Ok(None) => break,
                Err(_) => {
                    if let Some(existing) = link.take() {
                        existing.close().await;
                    }
                    set_warm_link(&state, false);
                    continue;
                }
            }
        } else {
            let Some(cmd) = rx.recv().await else {
                break;
            };
            cmd
        };
        let Command::Send(directory, browser, text, files, native, cached, config) = command else {
            match command {
                Command::Release => {
                    if let Some(existing) = link.take() {
                        existing.close().await;
                    }
                    set_warm_link(&state, false);
                }
                Command::Rewind(cursor_id, reply_tx) => {
                    let res = if let Some(client) = link.as_mut() {
                        client.rewind_open_session(&cursor_id).await
                    } else {
                        Err("当前会话未驻留连接，请重试回退。".into())
                    };
                    let _ = reply_tx.send(res);
                }
                Command::StopBackgroundTask(task_id, reply_tx) => {
                    let stopped = if let Some(client) = link.as_mut() {
                        client.stop_async_task_now(&task_id, &state).await
                    } else {
                        false
                    };
                    let _ = reply_tx.send(stopped);
                }
                _ => {}
            }
            continue;
        };
        let want_skip_permissions = program.provider == Provider::Antigravity
            && config.as_deref().and_then(|c| c.mode_id.as_deref())
                == Some(AGY_FULL_ACCESS_MODE_ID);
        let mut cached = cached;
        let pi_command = (program.provider == Provider::Pi && files.is_empty())
            .then(|| {
                text.split_whitespace()
                    .next()?
                    .strip_prefix('/')
                    .map(str::to_owned)
            })
            .flatten();
        let setup = async {
            let blocks = prompt::prepare(text, files).await?;
            if let Some(existing) = &link {
                if existing.provider == Provider::Pi && existing.can_load {
                    let bound = state.lock().unwrap().bound.clone();
                    if !bound
                        .as_ref()
                        .zip(native.as_ref())
                        .is_some_and(|(prev, next)| {
                            prev.session_id == next.session_id
                                && history::same_dir(&prev.cwd, &next.cwd)
                        })
                    {
                        return Err("Pi 会话或原目录已改变，已阻止发送，请重新同步。".into());
                    }
                }
                let browser_changed = existing.browser.is_some() != browser.is_some();
                let permission_flag_changed = existing.skip_permissions != want_skip_permissions;
                let session_changed = native.as_ref().is_some_and(|n| {
                    !existing.session.is_empty() && existing.session != n.session_id
                });
                if browser_changed || permission_flag_changed || session_changed {
                    if existing.can_load || native.is_none() {
                        link.take().unwrap().close().await;
                        set_warm_link(&state, false);
                    } else if browser_changed {
                        return Err("当前连接无法重新加载浏览器配置。".into());
                    } else {
                        return Err(
                            "当前 ACP 入口不支持续接，无法在已有会话中切换完全访问权限进程模式。"
                                .into(),
                        );
                    }
                }
            }
            if let Some(client) = &mut link {
                client.validate_prompt(&blocks)?;
                if let Some(cfg) = config.as_deref() {
                    client.apply_config(cfg, &state).await?;
                }
                let current_catalog = state.lock().unwrap().view.catalog.clone();
                if let Some(cat) = &current_catalog {
                    apply_catalog_to_state(&state, cat);
                }
                let bound = state.lock().unwrap().bound.clone();
                let fork_supported = client.can_fork_session;
                set_can_fork(&state, fork_supported);
                if let Some(target) = bound {
                    update(&state, |view| view.native = Some(target));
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
                client.browser = browser;
                let replay = client
                    .initialize(&cwd, &state, native.as_ref(), config.as_deref(), &blocks)
                    .await?;
                let target = NativeSession {
                    session_id: client.session.clone(),
                    cwd: cwd.to_string_lossy().into_owned(),
                };
                let fork_supported = client.can_fork_session;
                state.lock().unwrap().bound = Some(target.clone());
                set_can_fork(&state, fork_supported);
                let merged = if native.is_some() {
                    let merged = history::reconcile_for_provider(
                        program.provider,
                        std::mem::take(&mut cached),
                        replay,
                    )?;
                    if pi_command.is_some() {
                        cached.clone_from(&merged);
                    } else if program.provider == Provider::Pi {
                        // A hook may navigate the tree during a regular prompt.
                        // Retain the replay anchors, without copying tool output
                        // or media, in case the session title changes mid-turn.
                        cached.extend(
                            merged
                                .iter()
                                .filter(|b| matches!(b, Output::Prompt { .. }))
                                .cloned(),
                        );
                    }
                    Some(merged)
                } else {
                    None
                };
                update(&state, |view| {
                    view.native = Some(target);
                    view.replay = merged;
                });
            }
            let client = link.as_mut().unwrap();
            let before = client.pi_before_turn(&state).await?;
            Ok::<_, HistoryError>((blocks, before))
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
        let (blocks, before) = match result {
            Ok(blocks) => blocks,
            Err(message) => {
                let diag = link
                    .as_ref()
                    .and_then(|l| l.io.stderr_tail())
                    .and_then(|raw| redact_diagnostic(&raw));
                if link
                    .as_ref()
                    .is_some_and(|l| l.session.is_empty() || l.can_load || l.browser.is_some())
                {
                    link.take().unwrap().close().await;
                    set_warm_link(&state, false);
                }
                match message {
                    HistoryError::InUse => update(&state, |view| {
                        view.running = false;
                        view.session_in_use = true;
                    }),
                    HistoryError::PiBranchChanged => update(&state, |view| {
                        view.running = false;
                        view.pi_branch_changed = true;
                    }),
                    HistoryError::Unavailable { message } => finish(&state, Some(message), diag),
                }
                continue;
            }
        };
        let client = link.as_mut().unwrap();
        let advertised = pi_command.as_deref().is_some_and(|name| {
            !history::pi_control(name) && client.pending_commands.iter().any(|c| c.name == name)
        });
        let result = client
            .prompt(blocks, before.as_ref(), &mut rx, &state)
            .await;
        if result == Ok(None) && client.provider == Provider::Pi && client.can_load {
            client
                .verify_pi_turn(
                    &program,
                    &state,
                    before.as_ref(),
                    cached,
                    advertised,
                    pi_command.as_deref(),
                )
                .await;
        }
        if client.provider == Provider::Pi && (result != Ok(None) || client.discard_after_turn) {
            state.lock().unwrap().view.session_title = None;
        }
        // No new Send is accepted before finish(). A Steer already placed in
        // the channel just as the reply arrived was never sent to the adapter.
        while let Ok(command) = rx.try_recv() {
            if let Command::Steer(text, files) = command {
                update(&state, |v| {
                    v.uninjected_steers.push(super::UninjectedSteer {
                        text,
                        files,
                        retry_when_idle: result == Ok(None),
                    })
                });
            }
        }
        let stderr_diag = if result.is_err() {
            client
                .io
                .stderr_tail()
                .and_then(|raw| redact_diagnostic(&raw))
        } else {
            None
        };
        let client_can_reload = client.can_load;
        let keep_warm = result.is_ok()
            && !client.discard_after_turn
            && (matches!(client.provider, Provider::Antigravity | Provider::Codex)
                || (client.provider == Provider::Pi && client.can_load && result == Ok(None)))
            && client.browser.is_none();
        if keep_warm {
            set_warm_link(&state, true);
        } else if client_can_reload || client.browser.is_some() {
            set_warm_link(&state, false);
            link.take().unwrap().close().await;
        }
        match result {
            Ok(reason) => finish(&state, reason, None),
            Err(message) => {
                if client_can_reload {
                    finish(&state, Some(message), stderr_diag);
                    continue;
                }
                set_warm_link(&state, false);
                rx.close();
                finish(&state, Some(message), stderr_diag);
                break;
            }
        }
    }
    set_warm_link(&state, false);
    if let Some(link) = link {
        link.close().await
    }
}

impl Link {
    async fn close(mut self) {
        if self.browser.is_none()
            && self.can_close_session
            && !self.session.is_empty()
            && self
                .send("session/close", json!({"sessionId": self.session}))
                .is_ok()
        {
            let _ = timeout(Duration::from_millis(250), self.response()).await;
        }
        if let Some(grant) = self.browser {
            grant.released(self.io.close_verified().await);
        } else {
            self.io.close().await;
        }
    }

    fn spawn(program: &Program, cwd: &Path) -> Result<Self> {
        Self::spawn_with_options(program, cwd, false)
    }

    fn spawn_with_options(program: &Program, cwd: &Path, skip_permissions: bool) -> Result<Self> {
        let args: &[&str] = match (program.provider, skip_permissions) {
            (Provider::Antigravity, true) => &["acp", "--dangerously-skip-permissions"],
            (Provider::Antigravity, false) => &["acp"],
            (Provider::Grok, _) => &["agent", "stdio"],
            (Provider::Codex | Provider::Pi, _) => &[],
        };
        // Apply the managed defaults even for launchers installed before V2.
        // A custom entry point must declare its own embeddedContext capability.
        let env: &[(&str, &str)] = if program.provider != Provider::Pi {
            &[]
        } else if std::env::var_os("HOME").is_some_and(|home| {
            program.path == PathBuf::from(home).join(".local/share/sololab/bin/pi-acp")
        }) {
            &[
                ("PI_SKIP_VERSION_CHECK", "1"),
                ("PI_ACP_ENABLE_EMBEDDED_CONTEXT", "true"),
            ]
        } else {
            &[("PI_SKIP_VERSION_CHECK", "1")]
        };
        let io = Connection::spawn_with_env(&program.path, args, cwd, env)?;
        Ok(Self {
            io,
            browser: None,
            browser_supported: false,
            provider: program.provider,
            session: String::new(),
            request: 0,
            can_load: false,
            can_list: false,
            can_query_quota: false,
            can_query_auth_status: false,
            grok_shell: false,
            pi_session_stats: false,
            pi_startup_echo: None,
            pi_prompt_names: HashSet::new(),
            pi_baseline: None,
            discard_after_turn: false,
            can_read_session: false,
            can_close_session: false,
            can_steer: false,
            can_fork_session: false,
            archive_protocol: ArchiveProtocol::None,
            new_session: false,
            previous_cost: None,
            commands_session: None,
            pending_commands: Vec::new(),
            has_pending_commands: false,
            resources: false,
            images: false,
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
        self.receive_result(None).await.map_err(|e| e.to_string())
    }
    async fn receive_result(
        &mut self,
        replay: Option<(&str, &Shared)>,
    ) -> std::result::Result<Value, HistoryError> {
        let mut turn = Turn::new_with_mode(0, true);
        loop {
            let mut frame = self.io.receive().await?;
            if frame.get("method").is_some() {
                if frame.get("id").is_some() {
                    self.reject_request(&frame)?
                } else {
                    let params = &frame["params"];
                    if frame["method"] == "session/update" {
                        let u = &params["update"];
                        if self.consume_startup_echo(params) {
                            continue;
                        }
                        self.record_commands(params);
                        if let Some((id, state)) = replay {
                            if params["sessionId"] == id {
                                turn.apply(state, u);
                            } else if let Some(child_sid) = params["sessionId"].as_str()
                                && turn.owns_subagent(child_sid)
                            {
                                turn.apply_child_update(state, child_sid, u);
                            }
                        }
                    }
                }
            } else if frame["id"] == self.request {
                if !frame["error"].is_null() {
                    let error = &frame["error"];
                    if error["data"]["reason"] == "thread_active_writer" {
                        return Err(HistoryError::InUse);
                    }
                    return Err(error_text(error).into());
                }
                if !frame["result"].is_object() {
                    return Err("ACP 响应缺少结果。".into());
                }
                if let Some((_, state)) = replay {
                    let mut guard = state.lock().unwrap();
                    super::browser::finish_tools(&mut guard.view.blocks);
                    finish_subagents(&mut guard.view.blocks, false);
                }
                return Ok(frame["result"].take());
            }
        }
    }

    // Consume only the first matching echo, never classify replies by their wording.
    fn consume_startup_echo(&mut self, params: &Value) -> bool {
        if self.pi_startup_echo.is_none()
            || params["sessionId"] != self.session
            || params["update"]["sessionUpdate"] != "agent_message_chunk"
        {
            return false;
        }
        self.pi_startup_echo.take().as_deref() == params["update"]["content"]["text"].as_str()
    }

    fn record_commands(&mut self, params: &Value) -> bool {
        let update = &params["update"];
        if update["sessionUpdate"] != "available_commands_update"
            || !update["availableCommands"].is_array()
            || (!self.session.is_empty() && params["sessionId"] != self.session)
        {
            return false;
        }
        self.commands_session = params["sessionId"].as_str().map(String::from);
        self.pending_commands = parse_slash_commands(&update["availableCommands"]);
        self.label_pi_prompts();
        self.has_pending_commands = true;
        true
    }

    // Updates can arrive after the prompt finishes, while an in-flight
    // steering request is still awaiting its own response.
    fn apply_root_update(&mut self, state: &Shared, turn: &mut Turn, params: &Value) {
        if self.consume_startup_echo(params) {
            return;
        }
        if self.record_commands(params) && self.provider == Provider::Pi {
            self.publish_pi_commands(state);
            return;
        }
        turn.apply(state, &params["update"]);
    }

    async fn new_probe(&mut self, cwd: &Path) -> Result<Value> {
        self.session.clear();
        self.commands_session = None;
        self.pending_commands.clear();
        self.pi_prompt_names.clear();
        self.has_pending_commands = false;
        self.send("session/new", json!({"cwd": cwd, "mcpServers": []}))?;
        let session = self.response().await?;
        self.session = session["sessionId"]
            .as_str()
            .ok_or("缺少 ACP 探测会话 ID")?
            .into();
        if self.provider == Provider::Pi {
            self.pi_startup_info(&session);
        }
        Ok(session)
    }

    // Only change models on the disposable probe, never on a user's warm session.
    // Some adapters re-fetch their entire catalog on every set_config_option.
    async fn probe_model_options(
        &mut self,
        catalog: &mut SessionCatalog,
        target: Option<&str>,
    ) -> Result<()> {
        let lazy = self.provider == Provider::Pi || catalog.models.len() > 8;
        for model in &mut catalog.models {
            if catalog.current_model_id.as_ref() == Some(&model.id) {
                model.effort = Some(super::ModelEffort {
                    current: catalog.current_thought_level.clone(),
                    levels: catalog.thought_levels.clone(),
                });
                model.speed = Some(super::ModelEffort {
                    current: catalog.current_speed.clone(),
                    levels: catalog.speeds.clone(),
                });
                continue;
            }
            if target.map_or(lazy, |id| id != model.id) {
                continue;
            }
            let Some(key) = catalog.model_config_id.as_deref() else {
                continue;
            };
            self.send(
                "session/set_config_option",
                json!({"sessionId":self.session,"configId":key,"value":model.id}),
            )?;
            let reply = match self.response().await {
                Ok(value) => value,
                // Restricted tiers must not prevent discovery of other models.
                Err(_) if target.is_none() => continue,
                Err(error) => return Err(error),
            };
            let selected = parse_session_catalog_for(Some(self.provider), &reply);
            if selected.current_model_id.as_ref() != Some(&model.id) {
                continue;
            }
            if catalog.thought_config_id.is_none() {
                catalog.thought_config_id = selected.thought_config_id;
            }
            if catalog.speed_config_id.is_none() {
                catalog.speed_config_id = selected.speed_config_id;
            }
            model.effort = Some(super::ModelEffort {
                current: selected.current_thought_level,
                levels: selected.thought_levels,
            });
            model.speed = Some(super::ModelEffort {
                current: selected.current_speed,
                levels: selected.speeds,
            });
        }
        Ok(())
    }

    // Both agy and pi-acp may send their commands after session/new.
    async fn advertises_command(&mut self, name: &str, state: Option<&Shared>) -> Result<bool> {
        while self.commands_session.as_deref() != Some(&self.session) {
            let frame = self.io.receive().await?;
            if frame.get("method").is_some() && frame.get("id").is_some() {
                self.reject_request(&frame)?;
            } else if frame["method"] == "session/update" {
                let params = &frame["params"];
                if self.consume_startup_echo(params) {
                    continue;
                }
                self.record_commands(params);
                if let Some(state) = state
                    && params["sessionId"] == self.session
                    && params["update"]["sessionUpdate"] == "usage_update"
                {
                    let mut turn = Turn::new(0);
                    turn.provider = Some(self.provider);
                    turn.apply(state, &params["update"]);
                    if let Some(cost) = state.lock().unwrap().session_cost.take() {
                        self.previous_cost = Some(cost);
                    }
                }
            }
        }
        Ok(self.pending_commands.iter().any(|item| item.name == name))
    }

    fn pi_reports_enabled(&self) -> bool {
        self.pi_session_stats
            && self.commands_session.as_deref() == Some(&self.session)
            && self
                .pending_commands
                .iter()
                .any(|item| item.name == "session")
    }

    async fn pi_before_turn(&mut self, state: &Shared) -> Result<Option<pi::Report>> {
        if !self.pi_session_stats {
            return Ok(None);
        }
        if self.commands_session.as_deref() != Some(&self.session)
            && !state.lock().unwrap().warm_link
        {
            let _ = timeout(
                Duration::from_secs(2),
                self.advertises_command("session", Some(state)),
            )
            .await
            .unwrap_or(Ok(false))?;
        }
        if self.commands_session.as_deref() == Some(&self.session) {
            self.publish_pi_commands(state);
        }
        // Consume the baseline exactly once, including on cancellation or command removal.
        let cached = self.pi_baseline.take();
        if !self.pi_reports_enabled() {
            return Ok(None);
        }
        if cached.is_some() {
            return Ok(cached);
        }
        // Never submit a user prompt while a stats request might still be in flight.
        self.pi_report(state).await
    }

    async fn pi_report(&mut self, state: &Shared) -> Result<Option<pi::Report>> {
        let report = timeout(Duration::from_secs(3), self.command_report("/session")).await;
        // Only the report's text is private to the stats exchange. Command
        // updates on the same session still belong to the visible composer.
        if self.commands_session.as_deref() == Some(&self.session)
            && state.lock().unwrap().view.available_commands != self.pending_commands
        {
            self.publish_pi_commands(state);
        }
        let report = report.map_err(|_| "Pi 会话统计超时，消息尚未发送。")?;
        Ok(report.ok().map(|text| pi::Report::parse(&text)))
    }

    async fn pi_after_turn(
        &mut self,
        state: &Shared,
        before: Option<&pi::Report>,
    ) -> Option<Value> {
        if !self.pi_reports_enabled() {
            return None;
        }
        match self.pi_report(state).await {
            Ok(after) => {
                self.pi_baseline = after;
                self.pi_baseline
                    .as_ref()?
                    .tokens
                    .as_ref()?
                    .since(before?.tokens.as_ref()?)
            }
            Err(_) => {
                // A late report must never be mistaken for the next assistant reply.
                self.discard_after_turn = true;
                None
            }
        }
    }

    async fn command_report(&mut self, command: &str) -> Result<String> {
        let id = self.session.clone();
        let state = Shared::default();
        self.send(
            "session/prompt",
            json!({"sessionId": id,
            "prompt":[{"type":"text","text":command}]}),
        )?;
        let response = self
            .receive_result(Some((&id, &state)))
            .await
            .map_err(|e| e.to_string())?;
        if response["stopReason"] != "end_turn" {
            return Err(format!("ACP 未完成 {command} 查询"));
        }
        let mut report = String::new();
        for block in &state.lock().unwrap().view.blocks {
            if let Output::Text { text } = block {
                report.push_str(text);
            }
        }
        Ok(report)
    }

    async fn codex_auth_status(&mut self) -> Option<Value> {
        self.send("authentication/status", json!({})).ok()?;
        let res = self.response().await.ok()?;
        res.get("type").and_then(Value::as_str)?;
        Some(res)
    }

    async fn handshake(&mut self) -> Result<()> {
        self.handshake_inner(false).await.map(drop)
    }

    async fn handshake_for_archive(&mut self) -> Result<()> {
        self.handshake_inner(self.provider == Provider::Codex)
            .await
            .map(drop)
    }

    async fn handshake_inner(&mut self, enable_session_index: bool) -> Result<Value> {
        let client_capabilities = if enable_session_index {
            json!({
                "plan": {},
                "_meta": {
                    "jetbrains": {
                        "air": {
                            "version": 1,
                            "capabilities": ["sessionIndex"]
                        }
                    }
                }
            })
        } else {
            json!({
                "plan": {},
                "subagents": {},
                "session": {
                    "cursors": {},
                    "rewind": {}
                }
            })
        };
        self.send(
            "initialize",
            json!({"protocolVersion":1,"clientCapabilities":client_capabilities}),
        )?;
        let init = self.response().await?;
        if init["protocolVersion"] != 1 {
            return Err("需要支持 ACP v1 的入口。".into());
        }
        let prompts = &init["agentCapabilities"]["promptCapabilities"];
        self.resources = prompts["embeddedContext"] == true;
        self.images = prompts["image"] == true;
        self.can_load = init["agentCapabilities"]["loadSession"] == true;
        self.browser_supported =
            self.can_load && super::browser::compatible(self.provider, &init["agentInfo"]);
        self.grok_shell = self.provider == Provider::Grok && init["_meta"]["grokShell"] == true;
        self.pi_session_stats = self.provider == Provider::Pi
            && self.can_load
            && init["agentInfo"]["name"] == "pi-acp"
            && init["agentInfo"]["version"] == pi::VERIFIED_VERSION;
        self.can_query_quota = init["agentCapabilities"]["quota"].is_object();
        self.can_query_auth_status = self.provider == Provider::Codex
            && (init["agentInfo"]["name"] == "@agentclientprotocol/codex-acp"
                || init["_meta"]["sessionRead"]["supported"] == true);
        self.can_list = init["agentCapabilities"]["sessionCapabilities"]["list"].is_object();
        self.can_read_session = init["_meta"]["sessionRead"]["supported"] == true;
        self.can_close_session =
            init["agentCapabilities"]["sessionCapabilities"]["close"].is_object();
        self.can_steer = init["_meta"]["steering"]["supported"] == true;
        self.can_fork_session =
            init["agentCapabilities"]["sessionCapabilities"]["fork"].is_object();
        self.archive_protocol = parse_archive_protocol(&init);
        Ok(init)
    }

    async fn rewind_open_session(
        &mut self,
        cursor_id: &str,
    ) -> std::result::Result<(), HistoryError> {
        if self.session.is_empty() {
            return Err("当前会话尚未打开，无法执行原地回退。".into());
        }
        self.send(
            "session/rewind",
            json!({
                "sessionId": self.session,
                "cursorId": cursor_id
            }),
        )?;
        let _ = self.receive_result(None).await?;
        Ok(())
    }

    async fn stop_async_task_now(&mut self, task_id: &str, state: &Shared) -> bool {
        let target_session = {
            let guard = state.lock().unwrap();
            guard
                .view
                .background_tasks
                .iter()
                .find(|t| t.task_id == task_id)
                .map(|t| t.session_id.clone())
                .unwrap_or_else(|| self.session.clone())
        };
        if target_session.is_empty() {
            return false;
        }
        if self
            .send(
                "_session/async_task/stop",
                json!({
                    "sessionId": target_session,
                    "asyncTaskId": task_id
                }),
            )
            .is_err()
        {
            return false;
        }
        let stopped = timeout(Duration::from_secs(4), self.response())
            .await
            .ok()
            .and_then(Result::ok)
            .is_some_and(|res| res["stopped"] == true);
        if stopped {
            update(state, |v| {
                v.background_tasks.retain(|t| t.task_id != task_id);
            });
        }
        stopped
    }

    async fn archived_entries(&mut self) -> std::result::Result<Vec<HistoryEntry>, HistoryError> {
        if !self.can_list || self.archive_protocol == ArchiveProtocol::None {
            return Err("当前 CLI 的 ACP 入口不支持查看原生归档会话。".into());
        }
        let mut seen = HashSet::new();
        let mut cursors = HashSet::new();
        let mut params = match self.archive_protocol {
            ArchiveProtocol::Standard => json!({"archived": "only"}),
            ArchiveProtocol::SessionIndex => json!({
                "_meta": {
                    "jetbrains": {
                        "air": {
                            "list": {
                                "archived": "archived",
                                "limit": 100
                            }
                        }
                    }
                }
            }),
            ArchiveProtocol::None => unreachable!(),
        };
        let mut entries = Vec::new();
        loop {
            self.send("session/list", params.clone())?;
            let page = self.receive_result(None).await?;
            for row in page["sessions"]
                .as_array()
                .ok_or("CLI 已归档历史列表格式异常")?
            {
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
                return Err("CLI 已归档历史分页重复。".into());
            }
            params["cursor"] = cursor.into();
        }
        entries.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        Ok(entries)
    }

    async fn set_archived(
        &mut self,
        session_id: &str,
        archived: bool,
    ) -> std::result::Result<(), HistoryError> {
        let method = match (self.archive_protocol, archived) {
            (ArchiveProtocol::Standard, true) => "session/archive",
            (ArchiveProtocol::Standard, false) => "session/unarchive",
            (ArchiveProtocol::SessionIndex, true) => "_session/archive",
            (ArchiveProtocol::SessionIndex, false) => "_session/unarchive",
            (ArchiveProtocol::None, _) => {
                return Err("当前 CLI 的 ACP 入口不支持原生归档。".into());
            }
        };
        self.send(method, json!({"sessionId": session_id}))?;
        let _ = self.receive_result(None).await?;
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

    fn validate_prompt(&self, blocks: &[Value]) -> Result<()> {
        if self.provider == Provider::Pi {
            pi::validate_files(blocks, self.images)?;
        }
        for block in blocks {
            match block["type"].as_str() {
                Some("image") if !self.images => {
                    return Err("当前 ACP 入口不支持图片，请移除图片后重试。".into());
                }
                Some("resource") if !self.resources => {
                    return Err("当前 ACP 入口不支持内嵌文本附件，请移除文本附件后重试。".into());
                }
                _ => {}
            }
        }
        Ok(())
    }

    async fn verify_listed_cwd(
        &mut self,
        cwd: &Path,
        target: &NativeSession,
    ) -> std::result::Result<PathBuf, HistoryError> {
        let mut load_cwd = cwd.to_path_buf();
        if self.can_list {
            let mut candidates = vec![cwd.to_string_lossy().into_owned()];
            if let Ok(canon) = cwd.canonicalize() {
                let canon_str = canon.to_string_lossy().into_owned();
                if !candidates.contains(&canon_str) {
                    candidates.push(canon_str);
                }
            }
            if !candidates.contains(&target.cwd) {
                candidates.push(target.cwd.clone());
            }
            if let Ok(target_canon) = Path::new(&target.cwd).canonicalize() {
                let target_canon_str = target_canon.to_string_lossy().into_owned();
                if !candidates.contains(&target_canon_str) {
                    candidates.push(target_canon_str);
                }
            }
            let mut matched_cwd: Option<String> = None;
            for query_dir in &candidates {
                if let Some(entry) = self.entries(Some(query_dir)).await?.into_iter().find(|e| {
                    e.native.session_id == target.session_id
                        && history::same_dir(&e.native.cwd, &target.cwd)
                }) {
                    matched_cwd = Some(entry.native.cwd);
                    break;
                }
            }
            let Some(found_cwd) = matched_cwd else {
                return Err("在原目录未找到该 CLI 会话，已保留本地记录。".into());
            };
            if self.provider == Provider::Antigravity {
                load_cwd = PathBuf::from(found_cwd);
            }
        }
        Ok(load_cwd)
    }

    async fn initialize(
        &mut self,
        cwd: &Path,
        state: &Shared,
        native: Option<&NativeSession>,
        config: Option<&TurnConfig>,
        blocks: &[Value],
    ) -> std::result::Result<Vec<Output>, HistoryError> {
        self.handshake().await?;
        self.initialize_after_handshake(cwd, state, native, config, blocks)
            .await
    }

    async fn initialize_after_handshake(
        &mut self,
        cwd: &Path,
        state: &Shared,
        native: Option<&NativeSession>,
        config: Option<&TurnConfig>,
        blocks: &[Value],
    ) -> std::result::Result<Vec<Output>, HistoryError> {
        let servers = match &self.browser {
            None => json!([]),
            Some(_) if !self.browser_supported => {
                return Err("该 ACP 版本未通过浏览器验证或不支持续接，未发送消息。".into());
            }
            Some(grant) => grant.servers(self.io.process_group())?,
        };
        let mcp_meta = (self.provider == Provider::Codex && self.browser.is_some())
            .then(|| json!({"mcpStartupAwaitTimeoutMs": 5000}));
        let replay = Shared::default();
        let session = if let Some(target) = native {
            if !self.can_load {
                return Err("当前 ACP 入口 不支持续接，历史仍可查看。".into());
            }
            let load_cwd = self.verify_listed_cwd(cwd, target).await?;
            let mut load_params =
                json!({"sessionId":target.session_id,"cwd":load_cwd,"mcpServers":servers});
            if let Some(meta) = &mcp_meta {
                load_params["_meta"] = meta.clone();
            }
            self.send("session/load", load_params)?;
            let session = self
                .receive_result(Some((&target.session_id, &replay)))
                .await?;
            if session
                .get("sessionId")
                .is_some_and(|id| id != &target.session_id)
            {
                return Err("CLI 会话 ID 不一致，已中止续接。".into());
            }
            // Surface active-writer locks before attachment errors on an existing session.
            self.validate_prompt(blocks)?;
            session
        } else {
            self.validate_prompt(blocks)?;
            let mut new_params = json!({"cwd":cwd,"mcpServers":servers});
            if let Some(meta) = &mcp_meta {
                new_params["_meta"] = meta.clone();
            }
            self.send("session/new", new_params)?;
            self.response().await?
        };
        self.session = session["sessionId"]
            .as_str()
            .or_else(|| native.map(|t| t.session_id.as_str()))
            .filter(|s| !s.is_empty())
            .ok_or("缺少 ACP 会话 ID")?
            .to_owned();
        // pi-acp 0.0.36 mirrors this prelude as an update before the command list.
        // Keep the structured original out of replay, reply previews and chat storage.
        if self.provider == Provider::Pi
            && native.is_none()
            && let Some(info) = session["_meta"]["piAcp"]["startupInfo"]
                .as_str()
                .filter(|info| !info.trim().is_empty())
        {
            self.pi_startup_info(&session);
            update(state, |v| v.pi_environment = Some(info.to_owned()));
        }
        let has_explicit_commands =
            session.get("availableCommands").is_some() || self.has_pending_commands;
        let mut catalog = parse_session_catalog_for(Some(self.provider), &session);
        if session.get("availableCommands").is_none() && self.has_pending_commands {
            catalog.available_commands = self.pending_commands.clone();
        }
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
        if let Some(cfg) = config
            && let Some(mut updated) = self.configure_or_restore(cfg, &catalog, state).await?
        {
            if self.skip_permissions {
                updated.current_mode_id = Some(AGY_FULL_ACCESS_MODE_ID.to_owned());
            }
            catalog = updated;
        }
        // Publish only the configured session, never the process default during setup.
        apply_catalog_to_state(state, &catalog);
        if has_explicit_commands {
            update(state, |v| {
                v.available_commands.clone_from(&catalog.available_commands);
                v.has_available_commands = true;
            });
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
        if let Some(mut updated) = self.configure_or_restore(cfg, &current, state).await? {
            if self.skip_permissions {
                updated.current_mode_id = Some(AGY_FULL_ACCESS_MODE_ID.to_owned());
            }
            apply_catalog_to_state(state, &updated);
        }
        Ok(())
    }

    async fn configure_or_restore(
        &mut self,
        cfg: &TurnConfig,
        current: &SessionCatalog,
        state: &Shared,
    ) -> Result<Option<SessionCatalog>> {
        let result = self.apply_config_against(cfg, current).await;
        if result.is_err() && (self.provider == Provider::Pi || current.models.len() > 8) {
            // The failed connection will be dropped. Restore the last confirmed
            // model and levels together; no user prompt has been submitted yet.
            apply_catalog_to_state(state, current);
        }
        result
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
                let full_options = res.get("configOptions").and_then(Value::as_array).is_some();
                let parsed = merge_catalog(
                    latest.as_ref().unwrap_or(current),
                    parse_session_catalog_for(Some(self.provider), &res),
                    full_options,
                );
                if !parsed.models.is_empty() || parsed.current_model_id.is_some() {
                    latest = Some(parsed);
                }
            }
        }
        let active_for_thought = latest.as_ref().unwrap_or(current);
        let thought_available = !active_for_thought.thought_levels.is_empty()
            || active_for_thought.thought_config_id.is_some();
        if thought_available
            && let (Some(config_id), Some(level)) = (
                active_for_thought
                    .thought_config_id
                    .as_deref()
                    .or(cfg.thought_config_id.as_deref()),
                cfg.thought_level.as_deref().filter(|s| !s.is_empty()),
            )
        {
            let level_supported = active_for_thought.thought_levels.is_empty()
                || active_for_thought
                    .thought_levels
                    .iter()
                    .any(|item| item.value == level);
            let active_level = active_for_thought.current_thought_level.as_deref();
            if level_supported && active_level != Some(level) {
                self.send(
                    "session/set_config_option",
                    json!({"sessionId": self.session, "configId": config_id, "value": level}),
                )?;
                let res = self.response().await?;
                let full_options = res.get("configOptions").and_then(Value::as_array).is_some();
                let parsed = merge_catalog(
                    latest.as_ref().unwrap_or(current),
                    parse_session_catalog_for(Some(self.provider), &res),
                    full_options,
                );
                if self.provider == Provider::Pi
                    && parsed.current_thought_level.as_deref() != Some(level)
                {
                    return Err(format!("Pi 未确认思考强度 {level}，消息尚未发送。"));
                }
                if !parsed.models.is_empty() || parsed.current_thought_level.is_some() {
                    latest = Some(parsed);
                }
            }
        }
        let active_for_speed = latest.as_ref().unwrap_or(current);
        let speed_available =
            !active_for_speed.speeds.is_empty() || active_for_speed.speed_config_id.is_some();
        if speed_available
            && let (Some(config_id), Some(speed_val)) = (
                active_for_speed
                    .speed_config_id
                    .as_deref()
                    .or(cfg.speed_config_id.as_deref()),
                cfg.speed.as_deref().filter(|s| !s.is_empty()),
            )
        {
            let speed_supported = active_for_speed.speeds.is_empty()
                || active_for_speed
                    .speeds
                    .iter()
                    .any(|item| item.value == speed_val);
            let active_speed = active_for_speed.current_speed.as_deref();
            if speed_supported && active_speed != Some(speed_val) {
                self.send(
                    "session/set_config_option",
                    json!({"sessionId": self.session, "configId": config_id, "value": speed_val}),
                )?;
                let res = self.response().await?;
                let full_options = res.get("configOptions").and_then(Value::as_array).is_some();
                let parsed = merge_catalog(
                    latest.as_ref().unwrap_or(current),
                    parse_session_catalog_for(Some(self.provider), &res),
                    full_options,
                );
                if !parsed.models.is_empty() || parsed.current_speed.is_some() {
                    latest = Some(parsed);
                }
            }
        }
        if let Some(mode_id) = cfg.mode_id.as_deref().filter(|s| !s.is_empty())
            && !(self.skip_permissions && mode_id == AGY_FULL_ACCESS_MODE_ID)
        {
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
                    let full_options = res.get("configOptions").and_then(Value::as_array).is_some();
                    let mut parsed = merge_catalog(
                        latest.as_ref().unwrap_or(current),
                        parse_session_catalog_for(Some(self.provider), &res),
                        full_options,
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
        if (matches!(self.provider, Provider::Antigravity | Provider::Pi)
            || current.models.len() > 8)
            && let Some(requested) = cfg.model_id.as_deref().filter(|id| !id.is_empty())
            && latest
                .as_ref()
                .unwrap_or(current)
                .current_model_id
                .as_deref()
                != Some(requested)
        {
            return Err(format!(
                "ACP 未确认所选模型 {requested}，消息尚未发送。请重新选择模型。"
            ));
        }
        Ok(latest)
    }

    async fn prompt(
        &mut self,
        mut blocks: Vec<Value>,
        before: Option<&pi::Report>,
        rx: &mut Receiver<Command>,
        state: &Shared,
    ) -> Result<Option<String>> {
        let command = (self.provider == Provider::Pi && blocks.len() == 1)
            .then(|| {
                blocks[0]["text"]
                    .as_str()?
                    .split_whitespace()
                    .next()?
                    .strip_prefix('/')
            })
            .flatten();
        let manual_compaction = command == Some("compact");
        let advertised_command =
            command.is_some_and(|name| self.pending_commands.iter().any(|cmd| cmd.name == name));
        let cursor = pi::prepare_cursor(self.provider, &mut blocks);
        self.send(
            "session/prompt",
            json!({"sessionId":self.session,"prompt":blocks}),
        )?;
        let prompt_req_id = self.request;
        let mut steering = steering::Steering::new(state, self.can_steer);
        let mut pending_task_stops: HashMap<u64, (String, tokio::sync::oneshot::Sender<bool>)> =
            HashMap::new();
        state.lock().unwrap().session_cost = None;
        update(state, |v| {
            v.submitted = true;
            v.turn_cursor = cursor;
        });
        let start_idx = state.lock().unwrap().view.blocks.len();
        let mut turn = Turn::new(start_idx);
        turn.provider = Some(self.provider);
        turn.skip_permissions = self.skip_permissions;
        let mut closing = false;
        loop {
            let frame = tokio::select! {
                cmd = rx.recv(), if !closing => {
                    closing = cmd.is_none();
                    match cmd {
                        Some(Command::Answer(key, choice)) => turn.answer(self, state, key, &choice)?,
                        Some(Command::Steer(text, files)) => {
                            if self.can_steer && turn.cancel_deadline.is_none() {
                                steering.send(self, text, files).await?;
                            } else {
                                update(state, |v| v.uninjected_steers.push(super::UninjectedSteer {
                                    text, files, retry_when_idle: false,
                                }));
                            }
                        }
                        Some(Command::CancelSubagent(child_id)) => {
                            if turn.cancel_deadline.is_none() {
                                turn.mark_subagent_cancelling(state, &child_id);
                                self.io.send(json!({
                                    "method": "session/cancel",
                                    "params": {"sessionId": child_id}
                                }))?;
                            }
                        }
                        Some(Command::StopBackgroundTask(task_id, reply_tx)) => {
                            let target_sid = {
                                let guard = state.lock().unwrap();
                                guard
                                    .view
                                    .background_tasks
                                    .iter()
                                    .find(|t| t.task_id == task_id)
                                    .map(|t| t.session_id.clone())
                                    .unwrap_or_else(|| self.session.clone())
                            };
                            if target_sid.is_empty()
                                || self
                                    .send(
                                        "_session/async_task/stop",
                                        json!({
                                            "sessionId": target_sid,
                                            "asyncTaskId": task_id
                                        }),
                                    )
                                    .is_err()
                            {
                                let _ = reply_tx.send(false);
                            } else {
                                pending_task_stops.insert(self.request, (task_id, reply_tx));
                            }
                        }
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
                frame = self.io.receive() => match frame {
                    Ok(f) => f,
                    Err(err) => {
                        turn.expire_pending_permissions(state);
                        return Err(err);
                    }
                },
                _ = async {
                    if let Some(end) = turn.cancel_deadline {
                        sleep_until(end).await
                    } else {
                        std::future::pending().await
                    }
                } => {
                    turn.expire_pending_permissions(state);
                    return Err("停止超时，已断开会话。".into());
                },
            };
            if let Some(method) = frame["method"].as_str() {
                let params = &frame["params"];
                let incoming_sid = params["sessionId"].as_str().unwrap_or("");
                let is_root = incoming_sid == self.session;
                let is_child =
                    !is_root && !incoming_sid.is_empty() && turn.owns_subagent(incoming_sid);
                let active = (is_root || is_child) && turn.cancel_deadline.is_none();
                if let Some(id) = frame.get("id") {
                    if active && method == "session/request_permission" {
                        if turn.permissions.iter().any(|pending| pending.id == *id) {
                            return Err("重复的 ACP 审批请求 ID。".into());
                        }
                        // Tokens must not repeat after a connection or worker is replaced.
                        use std::sync::atomic::{AtomicU64, Ordering};
                        static NEXT_REQUEST: AtomicU64 = AtomicU64::new(1);
                        let token = NEXT_REQUEST.fetch_add(1, Ordering::Relaxed);
                        if let Some(mut p) = Permission::parse(id, params, token) {
                            if is_child && let Some(sub_label) = turn.subagent_label(incoming_sid) {
                                p.decision.title = format!("{sub_label} · {}", p.decision.title);
                            }
                            turn.enqueue_permission(state, p);
                        } else {
                            self.cancel_permission(id)?
                        }
                    } else {
                        self.reject_request(&frame)?
                    }
                } else if active && method == "session/update" {
                    if is_root {
                        self.apply_root_update(state, &mut turn, params);
                    } else {
                        turn.apply_child_update(state, incoming_sid, &params["update"]);
                    }
                }
            } else if let Some(req_id) = frame["id"].as_u64()
                && let Some((task_id, reply_tx)) = pending_task_stops.remove(&req_id)
            {
                let stopped = frame["error"].is_null() && frame["result"]["stopped"] == true;
                if stopped {
                    update(state, |v| {
                        v.background_tasks.retain(|t| t.task_id != task_id);
                    });
                }
                let _ = reply_tx.send(stopped);
            } else if steering.handle(&frame, &mut turn) {
                continue;
            } else if frame["id"] == prompt_req_id {
                self.pi_startup_echo = None;
                for (_, (_, reply_tx)) in pending_task_stops.drain() {
                    let _ = reply_tx.send(false);
                }
                steering.settle(self, &mut turn).await;
                let current = state.lock().unwrap().session_cost.take();
                let cost = current
                    .as_ref()
                    .and_then(|c| c.since(self.previous_cost.as_ref(), self.new_session));
                if current.is_some() || self.provider == Provider::Pi {
                    self.previous_cost = current;
                }
                self.new_session = false;
                if frame["result"]["stopReason"].is_string() && frame["error"].is_null() {
                    let result = &frame["result"];
                    let usage = super::usage::response_usage(self.provider, result);
                    // The stats exchange is isolated from visible blocks and persisted history.
                    let delta = if !self.discard_after_turn
                        && !usage.is_object()
                        && result["stopReason"] == "end_turn"
                        && turn.cancel_deadline.is_none()
                    {
                        self.pi_after_turn(state, before).await
                    } else {
                        None
                    };
                    update(state, |v| {
                        if advertised_command
                            && result["stopReason"] == "end_turn"
                            && self
                                .pi_baseline
                                .as_ref()
                                .zip(before)
                                .is_some_and(|(after, before)| after.same_history(before))
                            && v.blocks
                                .iter()
                                .all(|block| matches!(block, Output::DecisionRecord { .. }))
                        {
                            v.turn_cursor.get_or_insert_default().pi_local_command = true;
                            if v.blocks.is_empty() && v.pi_notices.is_empty() {
                                v.pi_notices.push("扩展未返回可显示的内容。Pi ACP 无法显示终端专用界面，可尝试带参数的命令，例如 /review uncommitted。".into());
                            }
                        }
                        if manual_compaction
                            && result["stopReason"] == "end_turn"
                            && matches!(v.blocks.first(), Some(Output::Text { text }) if text.starts_with("Compaction completed."))
                        {
                            v.pi_compacted = true;
                        }
                        let unknown = Value::Null;
                        v.turn_usage = Some(super::TurnUsage::from_response(
                            if v.pi_compacted {
                                &unknown
                            } else {
                                delta.as_ref().unwrap_or(usage)
                            },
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
    let reason = error["data"]["reason"].as_str().unwrap_or("");
    match reason {
        "model_provider_mismatch" => {
            let origin = error["data"]["modelProvider"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or("另一模型服务商");
            if let Some(current) = error["data"]["currentModelProvider"]
                .as_str()
                .filter(|s| !s.is_empty())
            {
                return format!(
                    "该会话由另一模型服务商（{origin}）创建，无法在当前认证配置（{current}）下续接；历史记录仍可只读查看。"
                );
            }
            return format!(
                "该会话由另一模型服务商（{origin}）创建，无法在当前认证配置下续接；历史记录仍可只读查看。"
            );
        }
        "model_provider_not_configured" => {
            let origin = error["data"]["modelProvider"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or("另一模型服务商");
            return format!(
                "该会话由未配置的模型服务商（{origin}）创建，无法在当前认证配置下续接；历史记录仍可只读查看。"
            );
        }
        "model_provider_policy_conflict" => {
            let origin = error["data"]["modelProvider"]
                .as_str()
                .filter(|s| !s.is_empty())
                .unwrap_or("另一模型服务商");
            return format!(
                "该会话所属模型服务商（{origin}）与当前认证策略冲突，无法续接；历史记录仍可只读查看。"
            );
        }
        _ => {}
    }
    let message = error["message"].as_str().unwrap_or("ACP 请求失败");
    if message.contains("Cannot change this thread's model provider")
        || message.contains("This chat uses model provider")
    {
        return "该会话由另一模型服务商创建，无法在当前认证配置下续接；历史记录仍可只读查看。"
            .into();
    }
    if error["code"] == -32000 || reason == "auth_required" {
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
            let formatted = if let Some(line) = item.get("line").and_then(Value::as_u64)
                && (1..=i32::MAX as u64).contains(&line)
            {
                if let Some(end_line) = item.get("endLine").and_then(Value::as_u64)
                    && end_line > line
                    && end_line <= i32::MAX as u64
                {
                    format!("{path}:{line}-{end_line}")
                } else {
                    format!("{path}:{line}")
                }
            } else {
                path.to_owned()
            };
            if !out.contains(&formatted) {
                out.push(formatted);
            }
        }
    }
    out
}

const MAX_INLINE_MEDIA_BASE64_LEN: usize = 4 * 1024 * 1024;
const MAX_RESOURCE_TEXT_PREVIEW_LEN: usize = 64 * 1024;

fn redact_diagnostic(raw: &str) -> Option<String> {
    let cleaned = strip_ansi(raw);
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        return None;
    }
    let home = std::env::var("HOME").ok().filter(|h| !h.is_empty());
    let mut lines_out = Vec::new();
    for line in trimmed.lines() {
        let mut s = line.to_owned();
        if let Some(h) = &home {
            s = s.replace(h, "~");
        }
        // Mask common bearer/API tokens and key=value secrets in diagnostic lines.
        let tokens: Vec<String> = s
            .split_whitespace()
            .map(|word| {
                let lower = word.to_ascii_lowercase();
                if lower.starts_with("sk-")
                    || lower.starts_with("aiza")
                    || lower.starts_with("ghp_")
                    || lower.starts_with("xai-")
                {
                    "[已脱敏凭据]".into()
                } else if let Some((k, _)) = word.split_once('=')
                    && is_sensitive_key(k.trim_matches(|c: char| !c.is_alphanumeric() && c != '_'))
                {
                    format!("{k}=[已脱敏]")
                } else {
                    word.to_owned()
                }
            })
            .collect();
        if !tokens.is_empty() {
            lines_out.push(tokens.join(" "));
        }
    }
    let joined = lines_out.join("\n");
    (!joined.is_empty()).then_some(joined)
}

fn approx_base64_bytes(b64: &str) -> u64 {
    let clean_len = b64.trim().len() as u64;
    (clean_len * 3) / 4
}

fn is_safe_image_mime(mime: &str) -> bool {
    matches!(
        mime.to_ascii_lowercase().as_str(),
        "image/png"
            | "image/jpeg"
            | "image/jpg"
            | "image/webp"
            | "image/gif"
            | "image/heic"
            | "image/bmp"
    )
}

fn is_safe_audio_mime(mime: &str) -> bool {
    matches!(
        mime.to_ascii_lowercase().as_str(),
        "audio/wav"
            | "audio/x-wav"
            | "audio/wave"
            | "audio/mpeg"
            | "audio/mp3"
            | "audio/mp4"
            | "audio/m4a"
            | "audio/x-m4a"
            | "audio/aac"
            | "audio/ogg"
    )
}

enum ParsedMessageContent {
    Text(String),
    Media(MediaPayload),
    Unsupported(String),
    Empty,
}

fn parse_message_content(content: &Value) -> ParsedMessageContent {
    let kind = content.get("type").and_then(Value::as_str);
    match kind {
        Some("text") | None => {
            if let Some(text) = content.get("text").and_then(Value::as_str) {
                if text.is_empty() {
                    ParsedMessageContent::Empty
                } else {
                    ParsedMessageContent::Text(text.to_owned())
                }
            } else {
                ParsedMessageContent::Empty
            }
        }
        Some("image") => {
            let mime = content
                .get("mimeType")
                .and_then(Value::as_str)
                .unwrap_or("image/unknown")
                .to_owned();
            let name = content
                .get("name")
                .or_else(|| content.get("uri"))
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let uri = content
                .get("uri")
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let raw_b64 = content.get("data").and_then(Value::as_str).map(str::trim);
            let byte_size = raw_b64.map(approx_base64_bytes);
            let data_base64 = match raw_b64 {
                Some(data)
                    if !data.is_empty()
                        && data.len() <= MAX_INLINE_MEDIA_BASE64_LEN
                        && is_safe_image_mime(&mime) =>
                {
                    Some(data.to_owned())
                }
                _ => None,
            };
            ParsedMessageContent::Media(MediaPayload {
                kind: MediaKind::Image,
                mime_type: mime,
                name,
                uri,
                data_base64,
                text_preview: None,
                byte_size,
            })
        }
        Some("audio") => {
            let mime = content
                .get("mimeType")
                .and_then(Value::as_str)
                .unwrap_or("audio/unknown")
                .to_owned();
            let name = content
                .get("name")
                .or_else(|| content.get("uri"))
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let uri = content
                .get("uri")
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let raw_b64 = content.get("data").and_then(Value::as_str).map(str::trim);
            let byte_size = raw_b64.map(approx_base64_bytes);
            let data_base64 = match raw_b64 {
                Some(data)
                    if !data.is_empty()
                        && data.len() <= MAX_INLINE_MEDIA_BASE64_LEN
                        && is_safe_audio_mime(&mime) =>
                {
                    Some(data.to_owned())
                }
                _ => None,
            };
            ParsedMessageContent::Media(MediaPayload {
                kind: MediaKind::Audio,
                mime_type: mime,
                name,
                uri,
                data_base64,
                text_preview: None,
                byte_size,
            })
        }
        Some("resource") => {
            let Some(res) = content.get("resource") else {
                return ParsedMessageContent::Unsupported("resource".into());
            };
            let uri = res
                .get("uri")
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let name = res
                .get("name")
                .or_else(|| res.get("title"))
                .and_then(Value::as_str)
                .map(ToOwned::to_owned)
                .or_else(|| {
                    uri.as_deref()
                        .and_then(|u| u.rsplit('/').next())
                        .filter(|s| !s.is_empty())
                        .map(ToOwned::to_owned)
                });
            let mime = res
                .get("mimeType")
                .and_then(Value::as_str)
                .unwrap_or("application/octet-stream")
                .to_owned();
            let text_preview = res.get("text").and_then(Value::as_str).map(|t| {
                let clean = strip_ansi(t);
                if clean.len() > MAX_RESOURCE_TEXT_PREVIEW_LEN {
                    let mut end = MAX_RESOURCE_TEXT_PREVIEW_LEN;
                    while !clean.is_char_boundary(end) {
                        end -= 1;
                    }
                    format!("{}\n…（已截断）", &clean[..end])
                } else {
                    clean
                }
            });
            let byte_size = res
                .get("text")
                .and_then(Value::as_str)
                .map(|t| t.len() as u64)
                .or_else(|| {
                    res.get("blob")
                        .and_then(Value::as_str)
                        .map(approx_base64_bytes)
                });
            ParsedMessageContent::Media(MediaPayload {
                kind: MediaKind::Resource,
                mime_type: mime,
                name,
                uri,
                data_base64: None,
                text_preview,
                byte_size,
            })
        }
        Some("resource_link") => {
            let uri = content
                .get("uri")
                .and_then(Value::as_str)
                .map(ToOwned::to_owned);
            let name = content
                .get("name")
                .or_else(|| content.get("title"))
                .and_then(Value::as_str)
                .map(ToOwned::to_owned)
                .or_else(|| uri.clone());
            let mime = content
                .get("mimeType")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_owned();
            let byte_size = content.get("size").and_then(Value::as_u64);
            ParsedMessageContent::Media(MediaPayload {
                kind: MediaKind::ResourceLink,
                mime_type: mime,
                name,
                uri,
                data_base64: None,
                text_preview: content
                    .get("description")
                    .and_then(Value::as_str)
                    .map(ToOwned::to_owned),
                byte_size,
            })
        }
        Some(other) => ParsedMessageContent::Unsupported(other.to_owned()),
    }
}

struct ParsedToolContent {
    diffs: Vec<FileDiff>,
    terminal_output: Option<String>,
    media: Vec<MediaPayload>,
    text_detail: String,
}

// Browser tool results can contain entire pages. Only inline screenshots
// belong in a live tool card. Avoid formatting text, URLs and other resources.
fn browser_images(parts: &[Value]) -> Vec<MediaPayload> {
    parts
        .iter()
        .filter_map(|part| {
            let image = if part["type"] == "content" {
                &part["content"]
            } else {
                part
            };
            if image["type"] == "image"
                && let ParsedMessageContent::Media(mut media) = parse_message_content(image)
                && media.data_base64.is_some()
            {
                media.name = None;
                media.uri = None;
                Some(media)
            } else {
                None
            }
        })
        .collect()
}

fn parse_tool_content_array(parts: &[Value]) -> ParsedToolContent {
    let mut diffs = Vec::new();
    let mut terminals: Vec<String> = Vec::new();
    let mut terminal_unavailable = false;
    let mut media = Vec::new();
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
                    .map(ToOwned::to_owned)
                    .or_else(|| (part["_meta"]["kind"] == "add").then(String::new));
                let Some(new_text) = part
                    .get("newText")
                    .and_then(Value::as_str)
                    .map(str::to_owned)
                else {
                    // Missing content is not a deletion. An explicit empty string is.
                    continue;
                };
                diffs.push(FileDiff {
                    path,
                    old_text,
                    new_text,
                });
            }
            Some("session") => {
                // Standard ACP subagent session references (`{ type: "session", sessionId }`)
                // are surfaced via structured `subagent_update` rows; skip unsupported-type noise.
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
                    match parse_message_content(inner) {
                        ParsedMessageContent::Text(t) => texts.push(strip_ansi(&t)),
                        ParsedMessageContent::Media(m) => media.push(m),
                        ParsedMessageContent::Unsupported(kind) => {
                            texts.push(format!("暂不支持的内容（{kind}）"))
                        }
                        ParsedMessageContent::Empty => {}
                    }
                }
            }
            Some("image" | "audio" | "resource" | "resource_link") => {
                if let ParsedMessageContent::Media(m) = parse_message_content(part) {
                    media.push(m);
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
        media,
        text_detail: texts.join("\n"),
    }
}

fn extract_plain_text(content: &Value) -> Option<String> {
    match parse_message_content(content) {
        ParsedMessageContent::Text(t) => Some(t),
        ParsedMessageContent::Media(m) => m.text_preview.or(m.name).or(m.uri),
        ParsedMessageContent::Unsupported(_) | ParsedMessageContent::Empty => None,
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

fn extract_question_items(raw_input: &Value) -> Option<Vec<QuestionPromptItem>> {
    if let Some(questions) = raw_input.get("questions").and_then(Value::as_array) {
        let items: Vec<QuestionPromptItem> = questions
            .iter()
            .filter_map(|q| {
                let prompt = q
                    .get("question")
                    .or_else(|| q.get("header"))
                    .or_else(|| q.get("title"))
                    .and_then(Value::as_str)?
                    .trim();
                if prompt.is_empty() {
                    return None;
                }
                let options = q
                    .get("options")
                    .and_then(Value::as_array)
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|opt| {
                                opt.as_str()
                                    .or_else(|| opt.get("label").and_then(Value::as_str))
                                    .or_else(|| opt.get("name").and_then(Value::as_str))
                                    .map(|s| s.trim().to_owned())
                                    .filter(|s| !s.is_empty())
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let multi_select = q
                    .get("is_multi_select")
                    .or_else(|| q.get("multiSelect"))
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
                Some(QuestionPromptItem {
                    question: prompt.to_owned(),
                    options,
                    answer: None,
                    multi_select,
                })
            })
            .collect();
        if !items.is_empty() {
            return Some(items);
        }
    }
    None
}

fn apply_answers_to_questions(items: &mut [QuestionPromptItem], event: &Value, text_detail: &str) {
    // 1. Structured answers map or array in rawOutput
    if let Some(raw_out) = event.get("rawOutput")
        && let Some(ans_obj) = raw_out
            .get("answers")
            .and_then(Value::as_object)
            .or_else(|| raw_out.as_object())
    {
        for (idx, item) in items.iter_mut().enumerate() {
            let key_a = format!("A{}", idx + 1);
            let key_num = idx.to_string();
            if let Some(val) = ans_obj
                .get(&item.question)
                .or_else(|| ans_obj.get(&key_a))
                .or_else(|| ans_obj.get(&key_num))
            {
                let rendered = match val {
                    Value::String(s) => Some(s.trim().to_owned()),
                    Value::Array(arr) => {
                        let joined: Vec<_> = arr.iter().filter_map(Value::as_str).collect();
                        (!joined.is_empty()).then(|| joined.join(", "))
                    }
                    _ => val.get("answers").and_then(Value::as_array).map(|arr| {
                        arr.iter()
                            .filter_map(Value::as_str)
                            .collect::<Vec<_>>()
                            .join(", ")
                    }),
                };
                if let Some(ans) = rendered.filter(|s| !s.is_empty()) {
                    item.answer = Some(ans);
                }
            }
        }
    }

    // 2. Plain text answers (e.g. Antigravity "A1: ...\nA2: ..." or single answer string)
    let candidate = if !text_detail.trim().is_empty() {
        Some(text_detail.trim().to_owned())
    } else {
        event
            .get("rawOutput")
            .and_then(Value::as_str)
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty())
    };
    let Some(raw_text) = candidate else {
        return;
    };

    let mut matched_numbered = false;
    for line in raw_text.lines() {
        let trimmed = line.trim();
        for (idx, item) in items.iter_mut().enumerate() {
            let prefix = format!("A{}:", idx + 1);
            if let Some(rest) = trimmed.strip_prefix(&prefix) {
                let clean = rest.trim();
                if !clean.is_empty() {
                    item.answer = Some(clean.to_owned());
                    matched_numbered = true;
                }
            }
        }
    }
    if !matched_numbered && items.len() == 1 && items[0].answer.is_none() {
        let non_duration: Vec<&str> = raw_text
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with("Duration:"))
            .collect();
        if !non_duration.is_empty() {
            items[0].answer = Some(non_duration.join(" "));
        }
    }
}

fn detect_decision_category(call: &Value) -> DecisionCategory {
    let raw_in = call.get("rawInput");
    let method = raw_in.and_then(|r| r.get("method")).and_then(Value::as_str);
    let has_questions = raw_in
        .and_then(|r| r.get("questions"))
        .is_some_and(Value::is_array);
    if matches!(method, Some("select" | "confirm" | "input" | "editor"))
        || has_questions
        || call.get("kind").and_then(Value::as_str) == Some("question")
    {
        DecisionCategory::ExtensionQuestion
    } else {
        DecisionCategory::Permission
    }
}

fn can_merge_chunk(prev_id: Option<&str>, next_id: Option<&str>) -> bool {
    match (prev_id, next_id) {
        (Some(a), Some(b)) => a == b,
        (None, None) => true,
        _ => false,
    }
}

fn extract_backticked_segment(text: &str) -> Option<String> {
    let start = text.find('`')?;
    let rest = &text[start + 1..];
    let end = rest.find('`')?;
    let inner = rest[..end].trim();
    (!inner.is_empty()).then(|| inner.to_owned())
}

fn extract_network_host_target(option: &Value, label: &str, call: &Value) -> Option<String> {
    option["_meta"]["host"]
        .as_str()
        .or_else(|| call["rawInput"]["host"].as_str())
        .or_else(|| call["rawInput"]["networkApprovalContext"]["host"].as_str())
        .or_else(|| call["rawInput"]["hostname"].as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned)
        .or_else(|| extract_backticked_segment(label))
        .or_else(|| call["title"].as_str().and_then(extract_backticked_segment))
}

fn classify_permission_scope(
    option: &Value,
    option_id: &str,
    label: &str,
    kind: &str,
    category: DecisionCategory,
    call: &Value,
) -> (Option<String>, Option<String>, bool) {
    if category == DecisionCategory::ExtensionQuestion {
        return (None, None, false);
    }
    let lower_id = option_id.to_ascii_lowercase();
    let lower_label = label.to_ascii_lowercase();

    // 1. Persistent command-prefix rule (Codex execpolicy amendment)
    if lower_id.contains("execpolicy")
        || lower_label.contains("commands that start with")
        || label.contains("命令前缀")
    {
        let prefix = option["_meta"]["commandPrefix"]
            .as_str()
            .or_else(|| option["_meta"]["prefix"].as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
            .or_else(|| extract_backticked_segment(label));
        return (Some("写入持久命令前缀规则".into()), prefix, true);
    }

    // 2. Persistent network domain / host policy rule
    if lower_id.contains("network_policy")
        || lower_label.contains("this host in the future")
        || lower_label.contains("allow host")
        || lower_label.contains("block host")
        || label.contains("网络域名")
        || label.contains("网络主机")
    {
        let host = extract_network_host_target(option, label, call);
        let rule_label = if kind.starts_with("reject") || lower_label.contains("block") {
            "写入持久网络拦截规则"
        } else {
            "写入持久网络域名规则"
        };
        return (Some(rule_label.into()), host, true);
    }

    // 3. Session-only allow (`acceptForSession`, `allow_for_session`, `allow_permissions_session`)
    if matches!(
        option_id,
        "allow_for_session" | "allow_session" | "allow_permissions_session" | "acceptForSession"
    ) || (kind == "allow_always"
        && (lower_label.contains("for this session")
            || lower_label.contains("for these files")
            || label.contains("本会话")))
    {
        return (Some("仅本会话有效".into()), None, false);
    }

    // 4. Other persistent `allow_always` / `reject_always` rules (e.g. MCP tool or external path)
    if kind == "allow_always" || kind == "reject_always" {
        let target = extract_backticked_segment(label);
        return (Some("修改本地持久规则".into()), target, true);
    }

    // 5. Single-use / single-turn allow
    if kind == "allow_once" {
        return (Some("仅本次有效".into()), None, false);
    }

    (None, None, false)
}

impl Permission {
    fn parse(id: &Value, params: &Value, token: u64) -> Option<Self> {
        if !(id.is_string() || id.is_i64() || id.is_u64()) {
            return None;
        }
        let call_val = params.get("toolCall")?;
        let call = call_val.as_object()?;
        let category = detect_decision_category(call_val);
        let default_title = match category {
            DecisionCategory::ExtensionQuestion => "扩展询问",
            DecisionCategory::Permission => "请求权限",
        };
        let tool_call_id = call
            .get("toolCallId")
            .or_else(|| call.get("id"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned);
        let is_browser = super::browser::is_browser_call(call_val);
        let raw_call_title = call
            .get("title")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let title = if is_browser {
            super::browser::TOOL_TITLE.to_owned()
        } else {
            raw_call_title.unwrap_or(default_title).to_string()
        };

        let parsed_content = call_val
            .get("content")
            .and_then(Value::as_array)
            .map(|parts| parse_tool_content_array(parts));
        let diffs = parsed_content
            .as_ref()
            .map(|p| p.diffs.clone())
            .unwrap_or_default();
        let method = call_val
            .get("rawInput")
            .and_then(|r| r.get("method"))
            .and_then(Value::as_str);
        let unsupported_free_input_hint = matches!(method, Some("input" | "editor"))
            .then_some("当前适配器版本暂不支持自由文本输入，请从可用项中选择或取消。可改用带参数的命令，例如 /review uncommitted。");

        let mut detail = if let Some(parsed) = &parsed_content {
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
                .and_then(|r| {
                    r.get("description")
                        .or_else(|| r.get("message"))
                        .or_else(|| r.get("hint"))
                        .or_else(|| r.get("placeholder"))
                })
                .and_then(Value::as_str)
                .filter(|s| !s.trim().is_empty())
                .map(ToOwned::to_owned)
        } else {
            fallback_raw_detail(call_val)
        };

        if category == DecisionCategory::ExtensionQuestion {
            let mut sections = Vec::new();
            for key in ["description", "message", "hint", "placeholder"] {
                if let Some(value) = call_val["rawInput"][key].as_str()
                    && !value.trim().is_empty()
                    && value != title
                    && !sections.contains(&value)
                {
                    sections.push(value);
                }
            }
            if let Some(text) = detail.as_deref()
                && !text.trim().is_empty()
                && !sections.contains(&text)
            {
                sections.push(text);
            }
            detail = (!sections.is_empty()).then(|| sections.join("\n"));
        }
        if detail.is_none() {
            detail = params
                .get("reason")
                .or_else(|| params.get("description"))
                .or_else(|| call.get("description"))
                .and_then(Value::as_str)
                .map(strip_ansi)
                .map(|s| s.trim().to_owned())
                .filter(|s| !s.is_empty());
        }

        if is_browser
            && detail.is_none()
            && let Some(raw_t) = raw_call_title
            && raw_t != super::browser::TOOL_TITLE
        {
            // Keep only the tool identifier prefix (e.g. `sololab-browser: new_page` or `mcp__sololab-browser__click`).
            let clean_action = if let Some(rest) = raw_t.strip_prefix("sololab-browser:") {
                let op = rest.split_whitespace().next().unwrap_or("").trim();
                (!op.is_empty()).then(|| format!("sololab-browser: {op}"))
            } else {
                raw_t.split_whitespace().next().map(ToOwned::to_owned)
            };
            if let Some(op_label) = clean_action {
                detail = Some(op_label);
            }
        }

        if let Some(hint) = unsupported_free_input_hint {
            detail = Some(match detail {
                Some(existing) => format!("{existing}\n{hint}"),
                None => hint.to_owned(),
            });
        }

        let mut tool_kind =
            parse_tool_kind(call.get("kind").and_then(Value::as_str)).unwrap_or(ToolKind::Other);
        if tool_kind == ToolKind::Other && !diffs.is_empty() {
            tool_kind = ToolKind::Edit;
        }

        let raw_options = params["options"].as_array()?;
        let mut keys = Vec::new();
        let mut choices = Vec::new();
        let mut kinds = Vec::new();
        let mut scopes = Vec::new();
        for option in raw_options {
            let opt_id = option["optionId"].as_str()?.to_string();
            let opt_name = option["name"].as_str()?.to_string();
            let opt_kind = option
                .get("kind")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let scope = classify_permission_scope(
                option, &opt_id, &opt_name, &opt_kind, category, call_val,
            );
            keys.push(opt_id);
            choices.push(opt_name);
            kinds.push(opt_kind);
            scopes.push(scope);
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
            .zip(scopes)
            .map(
                |(
                    ((option_id, label), kind),
                    (scope_label, scope_target, modifies_persistent_rules),
                )| {
                    DecisionChoice {
                        option_id: option_id.clone(),
                        label: label.clone(),
                        kind,
                        scope_label,
                        scope_target,
                        modifies_persistent_rules,
                    }
                },
            )
            .collect();
        Some(Self {
            id: id.clone(),
            decision: Decision {
                token,
                category,
                title,
                tool_kind,
                tool_call_id,
                step_index: 1,
                batch_total: 1,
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
        Self::new_with_mode(turn_start, false)
    }

    fn new_with_mode(turn_start: usize, is_replay: bool) -> Self {
        Self {
            browser_calls: HashMap::new(),
            subagents: HashMap::new(),
            turn_start,
            is_replay,
            provider: None,
            skip_permissions: false,
            last_user_msg_id: None,
            last_agent_msg_id: None,
            permissions: VecDeque::new(),
            approval_batch_completed: 0,
            approval_tool_counts: HashMap::new(),
            cancel_deadline: None,
        }
    }

    fn owns_subagent(&self, session_id: &str) -> bool {
        self.subagents.contains_key(session_id)
    }

    fn subagent_label(&self, session_id: &str) -> Option<String> {
        self.subagents
            .get(session_id)
            .map(SubagentTrack::display_title)
    }

    fn sync_subagent_block(&self, state: &Shared, child_sid: &str) {
        let Some(track) = self.subagents.get(child_sid) else {
            return;
        };
        let tool_id = format!("subagent:{child_sid}");
        let display_title = track.display_title();
        let status = track.status;
        let snapshot = track.snapshot(self.is_replay);
        let detail_text = snapshot.summary.clone().unwrap_or_default();
        let floor = self.turn_start;
        update(state, |v| {
            let start = floor.min(v.blocks.len());
            let existing = v.blocks[start..]
                .iter()
                .rposition(|b| matches!(b, Output::Tool { id, .. } if id == &tool_id))
                .map(|rel| start + rel);
            if let Some(pos) = existing {
                if let Output::Tool {
                    title,
                    status: st,
                    subagent,
                    detail,
                    ..
                } = &mut v.blocks[pos]
                {
                    *title = display_title;
                    *st = status;
                    *subagent = Some(snapshot);
                    *detail = detail_text;
                }
            } else {
                v.blocks.push(Output::Tool {
                    id: tool_id,
                    kind: ToolKind::Other,
                    title: display_title,
                    status,
                    locations: Vec::new(),
                    diffs: Vec::new(),
                    terminal_output: None,
                    media: Vec::new(),
                    subagent: Some(snapshot),
                    raw_input_json: None,
                    raw_output_json: None,
                    browser_failure: None,
                    detail: detail_text,
                });
            }
        });
    }

    fn mark_subagent_cancelling(&mut self, state: &Shared, child_sid: &str) {
        if let Some(track) = self.subagents.get_mut(child_sid) {
            track.can_cancel = false;
            self.sync_subagent_block(state, child_sid);
        }
    }

    fn upsert_subagent(&mut self, state: &Shared, parent_sid: Option<&str>, event: &Value) {
        let Some(child_sid) = event
            .get("sessionId")
            .or_else(|| event.get("subagentSessionId"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            return;
        };
        self.last_agent_msg_id = None;
        let track = self
            .subagents
            .entry(child_sid.to_owned())
            .or_insert_with(|| SubagentTrack {
                session_id: child_sid.to_owned(),
                parent_session_id: parent_sid.map(ToOwned::to_owned),
                title: "Agent".into(),
                role: None,
                status: if self.is_replay {
                    ToolStatus::Completed
                } else {
                    ToolStatus::InProgress
                },
                current_step: None,
                recent_steps: Vec::new(),
                summary_buf: String::new(),
                can_cancel: false,
            });
        if track.parent_session_id.is_none()
            && let Some(p) = parent_sid
        {
            track.parent_session_id = Some(p.to_owned());
        }
        if let Some(title) = event
            .get("title")
            .or_else(|| event.get("name"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            track.title = title.to_owned();
        }
        if let Some(role) = event
            .get("description")
            .or_else(|| event.get("role"))
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            track.role = Some(role.to_owned());
        }
        if let Some(caps) = event.get("capabilities")
            && let Some(cancel_cap) = caps.get("cancel")
        {
            track.can_cancel = cancel_cap.is_object();
        }
        if let Some(st_obj) = event.get("state") {
            let phase = st_obj
                .get("state")
                .and_then(Value::as_str)
                .or_else(|| st_obj.as_str());
            match phase {
                Some("working" | "running" | "in_progress") => {
                    track.status = ToolStatus::InProgress;
                }
                Some("idle" | "completed" | "stopped" | "failed" | "cancelled") => {
                    let stop_reason = st_obj.get("stopReason").and_then(Value::as_str);
                    if stop_reason == Some("cancelled") || phase == Some("cancelled") {
                        track.status = ToolStatus::Interrupted;
                    } else if matches!(stop_reason, Some("error" | "refusal"))
                        || phase == Some("failed")
                        || st_obj.get("error").is_some_and(Value::is_object)
                    {
                        track.status = ToolStatus::Failed;
                        if let Some(err_msg) = st_obj["error"]["message"]
                            .as_str()
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            && track.summary_buf.trim().is_empty()
                        {
                            track.summary_buf = err_msg.to_owned();
                        }
                    } else {
                        track.status = ToolStatus::Completed;
                    }
                    track.can_cancel = false;
                }
                _ => {}
            }
        }
        let sid_owned = child_sid.to_owned();
        self.sync_subagent_block(state, &sid_owned);
    }

    fn apply_session_message(&mut self, state: &Shared, event: &Value) {
        let mut text_parts = Vec::new();
        if let Some(arr) = event.get("content").and_then(Value::as_array) {
            for item in arr {
                if let Some(t) = extract_plain_text(item) {
                    let clean = strip_ansi(&t).trim().to_owned();
                    if !clean.is_empty() {
                        text_parts.push(clean);
                    }
                }
            }
        } else if let Some(c) = event.get("content")
            && let Some(t) = extract_plain_text(c)
        {
            let clean = strip_ansi(&t).trim().to_owned();
            if !clean.is_empty() {
                text_parts.push(clean);
            }
        }
        let joined = text_parts.join(" ");
        if joined.is_empty() {
            return;
        }
        let first_line = joined
            .lines()
            .map(str::trim)
            .find(|l| !l.is_empty())
            .unwrap_or("")
            .to_owned();

        if let Some(recipient) = event.get("recipientSessionId").and_then(Value::as_str)
            && let Some(track) = self.subagents.get_mut(recipient)
        {
            if track.current_step.is_none() && !first_line.is_empty() {
                let snippet = if first_line.chars().count() > 80 {
                    format!("{}…", first_line.chars().take(80).collect::<String>())
                } else {
                    first_line.clone()
                };
                track.current_step = Some(snippet);
            }
            let r_owned = recipient.to_owned();
            self.sync_subagent_block(state, &r_owned);
        }
        if let Some(sender) = event.get("senderSessionId").and_then(Value::as_str)
            && let Some(track) = self.subagents.get_mut(sender)
        {
            track.summary_buf = joined;
            let s_owned = sender.to_owned();
            self.sync_subagent_block(state, &s_owned);
        }
    }

    fn apply_child_update(&mut self, state: &Shared, child_sid: &str, event: &Value) {
        match event["sessionUpdate"].as_str() {
            Some("subagent_update" | "subagent_spawned" | "subagent_state_update") => {
                self.upsert_subagent(state, Some(child_sid), event);
            }
            Some("session_message" | "session_message_chunk") => {
                self.apply_session_message(state, event);
            }
            Some("session_info_update") => {
                if let Some(title) = event
                    .get("title")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    && let Some(track) = self.subagents.get_mut(child_sid)
                {
                    track.title = title.to_owned();
                    self.sync_subagent_block(state, child_sid);
                }
            }
            Some("tool_call" | "tool_call_update") => {
                if let Some(title) = event
                    .get("title")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    && let Some(track) = self.subagents.get_mut(child_sid)
                {
                    let clean = strip_ansi(title);
                    track.current_step = Some(clean.clone());
                    if track.recent_steps.last() != Some(&clean) {
                        if track.recent_steps.len() >= 12 {
                            track.recent_steps.remove(0);
                        }
                        track.recent_steps.push(clean);
                    }
                    self.sync_subagent_block(state, child_sid);
                }
            }
            Some("agent_thought_chunk") => {
                if let Some(chunk) = extract_plain_text(&event["content"])
                    && let Some(track) = self.subagents.get_mut(child_sid)
                    && track.current_step.is_none()
                    && let Some(line) = chunk.lines().map(str::trim).find(|l| !l.is_empty())
                {
                    let snippet = if line.chars().count() > 80 {
                        format!("{}…", line.chars().take(80).collect::<String>())
                    } else {
                        line.to_owned()
                    };
                    track.current_step = Some(snippet);
                    self.sync_subagent_block(state, child_sid);
                }
            }
            Some("agent_message_chunk") => {
                if let ParsedMessageContent::Text(chunk) = parse_message_content(&event["content"])
                    && !chunk.is_empty()
                    && let Some(track) = self.subagents.get_mut(child_sid)
                {
                    if track.summary_buf.len() < 8192 {
                        track.summary_buf.push_str(&chunk);
                    }
                    self.sync_subagent_block(state, child_sid);
                }
            }
            Some("async_task_spawned" | "async_task_state_update" | "terminal_update") => {
                self.apply_background_task(state, child_sid, event);
            }
            _ => {}
        }
    }

    fn apply_background_task(&self, state: &Shared, session_id: &str, event: &Value) {
        if self.is_replay {
            return;
        }
        match event["sessionUpdate"].as_str() {
            Some("async_task_spawned") => {
                let Some(task_id) = event["asyncTaskId"]
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    return;
                };
                let command = event["name"]
                    .as_str()
                    .or_else(|| event["command"].as_str())
                    .map(strip_ansi)
                    .unwrap_or_else(|| "后台终端任务".into());
                let tool_call_id = event["toolCallId"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let pid = event["processId"]
                    .as_u64()
                    .or_else(|| event["pid"].as_u64())
                    .and_then(|v| u32::try_from(v).ok());
                let can_stop = event
                    .get("canStop")
                    .and_then(Value::as_bool)
                    .unwrap_or(true);
                update(state, |v| {
                    if let Some(existing) =
                        v.background_tasks.iter_mut().find(|t| t.task_id == task_id)
                    {
                        existing.command = command;
                        if pid.is_some() {
                            existing.pid = pid;
                        }
                        existing.can_stop = can_stop;
                    } else {
                        v.background_tasks.push(AcpBackgroundTask {
                            task_id: task_id.to_owned(),
                            session_id: session_id.to_owned(),
                            tool_call_id,
                            command,
                            pid,
                            can_stop,
                        });
                    }
                });
            }
            Some("async_task_state_update") => {
                let Some(task_id) = event["asyncTaskId"].as_str() else {
                    return;
                };
                let phase = event["state"].as_str().unwrap_or("");
                if matches!(phase, "completed" | "failed" | "stopped" | "cancelled") {
                    update(state, |v| {
                        v.background_tasks.retain(|t| t.task_id != task_id);
                    });
                }
            }
            Some("terminal_update") => {
                let Some(term_id) = event["terminalId"]
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    return;
                };
                let exit_present = event.get("exitStatus").is_some()
                    || event.get("exitCode").is_some()
                    || matches!(
                        event["state"].as_str(),
                        Some("exited" | "completed" | "failed" | "stopped" | "cancelled")
                    );
                if exit_present {
                    update(state, |v| {
                        v.background_tasks.retain(|t| t.task_id != term_id);
                    });
                } else if let Some(cmd) = event["command"].as_str().filter(|s| !s.is_empty()) {
                    let can_stop = event["capabilities"]["cancel"].is_object();
                    let clean_cmd = strip_ansi(cmd);
                    update(state, |v| {
                        if let Some(existing) =
                            v.background_tasks.iter_mut().find(|t| t.task_id == term_id)
                        {
                            existing.command = clean_cmd;
                            existing.can_stop = can_stop;
                        } else {
                            v.background_tasks.push(AcpBackgroundTask {
                                task_id: term_id.to_owned(),
                                session_id: session_id.to_owned(),
                                tool_call_id: Some(term_id.to_owned()),
                                command: clean_cmd,
                                pid: None,
                                can_stop,
                            });
                        }
                    });
                }
            }
            _ => {}
        }
    }

    fn apply_cursor_update(&self, state: &Shared, event: &Value) {
        let Some(cursor_id) = event["cursorId"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            return;
        };
        if event.get("capabilities").is_some_and(Value::is_null) {
            update(state, |v| {
                for block in &mut v.blocks {
                    if let Output::Prompt {
                        cursor: Some(cur), ..
                    } = block
                    {
                        if cur.rewind_cursor_id.as_deref() == Some(cursor_id) {
                            cur.rewind_cursor_id = None;
                        }
                        if cur.fork_cursor_id.as_deref() == Some(cursor_id) {
                            cur.fork_cursor_id = None;
                        }
                        if cur.is_empty()
                            && let Output::Prompt { cursor, .. } = block
                        {
                            *cursor = None;
                        }
                    }
                }
                if let Some(cur) = &mut v.turn_cursor {
                    if cur.rewind_cursor_id.as_deref() == Some(cursor_id) {
                        cur.rewind_cursor_id = None;
                    }
                    if cur.fork_cursor_id.as_deref() == Some(cursor_id) {
                        cur.fork_cursor_id = None;
                    }
                    if cur.is_empty() {
                        v.turn_cursor = None;
                    }
                }
            });
            return;
        }
        let caps = &event["capabilities"];
        let can_rewind = caps["rewind"].is_object();
        let can_fork = caps["fork"].is_object();
        if !can_rewind && !can_fork {
            return;
        }
        let is_before = event["anchor"]["position"] == "before" || cursor_id.starts_with("before:");
        let is_after = event["anchor"]["position"] == "after" || cursor_id.starts_with("after:");
        update(state, |v| {
            if can_fork {
                v.can_fork = true;
            }
            if let Some(Output::Prompt { cursor, .. }) = v
                .blocks
                .iter_mut()
                .rev()
                .find(|b| matches!(b, Output::Prompt { .. }))
            {
                let mut cur = cursor.take().unwrap_or_default();
                if can_rewind && is_before {
                    cur.rewind_cursor_id = Some(cursor_id.to_owned());
                }
                if can_fork && (is_after || cur.fork_cursor_id.is_none()) {
                    cur.fork_cursor_id = Some(cursor_id.to_owned());
                }
                if !cur.is_empty() {
                    *cursor = Some(cur);
                }
            }
            if !self.is_replay {
                let mut live_cur = v.turn_cursor.take().unwrap_or_default();
                if can_rewind && is_before {
                    live_cur.rewind_cursor_id = Some(cursor_id.to_owned());
                }
                if can_fork && (is_after || live_cur.fork_cursor_id.is_none()) {
                    live_cur.fork_cursor_id = Some(cursor_id.to_owned());
                }
                if !live_cur.is_empty() {
                    v.turn_cursor = Some(live_cur);
                }
            }
        });
    }

    fn refresh_front_decision(&mut self) {
        let queued = self.permissions.len() as u32;
        let batch_step = self.approval_batch_completed + 1;
        let batch_total = self.approval_batch_completed + queued;
        let front_tool_id = self
            .permissions
            .front()
            .and_then(|p| p.decision.tool_call_id.clone());
        let tool_progress = front_tool_id.as_deref().and_then(|tc_id| {
            let seen = *self.approval_tool_counts.get(tc_id)?;
            let behind = self
                .permissions
                .iter()
                .skip(1)
                .filter(|p| p.decision.tool_call_id.as_deref() == Some(tc_id))
                .count() as u32;
            Some((seen.saturating_sub(behind).max(1), seen))
        });
        if let Some(front) = self.permissions.front_mut() {
            if let Some((tool_step, tool_total)) = tool_progress {
                front.decision.step_index = batch_step.max(tool_step);
                front.decision.batch_total = batch_total.max(tool_total);
            } else {
                front.decision.step_index = batch_step;
                front.decision.batch_total = batch_total;
            }
        }
    }

    fn enqueue_permission(&mut self, state: &Shared, perm: Permission) {
        if let Some(tc_id) = perm.decision.tool_call_id.clone() {
            *self.approval_tool_counts.entry(tc_id).or_insert(0) += 1;
        }
        self.permissions.push_back(perm);
        self.refresh_front_decision();
        let front = self.permissions.front().map(|p| p.decision.clone());
        update(state, |v| v.decision = front);
    }

    fn expire_pending_permissions(&mut self, state: &Shared) {
        let expired: Vec<_> = self.permissions.drain(..).collect();
        self.approval_batch_completed = 0;
        if expired.is_empty() {
            return;
        }
        update(state, |v| {
            v.decision = None;
            for p in expired {
                v.blocks.push(Output::DecisionRecord {
                    category: p.decision.category,
                    title: p.decision.title,
                    choice: None,
                    outcome: DecisionOutcomeState::Expired,
                });
            }
        });
    }

    fn answer(&mut self, link: &Link, state: &Shared, token: u64, option_id: &str) -> Result<()> {
        let Some(p) = self
            .permissions
            .front()
            .filter(|p| p.decision.token == token)
        else {
            return Ok(());
        };
        let Some(i) = p.keys.iter().position(|key| key == option_id) else {
            return Ok(());
        };
        let category = p.decision.category;
        let title = p.decision.title.clone();
        let selected = p.decision.choices[i].clone();
        let send_res = link.io.send(
            json!({"id":p.id,"result":{"outcome":{"outcome":"selected","optionId":p.keys[i]}}}),
        );
        self.permissions.pop_front();
        if self.permissions.is_empty() {
            self.approval_batch_completed = 0;
        } else {
            self.approval_batch_completed += 1;
            self.refresh_front_decision();
        }
        self.last_agent_msg_id = None;
        if let Err(err) = send_res {
            update(state, |v| {
                v.blocks.push(Output::DecisionRecord {
                    category,
                    title,
                    choice: Some(selected),
                    outcome: DecisionOutcomeState::Failed,
                });
                v.decision = self.permissions.front().map(|p| p.decision.clone());
            });
            return Err(err);
        }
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
            Some("user_message_chunk") => {
                self.browser_calls.clear();
                let msg_id = event
                    .get("messageId")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let merge_ok = can_merge_chunk(self.last_user_msg_id.as_deref(), msg_id.as_deref());
                match parse_message_content(&event["content"]) {
                    ParsedMessageContent::Text(chunk) => {
                        let mut new_floor = None;
                        update(state, |v| {
                            if merge_ok
                                && let Some(Output::Prompt { text, .. }) = v.blocks.last_mut()
                            {
                                text.push_str(&chunk);
                            } else {
                                v.blocks.push(Output::Prompt {
                                    text: chunk,
                                    files: Vec::new(),
                                    local_paths: Vec::new(),
                                    cursor: None,
                                });
                            }
                            new_floor = Some(v.blocks.len());
                        });
                        if let Some(f) = new_floor {
                            self.turn_start = f;
                        }
                        self.last_user_msg_id = msg_id;
                        self.last_agent_msg_id = None;
                    }
                    ParsedMessageContent::Media(media) => {
                        let file_label = media
                            .name
                            .or(media.uri)
                            .unwrap_or_else(|| media.mime_type.clone());
                        let mut new_floor = None;
                        update(state, |v| {
                            if merge_ok
                                && let Some(Output::Prompt { files, .. }) = v.blocks.last_mut()
                            {
                                if !file_label.is_empty() && !files.contains(&file_label) {
                                    files.push(file_label);
                                }
                            } else {
                                v.blocks.push(Output::Prompt {
                                    text: String::new(),
                                    local_paths: Vec::new(),
                                    files: if file_label.is_empty() {
                                        Vec::new()
                                    } else {
                                        vec![file_label]
                                    },
                                    cursor: None,
                                });
                            }
                            new_floor = Some(v.blocks.len());
                        });
                        if let Some(f) = new_floor {
                            self.turn_start = f;
                        }
                        self.last_user_msg_id = msg_id;
                        self.last_agent_msg_id = None;
                    }
                    ParsedMessageContent::Unsupported(_) | ParsedMessageContent::Empty => {}
                }
            }
            Some("agent_message_chunk") => {
                let msg_id = event
                    .get("messageId")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .map(ToOwned::to_owned);
                let merge_ok =
                    can_merge_chunk(self.last_agent_msg_id.as_deref(), msg_id.as_deref());
                match parse_message_content(&event["content"]) {
                    ParsedMessageContent::Text(chunk) => {
                        if self.provider == Some(Provider::Pi)
                            && !self.is_replay
                            && let Some(notice) = pi::notice(event, &chunk)
                        {
                            update(state, |v| {
                                if chunk == pi::AUTO_COMPACT_FINISHED {
                                    v.pi_compacted = true;
                                }
                                if v.pi_notices.len() >= 12 {
                                    v.pi_notices.remove(0);
                                }
                                v.pi_notices.push(notice);
                            });
                            return;
                        }
                        update(state, |v| {
                            if merge_ok && let Some(Output::Text { text }) = v.blocks.last_mut() {
                                text.push_str(&chunk);
                            } else {
                                v.blocks.push(Output::Text { text: chunk });
                            }
                        });
                        self.last_agent_msg_id = msg_id;
                    }
                    ParsedMessageContent::Media(payload) => {
                        self.last_agent_msg_id = None;
                        update(state, |v| {
                            v.blocks.push(Output::Media { payload });
                        });
                    }
                    ParsedMessageContent::Unsupported(kind) => {
                        self.last_agent_msg_id = None;
                        update(state, |v| {
                            v.blocks.push(Output::Note {
                                text: format!("暂不支持的内容（{kind}）"),
                            });
                        });
                    }
                    ParsedMessageContent::Empty => {}
                }
            }
            Some("agent_thought_chunk") => {
                let Some(chunk) = extract_plain_text(&event["content"]) else {
                    return;
                };
                if chunk.is_empty() {
                    return;
                }
                let floor = self.turn_start;
                let mut kept_trailing_text = false;
                update(state, |v| {
                    let start = floor.min(v.blocks.len());
                    if let Some(Output::Thought { text }) = v.blocks.last_mut() {
                        text.push_str(&chunk);
                        return;
                    }
                    // Late thinking deltas during prose streaming append or insert right
                    // before trailing prose rather than fracturing or overwriting prose.
                    if matches!(v.blocks.last(), Some(Output::Text { .. })) {
                        kept_trailing_text = true;
                        let last_boundary = v.blocks[start..]
                            .iter()
                            .rposition(|b| {
                                matches!(
                                    b,
                                    Output::Tool { .. }
                                        | Output::DecisionRecord { .. }
                                        | Output::QuestionSummary { .. }
                                )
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
                        let text_pos = v.blocks.len() - 1;
                        v.blocks.insert(text_pos, Output::Thought { text: chunk });
                        return;
                    }
                    v.blocks.push(Output::Thought { text: chunk });
                });
                if !kept_trailing_text {
                    self.last_agent_msg_id = None;
                }
            }
            Some("tool_call" | "tool_call_update") => {
                let Some(tool_id) = event["toolCallId"].as_str().filter(|s| !s.is_empty()) else {
                    return;
                };
                self.last_agent_msg_id = None;
                let parsed_kind = parse_tool_kind(event.get("kind").and_then(Value::as_str));
                let parsed_status = event
                    .get("status")
                    .and_then(Value::as_str)
                    .map(parse_tool_status);
                if super::browser::is_browser_call(event) {
                    self.browser_calls.entry(tool_id.to_owned()).or_default();
                }
                if let Some(call) = self.browser_calls.get_mut(tool_id) {
                    let (parsed_status, failure) =
                        call.observe(event, parsed_status, self.is_replay);
                    let blank_on_this_call = call.landed_on_blank_page();
                    let images = (!self.is_replay)
                        .then(|| event["content"].as_array())
                        .flatten()
                        .map(|parts| browser_images(parts));
                    update(state, |v| {
                        let start = self.turn_start.min(v.blocks.len());
                        let pos = v.blocks[start..]
                            .iter()
                            .rposition(
                                |block| matches!(block, Output::Tool {id, ..} if id == tool_id),
                            )
                            .map(|i| start + i)
                            .unwrap_or_else(|| {
                                v.blocks.push(super::browser::tool(
                                    tool_id.into(),
                                    ToolStatus::Pending,
                                    vec![],
                                ));
                                v.blocks.len() - 1
                            });
                        let block = &mut v.blocks[pos];
                        let Output::Tool {
                            status,
                            title,
                            media,
                            ..
                        } = block
                        else {
                            unreachable!();
                        };
                        let previous = title == super::browser::TOOL_TITLE && !self.is_replay;
                        let status = parsed_status.unwrap_or(*status);
                        let contents =
                            images.filter(|items| !items.is_empty()).unwrap_or_else(|| {
                                if previous {
                                    std::mem::take(media)
                                } else {
                                    vec![]
                                }
                            });
                        *block = super::browser::tool(tool_id.into(), status, contents);
                        if !self.is_replay && status == ToolStatus::Completed {
                            v.browser_blank_page = blank_on_this_call;
                        }
                        if status == ToolStatus::Failed
                            && let Some(cause) = failure
                            && let Output::Tool {
                                detail,
                                browser_failure,
                                ..
                            } = block
                        {
                            *browser_failure = Some(cause);
                            *detail = cause.detail().into();
                        }
                    });
                    return;
                }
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
                let parsed_raw_in = event.get("rawInput").and_then(format_raw_payload);
                let parsed_raw_out = event.get("rawOutput").and_then(format_raw_payload);
                let raw_fallback = fallback_raw_detail(event);
                let parsed_questions = event.get("rawInput").and_then(extract_question_items);
                let floor = self.turn_start;

                update(state, |v| {
                    let start = floor.min(v.blocks.len());

                    // Check if this tool call is an interactive Question/Answer summary
                    let existing_qa_pos = v.blocks[start..]
                        .iter()
                        .rposition(
                            |b| matches!(b, Output::QuestionSummary { id, .. } if id == tool_id),
                        )
                        .map(|rel| start + rel);

                    if existing_qa_pos.is_some() || parsed_questions.is_some() {
                        let qa_pos = existing_qa_pos.unwrap_or_else(|| {
                            // Upgrade an earlier placeholder Tool slot with the same ID if one existed
                            if let Some(tool_pos) = v.blocks[start..]
                                .iter()
                                .rposition(
                                    |b| matches!(b, Output::Tool { id, .. } if id == tool_id),
                                )
                                .map(|rel| start + rel)
                            {
                                let prev_title = match &v.blocks[tool_pos] {
                                    Output::Tool { title, .. } if title != "工具调用" => {
                                        title.clone()
                                    }
                                    _ => "交互问答".into(),
                                };
                                let prev_status = match &v.blocks[tool_pos] {
                                    Output::Tool { status, .. } => *status,
                                    _ => ToolStatus::Pending,
                                };
                                v.blocks[tool_pos] = Output::QuestionSummary {
                                    id: tool_id.to_owned(),
                                    title: prev_title,
                                    status: prev_status,
                                    items: Vec::new(),
                                };
                                tool_pos
                            } else {
                                v.blocks.push(Output::QuestionSummary {
                                    id: tool_id.to_owned(),
                                    title: "交互问答".into(),
                                    status: ToolStatus::Pending,
                                    items: Vec::new(),
                                });
                                v.blocks.len() - 1
                            }
                        });

                        if let Output::QuestionSummary {
                            title,
                            status,
                            items,
                            ..
                        } = &mut v.blocks[qa_pos]
                        {
                            if let Some(t) = parsed_title {
                                *title = t;
                            }
                            if let Some(s) = parsed_status {
                                *status = s;
                            }
                            if let Some(new_items) = parsed_questions {
                                // Preserve already recorded answers if items refresh
                                let old_answers: Vec<Option<String>> =
                                    items.iter().map(|i| i.answer.clone()).collect();
                                *items = new_items;
                                for (idx, item) in items.iter_mut().enumerate() {
                                    if item.answer.is_none()
                                        && let Some(Some(prev)) = old_answers.get(idx)
                                    {
                                        item.answer = Some(prev.clone());
                                    }
                                }
                            }
                            let text_det = parsed_content
                                .as_ref()
                                .map(|c| c.text_detail.as_str())
                                .unwrap_or("");
                            apply_answers_to_questions(items, event, text_det);
                        }
                        return;
                    }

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
                            media: Vec::new(),
                            subagent: None,
                            raw_input_json: None,
                            raw_output_json: None,
                            browser_failure: None,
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
                        media,
                        raw_input_json,
                        raw_output_json,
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
                        if let Some(rin) = parsed_raw_in {
                            *raw_input_json = Some(rin);
                        }
                        if let Some(rout) = parsed_raw_out {
                            *raw_output_json = Some(rout);
                        }
                        if let Some(content) = parsed_content {
                            *diffs = content.diffs;
                            *terminal_output = content.terminal_output;
                            *media = content.media;
                            *detail = content.text_detail;
                        }
                        // Avoid duplicating already-rendered structured output
                        let has_structured_output = !diffs.is_empty()
                            || terminal_output.is_some()
                            || !media.is_empty()
                            || !detail.is_empty();
                        if has_structured_output {
                            *raw_output_json = None;
                        } else if detail.is_empty()
                            && raw_input_json.is_none()
                            && raw_output_json.is_none()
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
                self.last_agent_msg_id = None;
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
                    && (used > 0 || self.provider != Some(Provider::Pi))
                {
                    update(state, |v| {
                        v.context_usage = Some(ContextUsage { used, size });
                    });
                }
            }
            Some("session_info_update") => {
                if let Some(title) = event
                    .get("title")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    update(state, |v| {
                        v.session_title = Some(title.to_owned());
                    });
                }
            }
            Some("available_commands_update") => {
                if self.is_replay {
                    return;
                }
                if event["availableCommands"].is_array() {
                    let parsed = parse_slash_commands(&event["availableCommands"]);
                    update(state, |v| {
                        v.available_commands = parsed;
                        v.has_available_commands = true;
                    });
                }
            }
            Some("config_option_update") => {
                // Historical session/load replay must not overwrite active connection config.
                if self.is_replay {
                    return;
                }
                let full_options = event
                    .get("configOptions")
                    .and_then(Value::as_array)
                    .is_some();
                let normalized = if full_options {
                    event.clone()
                } else if let Some(single) = event.get("configOption") {
                    json!({ "configOptions": [single] })
                } else {
                    event.clone()
                };
                let mut incoming = parse_session_catalog_for(self.provider, &normalized);
                // AGY reports the native mode even when the process flag overrides it.
                if self.skip_permissions {
                    incoming.current_mode_id = Some(AGY_FULL_ACCESS_MODE_ID.to_owned());
                }
                let base = state
                    .lock()
                    .unwrap()
                    .view
                    .catalog
                    .clone()
                    .unwrap_or_default();
                let merged = merge_catalog(&base, incoming, full_options);
                apply_catalog_to_state(state, &merged);
            }
            Some("current_mode_update") => {
                if self.is_replay || self.skip_permissions || self.provider == Some(Provider::Pi) {
                    return;
                }
                if let Some(mode_id) = event["currentModeId"].as_str().filter(|s| !s.is_empty()) {
                    update(state, |v| {
                        v.mode_id = Some(mode_id.to_owned());
                        if let Some(cat) = &mut v.catalog {
                            cat.current_mode_id = Some(mode_id.to_owned());
                        }
                    });
                }
            }
            Some("subagent_update" | "subagent_spawned" | "subagent_state_update") => {
                self.upsert_subagent(state, None, event);
            }
            Some("session_message" | "session_message_chunk") => {
                self.apply_session_message(state, event);
            }
            Some("cursor_update") => {
                self.apply_cursor_update(state, event);
            }
            Some("async_task_spawned" | "async_task_state_update" | "terminal_update") => {
                let root_sid = state
                    .lock()
                    .unwrap()
                    .view
                    .native
                    .as_ref()
                    .map(|n| n.session_id.clone())
                    .unwrap_or_default();
                self.apply_background_task(state, &root_sid, event);
            }
            _ => {}
        }
    }
}

pub(super) fn replay_frames(session_id: &str, lines: &[String], as_history: bool) -> TurnView {
    let state = Shared::default();
    state.lock().unwrap().view.running = !as_history;
    let mut turn = Turn::new_with_mode(0, as_history);
    let mut token: u64 = 0;

    for raw in lines {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Ok(frame) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        let Some(method) = frame.get("method").and_then(Value::as_str) else {
            if let Some(result) = frame.get("result")
                && let Some(reason) = result.get("stopReason").and_then(Value::as_str)
            {
                let note = match reason {
                    "end_turn" => None,
                    "cancelled" => Some("已停止".to_owned()),
                    "max_tokens" | "max_turn_requests" => Some("已达到本轮输出限制。".to_owned()),
                    other => Some(format!("Agent 已结束本轮：{other}")),
                };
                finish(&state, note, None);
            }
            continue;
        };
        let params = &frame["params"];
        let Some(sid) = params.get("sessionId").and_then(Value::as_str) else {
            // Connection-level notification (e.g. Grok _x.ai/settings/update)
            continue;
        };
        let is_root = session_id.is_empty() || sid == session_id;
        let is_child = !is_root && turn.owns_subagent(sid);
        if !is_root && !is_child {
            continue;
        }
        if frame.get("id").is_some() {
            // History replay never restores live approval buttons.
            if !as_history && method == "session/request_permission" {
                token += 1;
                if let Some(mut perm) = Permission::parse(&frame["id"], params, token) {
                    if is_child && let Some(sub_label) = turn.subagent_label(sid) {
                        perm.decision.title = format!("{sub_label} · {}", perm.decision.title);
                    }
                    turn.enqueue_permission(&state, perm);
                }
            }
        } else if method == "session/update" {
            if is_root {
                turn.apply(&state, &params["update"]);
            } else {
                turn.apply_child_update(&state, sid, &params["update"]);
            }
        }
    }

    let mut view = state.lock().unwrap().view.clone();
    if as_history {
        super::browser::finish_tools(&mut view.blocks);
        finish_subagents(&mut view.blocks, false);
    }
    view
}

// The discovery connection only owns disposable probe sessions. The only prompt
// allowed here is Antigravity's advertised, non-generative ACP /usage command.
#[derive(Default)]
pub(super) struct Catalog {
    link: tokio::sync::Mutex<Option<Link>>,
    // pi-acp defaults an unscoped list to the last session/new or load cwd,
    // even after session/close. Never probe or open a project on this link.
    pi_history_link: tokio::sync::Mutex<Option<Link>>,
    archive_link: tokio::sync::Mutex<Option<Link>>,
    stopped: tokio::sync::watch::Sender<bool>,
}

impl Catalog {
    pub async fn fetch(&self, program: &Program, list: bool) -> Result<Vec<HistoryEntry>> {
        if list && program.provider == Provider::Pi {
            return self
                .read_with(&self.pi_history_link, program, async |client| {
                    client.entries(None).await
                })
                .await;
        }
        self.read(program, async |client| {
            if list {
                client.entries(None).await
            } else {
                Ok(Vec::new())
            }
        })
        .await
    }

    pub async fn archive_session(
        &self,
        program: &Program,
        session_id: &str,
    ) -> std::result::Result<(), HistoryError> {
        self.with_archive_link(program, async |client| {
            client.set_archived(session_id, true).await
        })
        .await
    }

    pub async fn unarchive_session(
        &self,
        program: &Program,
        session_id: &str,
    ) -> std::result::Result<(), HistoryError> {
        self.with_archive_link(program, async |client| {
            client.set_archived(session_id, false).await
        })
        .await
    }

    pub async fn list_archived(
        &self,
        program: &Program,
    ) -> std::result::Result<Vec<HistoryEntry>, HistoryError> {
        self.with_archive_link(program, async |client| client.archived_entries().await)
            .await
    }

    async fn with_archive_link<T>(
        &self,
        program: &Program,
        op: impl AsyncFn(&mut Link) -> std::result::Result<T, HistoryError>,
    ) -> std::result::Result<T, HistoryError> {
        let mut stopped = self.stopped.subscribe();
        let mut slot = self.archive_link.lock().await;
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
                    client.handshake_for_archive().await?;
                }
                op(&mut client).await
            };
            let result = tokio::select! {
                _ = stopped.changed() => Err("引擎已关闭".into()),
                reply = timeout(Duration::from_secs(20), request) =>
                    reply.unwrap_or_else(|_| Err("ACP 归档请求超时".into())),
            };
            if result.is_ok() {
                *slot = Some(client);
                return result;
            }
            if matches!(result, Err(HistoryError::InUse)) {
                *slot = Some(client);
                return result;
            }
            client.io.close().await;
            if !reuse || attempt != 0 || *stopped.borrow() {
                return result;
            }
        }
        unreachable!()
    }

    pub async fn quota(&self, program: &Program) -> Result<Vec<super::QuotaPool>> {
        // Keep a healthy catalog connection on unsupported commands and parse errors.
        self.read(program, async |client| {
            if client.can_query_quota {
                client.send("quota/status", json!({}))?;
                let pools = match super::usage::parse_quota(&client.response().await?) {
                    Ok(rows) => rows,
                    Err(err) => return Ok(Err(err)),
                };
                if pools.is_empty()
                    && client.can_query_auth_status
                    && let Some(auth) = client.codex_auth_status().await
                {
                    match auth["type"].as_str() {
                        Some("unauthenticated") => {
                            return Ok(Err(login_guidance(Provider::Codex)));
                        }
                        Some("api-key" | "gateway") => {
                            return Ok(Err("当前账号采用 API 按量计费，无固定周期额度上限".into()));
                        }
                        _ => {}
                    }
                }
                return Ok(Ok(pools));
            }
            // Grok Shell exposes a read-only billing extension. Other Grok
            // ACP servers can return -32601 for this method.
            if client.grok_shell {
                client.send("_x.ai/billing", json!({}))?;
                return Ok(super::usage::parse_grok_quota(&client.response().await?));
            }
            if client.provider == Provider::Antigravity {
                if client.session.is_empty() {
                    client
                        .new_probe(&program.cwd(&std::env::temp_dir())?)
                        .await?;
                }
                if !client.session.is_empty()
                    && timeout(
                        Duration::from_secs(2),
                        client.advertises_command("usage", None),
                    )
                    .await
                    .unwrap_or(Ok(false))?
                {
                    let text = client.command_report("/usage").await?;
                    return Ok(super::usage::parse_agy_quota(&text));
                }
            }
            if client.provider == Provider::Pi {
                return Ok(Err(
                    "Pi 使用所选上游模型的 API 按量计费，不支持账户周期配额。".into(),
                ));
            }
            Ok(Err("当前 ACP 入口不支持额度查询".into()))
        })
        .await?
    }

    async fn read<T>(
        &self,
        program: &Program,
        query: impl AsyncFn(&mut Link) -> Result<T>,
    ) -> Result<T> {
        self.read_with(&self.link, program, query).await
    }

    async fn read_with<T>(
        &self,
        link: &tokio::sync::Mutex<Option<Link>>,
        program: &Program,
        query: impl AsyncFn(&mut Link) -> Result<T>,
    ) -> Result<T> {
        let mut stopped = self.stopped.subscribe();
        let mut slot = link.lock().await;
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
                query(&mut client).await
            };
            let result = tokio::select! {
                _ = stopped.changed() => Err("引擎已关闭".into()),
                reply = timeout(Duration::from_secs(15), request) =>
                    reply.unwrap_or_else(|_| Err("读取 ACP 数据超时".into())),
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

    pub async fn probe_session_catalog(
        &self,
        program: &Program,
        target: Option<&str>,
    ) -> Result<SessionCatalog> {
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
            let session = client.new_probe(&probe_dir).await?;
            let mut catalog = parse_session_catalog_for(Some(program.provider), &session);
            if catalog.available_commands.is_empty() && !client.pending_commands.is_empty() {
                catalog.available_commands = client.pending_commands.clone();
            }
            let result = client.probe_model_options(&mut catalog, target).await;
            if program.provider != Provider::Antigravity
                && client.can_close_session
                && !client.session.is_empty()
                && client
                    .send("session/close", json!({"sessionId": client.session}))
                    .is_ok()
            {
                let _ = timeout(Duration::from_millis(250), client.response()).await;
                client.session.clear();
            }
            result?;
            if catalog.available_commands.is_empty() && !client.pending_commands.is_empty() {
                catalog.available_commands = client.pending_commands.clone();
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
        if let Some(link) = self.pi_history_link.lock().await.take() {
            link.io.close().await;
        }
        if let Some(link) = self.archive_link.lock().await.take() {
            link.io.close().await;
        }
    }
}

fn is_login_required_error(message: &str) -> bool {
    let lower = message.to_ascii_lowercase();
    message.contains("请先通过对应 CLI 完成登录")
        || message.contains("未登录")
        || message.contains("尚未完成认证")
        || lower.contains("not logged in")
        || lower.contains("unauthenticated")
        || lower.contains("unauthorized")
        || lower.contains("authentication required")
        || lower.contains("auth_required")
        || lower.contains("sign in")
        || lower.contains("login required")
        || lower.contains("codex login")
}

fn login_guidance(provider: Provider) -> String {
    match provider {
        Provider::Antigravity => "尚未完成登录，请在终端运行 agy 登录账号后点击「重新检测」。".into(),
        Provider::Codex => {
            "尚未完成认证，请在终端运行 codex login 登录 ChatGPT 账号，或配置 CODEX_API_KEY / OPENAI_API_KEY 后点击「重新检测」。".into()
        }
        Provider::Grok => "尚未完成登录，请在终端运行 grok 登录账号后点击「重新检测」。".into(),
        Provider::Pi => "尚未配置可用模型或登录，请在终端运行 pi 完成配置后点击「重新检测」。".into(),
    }
}

fn format_codex_auth_detail(auth: &Value) -> Option<String> {
    match auth["type"].as_str()? {
        "chat-gpt" => match auth["email"].as_str().filter(|s| !s.is_empty()) {
            Some(email) => Some(format!("ChatGPT 账号（{email}）")),
            None => Some("ChatGPT 账号".into()),
        },
        "api-key" => Some("API Key 按量计费".into()),
        "gateway" => match auth["name"].as_str().filter(|s| !s.is_empty()) {
            Some(name) => Some(format!("自定义 Gateway（{name}）")),
            None => Some("自定义 Gateway".into()),
        },
        _ => None,
    }
}

fn summarize_capabilities(provider: Provider, init: &Value) -> Vec<String> {
    let mut caps = Vec::new();
    let agent_caps = &init["agentCapabilities"];
    let prompts = &agent_caps["promptCapabilities"];
    let session_caps = &agent_caps["sessionCapabilities"];
    if agent_caps["loadSession"] == true {
        caps.push("会话续接".into());
    }
    if session_caps["list"].is_object() {
        caps.push("历史同步".into());
    }
    if init["_meta"]["sessionRead"]["supported"] == true {
        caps.push("无锁历史读取".into());
    }
    if parse_archive_protocol(init) != ArchiveProtocol::None {
        caps.push("原生归档".into());
    }
    if prompts["image"] == true {
        caps.push("图片".into());
    }
    if prompts["audio"] == true {
        caps.push("音频".into());
    }
    if prompts["embeddedContext"] == true {
        caps.push("内嵌上下文".into());
    }
    if init["_meta"]["steering"]["supported"] == true {
        caps.push("运行中插话".into());
    }
    let air_caps = init["_meta"]["jetbrains"]["air"]["capabilities"].as_array();
    let has_air =
        |name: &str| air_caps.is_some_and(|arr| arr.iter().any(|v| v.as_str() == Some(name)));
    if session_caps["subagents"].is_object() || has_air("nativeSubagentSessions") {
        caps.push("子 Agent 协同".into());
    }
    if session_caps["rewind"].is_object() || has_air("sessionRewind") {
        caps.push("原地回退".into());
    }
    if session_caps["fork"].is_object() {
        caps.push("会话分叉".into());
    }
    if agent_caps["quota"].is_object() || provider == Provider::Antigravity {
        caps.push("配额查询".into());
    }
    if agent_caps["loadSession"] == true && super::browser::compatible(provider, &init["agentInfo"])
    {
        caps.push("Chrome 协同".into());
    }
    caps
}

const PROBE_INIT_TIMEOUT: Duration = Duration::from_secs(10);
const PROBE_READY_TIMEOUT: Duration = Duration::from_secs(20);

pub async fn probe_endpoint(program: &Program) -> EndpointProbe {
    probe_endpoint_with_timeouts(program, PROBE_INIT_TIMEOUT, PROBE_READY_TIMEOUT).await
}

async fn probe_endpoint_with_timeouts(
    program: &Program,
    init_timeout: Duration,
    ready_timeout: Duration,
) -> EndpointProbe {
    let exe_path = program.path.to_string_lossy().into_owned();
    let probe_dir = match program.cwd(&std::env::temp_dir()) {
        Ok(dir) => dir,
        Err(err) => {
            return EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(err),
            };
        }
    };
    let mut link = match Link::spawn(program, &probe_dir) {
        Ok(client) => client,
        Err(err) => {
            return EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(err),
            };
        }
    };

    let init_step = async {
        let client_capabilities = if program.provider == Provider::Codex {
            json!({
                "plan": {},
                "_meta": {
                    "jetbrains": {
                        "air": {
                            "version": 1,
                            "capabilities": ["sessionIndex"]
                        }
                    }
                }
            })
        } else {
            json!({"plan": {}})
        };
        link.send(
            "initialize",
            json!({"protocolVersion": 1, "clientCapabilities": client_capabilities}),
        )?;
        let init = link.response().await?;
        if init["protocolVersion"] != 1 {
            return Err("需要支持 ACP v1 的入口。".to_owned());
        }
        Ok(init)
    };

    let init = match timeout(init_timeout, init_step).await {
        Ok(Ok(init)) => init,
        Ok(Err(err)) => {
            let stderr_diag = link
                .io
                .stderr_tail()
                .and_then(|raw| redact_diagnostic(&raw));
            link.close().await;
            if is_login_required_error(&err) {
                return EndpointProbe {
                    health: EndpointHealth::NeedsLogin,
                    executable_path: Some(exe_path),
                    agent_name: None,
                    agent_version: None,
                    capabilities: Vec::new(),
                    detail: Some(login_guidance(program.provider)),
                };
            }
            let detail = match stderr_diag {
                Some(diag) if !err.contains(&diag) => format!("{err}（{diag}）"),
                _ => err,
            };
            return EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(detail),
            };
        }
        Err(_) => {
            let stderr_diag = link
                .io
                .stderr_tail()
                .and_then(|raw| redact_diagnostic(&raw));
            link.close().await;
            let detail = match stderr_diag {
                Some(diag) => format!("ACP 握手探测超时（{diag}）。"),
                None => "ACP 握手探测超时。".into(),
            };
            return EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(detail),
            };
        }
    };

    let agent_name = init["agentInfo"]["name"]
        .as_str()
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned);
    let agent_version = init["agentInfo"]["version"]
        .as_str()
        .filter(|s| !s.is_empty())
        .map(ToOwned::to_owned);
    let capabilities = summarize_capabilities(program.provider, &init);
    link.can_close_session = init["agentCapabilities"]["sessionCapabilities"]["close"].is_object();
    let codex_auth_supported = program.provider == Provider::Codex
        && (init["agentInfo"]["name"] == "@agentclientprotocol/codex-acp"
            || init["_meta"]["sessionRead"]["supported"] == true);
    let terminal_login = program.provider == Provider::Pi
        && init["authMethods"].as_array().is_some_and(|methods| {
            methods
                .iter()
                .any(|m| m["id"] == "pi_terminal_login" && m["type"] == "terminal")
        });
    let login_help = || {
        if terminal_login {
            "请在终端运行 pi-acp --terminal-login 配置模型服务商，然后重新检测。".to_owned()
        } else {
            login_guidance(program.provider)
        }
    };

    let ready_step = async {
        if codex_auth_supported && let Some(auth) = link.codex_auth_status().await {
            if auth["type"] == "unauthenticated" {
                return Ok((
                    EndpointHealth::NeedsLogin,
                    Some(login_guidance(program.provider)),
                ));
            }
            if let Some(auth_label) = format_codex_auth_detail(&auth) {
                return Ok((EndpointHealth::Ready, Some(auth_label)));
            }
        }

        match link.new_probe(&probe_dir).await {
            Ok(payload)
                if terminal_login
                    && parse_session_catalog_for(Some(Provider::Pi), &payload)
                        .models
                        .is_empty() =>
            {
                Ok((EndpointHealth::NeedsLogin, Some(login_help())))
            }
            Ok(_) => Ok((EndpointHealth::Ready, None)),
            Err(err)
                if is_login_required_error(&err)
                    || (terminal_login && err.contains("Configure an API key")) =>
            {
                Ok((EndpointHealth::NeedsLogin, Some(login_help())))
            }
            Err(err) => Err(err),
        }
    };

    let outcome = timeout(ready_timeout, ready_step).await;
    let stderr_diag = link
        .io
        .stderr_tail()
        .and_then(|raw| redact_diagnostic(&raw));
    link.close().await;

    match outcome {
        Ok(Ok((health, detail))) => EndpointProbe {
            health,
            executable_path: Some(exe_path),
            agent_name,
            agent_version,
            capabilities,
            detail,
        },
        Ok(Err(err)) => {
            if is_login_required_error(&err) {
                return EndpointProbe {
                    health: EndpointHealth::NeedsLogin,
                    executable_path: Some(exe_path),
                    agent_name,
                    agent_version,
                    capabilities,
                    detail: Some(login_guidance(program.provider)),
                };
            }
            let detail = match stderr_diag {
                Some(diag) if !err.contains(&diag) => format!("{err}（{diag}）"),
                _ => err,
            };
            EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name,
                agent_version,
                capabilities,
                detail: Some(detail),
            }
        }
        Err(_) => {
            let detail = match stderr_diag {
                Some(diag) => {
                    format!("ACP 握手已完成，但登录与会话就绪探测超时（{diag}）。")
                }
                None => "ACP 握手已完成，但登录与会话就绪探测超时。".into(),
            };
            EndpointProbe {
                health: EndpointHealth::HandshakeFailed,
                executable_path: Some(exe_path),
                agent_name,
                agent_version,
                capabilities,
                detail: Some(detail),
            }
        }
    }
}

fn parse_archive_protocol(init: &Value) -> ArchiveProtocol {
    if init["agentCapabilities"]["sessionCapabilities"]["archive"].is_object() {
        return ArchiveProtocol::Standard;
    }
    if init["_meta"]["jetbrains"]["air"]["capabilities"]
        .as_array()
        .is_some_and(|caps| caps.iter().any(|v| v.as_str() == Some("sessionArchive")))
    {
        return ArchiveProtocol::SessionIndex;
    }
    ArchiveProtocol::None
}

pub async fn read_archived(
    program: &Program,
    native: &NativeSession,
) -> std::result::Result<history::HistoryReplay, HistoryError> {
    let cwd_path = Path::new(&native.cwd);
    let resolved_cwd = if cwd_path.is_absolute() && cwd_path.is_dir() {
        program.cwd(cwd_path).ok()
    } else {
        None
    };
    let spawn_dir = resolved_cwd.clone().unwrap_or_else(std::env::temp_dir);
    let mut link = Link::spawn(program, &spawn_dir)?;
    let handshake = link.handshake().await;
    if let Err(err) = handshake {
        link.io.close().await;
        return Err(err.into());
    }
    if link.can_read_session {
        let state = Shared::default();
        let mut params = json!({"sessionId": native.session_id});
        if let Some(dir) = &resolved_cwd {
            params["cwd"] = json!(dir.to_string_lossy());
        }
        let can_fork = link.can_fork_session;
        let send_res = link.send("_session/read", params);
        let result = match send_res {
            Ok(()) => link
                .receive_result(Some((&native.session_id, &state)))
                .await
                .map(|_| ()),
            Err(err) => Err(err.into()),
        };
        link.io.close().await;
        result?;
        let mut guard = state.lock().unwrap();
        return Ok(history::HistoryReplay {
            blocks: std::mem::take(&mut guard.view.blocks),
            model: guard.view.model.take(),
            model_id: guard.view.model_id.take(),
            thought_level: guard.view.thought_level.take(),
            speed: guard.view.speed.take(),
            mode_id: guard.view.mode_id.take(),
            can_fork: can_fork || guard.view.can_fork,
            catalog: guard.view.catalog.take(),
        });
    }
    link.close().await;
    read(program, native, false).await
}

pub async fn read(
    program: &Program,
    native: &NativeSession,
    verify_writable: bool,
) -> std::result::Result<history::HistoryReplay, HistoryError> {
    let cwd = Path::new(&native.cwd);
    if !cwd.is_absolute() || !cwd.is_dir() {
        return Err("原工作目录不可访问。".into());
    }
    let cwd = program.cwd(cwd)?;
    let mut link = Link::spawn(program, &cwd)?;
    let handshake = link.handshake().await;
    if let Err(err) = handshake {
        link.close().await;
        return Err(err.into());
    }
    if !verify_writable && link.can_read_session {
        let state = Shared::default();
        let read_outcome = async {
            let resolved_cwd = link.verify_listed_cwd(&cwd, native).await?;
            link.send(
                "_session/read",
                json!({
                    "sessionId": native.session_id,
                    "cwd": resolved_cwd.to_string_lossy()
                }),
            )?;
            let response = link
                .receive_result(Some((&native.session_id, &state)))
                .await?;
            if response.get("configOptions").is_some()
                || response.get("models").is_some()
                || response.get("modes").is_some()
            {
                let catalog = parse_session_catalog_for(Some(program.provider), &response);
                apply_catalog_to_state(&state, &catalog);
            }
            Ok::<_, HistoryError>(())
        }
        .await;
        let can_fork = link.can_fork_session;
        link.close().await;
        read_outcome?;
        let mut guard = state.lock().unwrap();
        return Ok(history::HistoryReplay {
            blocks: std::mem::take(&mut guard.view.blocks),
            model: guard.view.model.take(),
            model_id: guard.view.model_id.take(),
            thought_level: guard.view.thought_level.take(),
            speed: guard.view.speed.take(),
            mode_id: guard.view.mode_id.take(),
            can_fork: can_fork || guard.view.can_fork,
            catalog: guard.view.catalog.take(),
        });
    }
    let state = Shared::default();
    let can_fork = link.can_fork_session;
    let result = link
        .initialize_after_handshake(&cwd, &state, Some(native), None, &[])
        .await;
    if program.provider == Provider::Pi && result.is_ok() {
        // pi-acp publishes commands *after* returning session/load.
        if !link.has_pending_commands {
            let _ = timeout(
                Duration::from_secs(2),
                link.advertises_command("session", Some(&state)),
            )
            .await;
        }
        if link.commands_session.as_deref() == Some(&link.session) {
            link.publish_pi_commands(&state);
        }
    }
    link.close().await;
    let mut guard = state.lock().unwrap();
    Ok(history::HistoryReplay {
        blocks: result?,
        model: guard.view.model.take(),
        model_id: guard.view.model_id.take(),
        thought_level: guard.view.thought_level.take(),
        speed: guard.view.speed.take(),
        mode_id: guard.view.mode_id.take(),
        can_fork: can_fork || guard.view.can_fork,
        catalog: guard.view.catalog.take(),
    })
}

pub async fn rewind(
    program: &Program,
    native: &NativeSession,
    cursor_id: &str,
) -> std::result::Result<(), HistoryError> {
    let cwd = Path::new(&native.cwd);
    if !cwd.is_absolute() || !cwd.is_dir() {
        return Err("原工作目录不可访问。".into());
    }
    let cwd = program.cwd(cwd)?;
    let mut link = Link::spawn(program, &cwd)?;
    if let Err(err) = link.handshake().await {
        link.close().await;
        return Err(err.into());
    }
    if !link.can_load {
        link.close().await;
        return Err("当前 CLI 的 ACP 入口不支持加载与回退会话。".into());
    }
    let outcome = async {
        let load_cwd = link.verify_listed_cwd(&cwd, native).await?;
        link.send(
            "session/load",
            json!({
                "sessionId": native.session_id,
                "cwd": load_cwd,
                "mcpServers": []
            }),
        )?;
        let loaded = link.receive_result(None).await?;
        if loaded
            .get("sessionId")
            .is_some_and(|id| id != &native.session_id)
        {
            return Err("CLI 会话 ID 不一致，已中止回退。".into());
        }
        link.session = native.session_id.clone();
        link.rewind_open_session(cursor_id).await
    }
    .await;
    link.close().await;
    outcome
}

pub async fn fork(
    program: &Program,
    native: &NativeSession,
    cursor_id: Option<&str>,
) -> std::result::Result<ForkedSession, HistoryError> {
    let cwd = Path::new(&native.cwd);
    if !cwd.is_absolute() || !cwd.is_dir() {
        return Err("原工作目录不可访问。".into());
    }
    let cwd = program.cwd(cwd)?;
    let mut link = Link::spawn(program, &cwd)?;
    if let Err(err) = link.handshake().await {
        link.close().await;
        return Err(err.into());
    }
    if !link.can_fork_session {
        link.close().await;
        return Err("当前 CLI 的 ACP 入口不支持会话分叉。".into());
    }
    let outcome = async {
        let fork_cwd = link.verify_listed_cwd(&cwd, native).await?;
        let mut params = json!({
            "sessionId": native.session_id,
            "cwd": fork_cwd,
            "mcpServers": []
        });
        if let Some(cid) = cursor_id.filter(|s| !s.is_empty()) {
            params["cursorId"] = json!(cid);
        }
        link.send("session/fork", params)?;
        let payload = link.receive_result(None).await?;
        let forked_id = payload["sessionId"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or("ACP 分叉响应缺少新会话 ID")?
            .to_owned();
        // Close the newly created fork cleanly when tearing down this temporary link.
        link.session = forked_id.clone();
        let catalog = parse_session_catalog_for(Some(program.provider), &payload);
        let has_catalog = catalog.current_model_id.is_some()
            || !catalog.models.is_empty()
            || !catalog.modes.is_empty();
        Ok::<_, HistoryError>(ForkedSession {
            native: NativeSession {
                session_id: forked_id,
                cwd: native.cwd.clone(),
            },
            catalog: has_catalog.then_some(catalog),
        })
    }
    .await;
    link.close().await;
    outcome
}

fn parse_slash_commands(raw: &Value) -> Vec<SlashCommandItem> {
    let Some(cmds) = raw.as_array() else {
        return Vec::new();
    };
    let mut seen = HashSet::new();
    cmds.iter()
        .filter_map(|item| {
            let name = item
                .get("name")
                .and_then(Value::as_str)?
                .trim()
                .trim_start_matches('/');
            if name.is_empty() || !seen.insert(name.to_owned()) {
                return None;
            }
            let description = item
                .get("description")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .to_owned();
            let input_hint = item
                .get("input")
                .and_then(|inp| inp.get("hint"))
                .and_then(Value::as_str)
                .or_else(|| item.get("inputHint").and_then(Value::as_str))
                .or_else(|| item.get("argumentHint").and_then(Value::as_str))
                .unwrap_or("")
                .trim()
                .to_owned();
            Some(SlashCommandItem {
                name: name.to_owned(),
                description,
                input_hint,
                source: item["source"].as_str().map(str::to_owned),
            })
        })
        .collect()
}

#[cfg(test)]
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
                                speed: None,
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
                            let name = if provider == Some(Provider::Pi) {
                                name.strip_prefix("Thinking: ").unwrap_or(name)
                            } else {
                                name
                            };
                            let description = opt["description"]
                                .as_str()
                                .filter(|s| !s.is_empty())
                                .map(ToOwned::to_owned);
                            Some(ConfigOptionChoice {
                                value: val.to_owned(),
                                name: name.to_owned(),
                                description,
                            })
                        })
                        .collect();
                }
            } else if category == "speed"
                || id == "fast-mode"
                || id == "speed"
                || id == "service_tier"
            {
                out.speed_config_id = Some(id.to_owned());
                out.current_speed = item["currentValue"].as_str().map(ToOwned::to_owned);
                if let Some(options) = item["options"].as_array() {
                    out.speeds = options
                        .iter()
                        .filter_map(|opt| {
                            let val = opt["value"].as_str()?;
                            let name = opt["name"].as_str().unwrap_or(val);
                            let description = opt["description"]
                                .as_str()
                                .filter(|s| !s.is_empty())
                                .map(ToOwned::to_owned);
                            Some(ConfigOptionChoice {
                                value: val.to_owned(),
                                name: name.to_owned(),
                                description,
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
                        speed: None,
                        id: id.to_owned(),
                        name: name.to_owned(),
                    })
                })
                .collect();
        }
    }
    // pi-acp exposes thinking levels again as legacy modes, not permissions.
    if provider != Some(Provider::Pi) && out.modes.is_empty() && out.current_mode_id.is_none() {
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
    if payload.get("availableCommands").is_some() {
        out.available_commands = parse_slash_commands(&payload["availableCommands"]);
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

fn merge_catalog(
    base: &SessionCatalog,
    mut incoming: SessionCatalog,
    full_config_options: bool,
) -> SessionCatalog {
    let replaces_model_effort = full_config_options && incoming.current_model_id.is_some();
    if incoming.model_config_id.is_none() {
        incoming.model_config_id.clone_from(&base.model_config_id);
    }
    if incoming.current_model_id.is_none() {
        incoming.current_model_id.clone_from(&base.current_model_id);
    }
    if incoming.models.is_empty() {
        incoming.models.clone_from(&base.models);
    }
    if !replaces_model_effort {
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
        if incoming.speed_config_id.is_none() {
            incoming.speed_config_id.clone_from(&base.speed_config_id);
        }
        if incoming.current_speed.is_none() {
            incoming.current_speed.clone_from(&base.current_speed);
        }
        if incoming.speeds.is_empty() {
            incoming.speeds.clone_from(&base.speeds);
        }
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
    if incoming.available_commands.is_empty() {
        incoming
            .available_commands
            .clone_from(&base.available_commands);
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
        if catalog.current_model_id.is_some() || catalog.current_speed.is_some() {
            v.speed.clone_from(&catalog.current_speed);
        }
        if let Some(mode_id) = &catalog.current_mode_id {
            v.mode_id = Some(mode_id.clone());
        }
        if !v.has_available_commands
            && !catalog.available_commands.is_empty()
            && v.available_commands.is_empty()
        {
            v.available_commands.clone_from(&catalog.available_commands);
        }
        if catalog.current_model_id.is_some()
            || !catalog.models.is_empty()
            || !catalog.thought_levels.is_empty()
            || !catalog.speeds.is_empty()
            || !catalog.modes.is_empty()
            || !catalog.available_commands.is_empty()
        {
            let mut confirmed = catalog.clone();
            if v.has_available_commands {
                confirmed
                    .available_commands
                    .clone_from(&v.available_commands);
            }
            v.catalog = Some(confirmed);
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
    fn malformed_snapshots_are_not_deletions_and_locations_are_one_based() {
        let content = parse_tool_content_array(&[
            json!({"type":"diff","oldText":"keep"}),
            json!({"type":"diff","oldText":"keep","newText":null}),
            json!({"type":"diff","oldText":"was","newText":""}),
        ]);
        assert_eq!(content.diffs.len(), 1);
        assert_eq!(content.diffs[0].old_text.as_deref(), Some("was"));
        let locations = parse_locations(&json!({"locations":[
            {"path":"first.swift","line":1},
            {"path":"second.swift","line":2,"endLine":3},
            {"path":"zero.swift","line":0},
            {"path":"big.swift","line":4294967296_u64}
        ]}));
        assert_eq!(
            locations,
            [
                "first.swift:1",
                "second.swift:2-3",
                "zero.swift",
                "big.swift"
            ]
        );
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
    fn handles_message_ids_late_thoughts_media_questions_and_history_isolation() {
        let frames: Vec<String> = vec![
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"user_message_chunk","messageId":"u1","content":{"type":"text","text":"你好，"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"user_message_chunk","messageId":"u1","content":{"type":"text","text":"请看图"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"user_message_chunk","messageId":"u1","content":{"type":"resource_link","name":"diagram.png","uri":"file:///tmp/diagram.png"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"tool_call","toolCallId":"qa1","title":"提问确认","status":"in_progress","rawInput":{"questions":[{"question":"选择方案？","options":["方案 A","方案 B"]}]}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"tool_call_update","toolCallId":"qa1","status":"completed","rawOutput":"Duration: 2s\nA1: 方案 A"}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","messageId":"m1","content":{"type":"text","text":"第一段"}}}}).to_string(),
            // First late thought arrives after prose already started: must not split m1 prose!
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"迟到的思考"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","messageId":"m1","content":{"type":"text","text":"继续。"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","messageId":"m2","content":{"type":"text","text":"独立第二条"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"image","mimeType":"image/png","data":"aGVsbG8="}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"session_info_update","title":"动态标题"}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"/compact","description":"压缩上下文"}]}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"s1","update":{"sessionUpdate":"config_option_update","configOption":{"id":"mode","category":"mode","currentValue":"plan","options":[{"value":"plan","name":"Plan"}]}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/request_permission","id":9,"params":{"sessionId":"s1","toolCall":{"title":"选择格式","rawInput":{"method":"select"}},"options":[{"optionId":"0","name":"JSON","kind":"allow_once"}]}}).to_string(),
        ];

        let live = replay_frames("s1", &frames, false);
        assert_eq!(live.session_title.as_deref(), Some("动态标题"));
        assert_eq!(live.available_commands.len(), 1);
        assert_eq!(live.available_commands[0].name, "compact");
        assert_eq!(live.mode_id.as_deref(), Some("plan"));
        assert!(live.decision.is_some());

        assert!(matches!(
            &live.blocks[0],
            Output::Prompt { text, files, local_paths, .. } if local_paths.is_empty() && text == "你好，请看图" && files == &["diagram.png"]
        ));
        assert!(matches!(
            &live.blocks[1],
            Output::QuestionSummary { items, status: ToolStatus::Completed, .. }
            if items.len() == 1 && items[0].answer.as_deref() == Some("方案 A")
        ));
        assert!(matches!(&live.blocks[2], Output::Thought { text } if text == "迟到的思考"));
        assert!(matches!(&live.blocks[3], Output::Text { text } if text == "第一段继续。"));
        assert!(matches!(&live.blocks[4], Output::Text { text } if text == "独立第二条"));
        assert!(matches!(
            &live.blocks[5],
            Output::Media { payload } if payload.kind == MediaKind::Image && payload.data_base64.as_deref() == Some("aGVsbG8=")
        ));

        // History replay must not restore approval buttons or overwrite mode/commands
        let hist = replay_frames("s1", &frames, true);
        assert!(hist.decision.is_none());
        assert!(hist.mode_id.is_none());
        assert!(hist.available_commands.is_empty());

        let diag = redact_diagnostic("error token=secret123 sk-abcdef123456").unwrap();
        assert!(!diag.contains("secret123") && !diag.contains("sk-abcdef"));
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

    #[test]
    fn merge_catalog_clears_thought_levels_on_full_switch_to_effortless_model() {
        let base = parse_session_catalog(&json!({
            "configOptions": [
                {
                    "id": "model",
                    "category": "model",
                    "currentValue": "gemini-4-neon",
                    "options": [
                        {"value": "gemini-4-neon", "name": "Gemini Neon"},
                        {"value": "gemini-pro-orchestrator-neon", "name": "Orchestrator (Neon)"}
                    ]
                },
                {
                    "id": "thought_level",
                    "category": "thought_level",
                    "currentValue": "high",
                    "options": [
                        {"value": "low", "name": "Low"},
                        {"value": "high", "name": "High"}
                    ]
                }
            ]
        }));
        let switched = parse_session_catalog(&json!({
            "configOptions": [
                {
                    "id": "model",
                    "category": "model",
                    "currentValue": "gemini-pro-orchestrator-neon",
                    "options": [
                        {"value": "gemini-4-neon", "name": "Gemini Neon"},
                        {"value": "gemini-pro-orchestrator-neon", "name": "Orchestrator (Neon)"}
                    ]
                }
            ]
        }));
        let merged = merge_catalog(&base, switched, true);
        assert_eq!(
            merged.current_model_id.as_deref(),
            Some("gemini-pro-orchestrator-neon")
        );
        assert_eq!(merged.thought_config_id, None);
        assert_eq!(merged.current_thought_level, None);
        assert!(merged.thought_levels.is_empty());

        // A single-option mode update must keep the existing model and thought levels.
        let mode_only = parse_session_catalog(&json!({
            "configOptions": [
                {
                    "id": "mode",
                    "category": "mode",
                    "currentValue": "plan",
                    "options": [{"value": "plan", "name": "Plan"}]
                }
            ]
        }));
        let merged_mode = merge_catalog(&base, mode_only, false);
        assert_eq!(
            merged_mode.current_model_id.as_deref(),
            Some("gemini-4-neon")
        );
        assert_eq!(merged_mode.current_thought_level.as_deref(), Some("high"));
        assert_eq!(merged_mode.thought_levels.len(), 2);
        assert_eq!(merged_mode.current_mode_id.as_deref(), Some("plan"));
    }

    #[test]
    fn detects_archive_protocol_from_initialize() {
        assert_eq!(
            parse_archive_protocol(&json!({
                "agentCapabilities": {"sessionCapabilities": {"archive": {}, "list": {}}}
            })),
            ArchiveProtocol::Standard
        );
        assert_eq!(
            parse_archive_protocol(&json!({
                "_meta": {"jetbrains": {"air": {"capabilities": ["sessionIndex", "sessionArchive"]}}}
            })),
            ArchiveProtocol::SessionIndex
        );
        assert_eq!(
            parse_archive_protocol(&json!({
                "agentCapabilities": {"sessionCapabilities": {"list": {}}}
            })),
            ArchiveProtocol::None
        );
    }

    #[test]
    fn probe_endpoint_distinguishes_ready_login_and_handshake_errors() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        std::fs::create_dir_all(&root).unwrap();
        let agy = root.join("agy");
        let script = r#"#!/bin/sh
cd "$(dirname "$0")"
while IFS= read -r line; do
    id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
    case "$line" in
    *initialize*)
        if [ -f fail_init ]; then exit 1; fi
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentInfo":{"name":"Antigravity ACP Server","version":"1.6.2"},"agentCapabilities":{"loadSession":true,"promptCapabilities":{"image":true,"audio":true,"embeddedContext":true},"sessionCapabilities":{"list":{},"close":{},"fork":{}}}}}' ;;
    *session/new*)
        if [ -f need_login ]; then
            echo '{"jsonrpc":"2.0","id":'"$id"',"error":{"code":-32000,"message":"Authentication required"}}'
        else
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"probe-1"}}'
        fi ;;
    *session/close*)
        touch closed
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
    esac
done
"#;
        std::fs::write(&agy, script).unwrap();
        std::fs::set_permissions(&agy, std::fs::Permissions::from_mode(0o700)).unwrap();

        let missing = crate::Engine::new(
            Some(root.join("missing").to_string_lossy().into_owned()),
            Provider::Antigravity,
        );
        assert_eq!(
            missing.probe_endpoint().health,
            EndpointHealth::HandshakeFailed
        );

        let engine = crate::Engine::new(
            Some(agy.to_string_lossy().into_owned()),
            Provider::Antigravity,
        );
        let ready = engine.probe_endpoint();
        assert_eq!(ready.health, EndpointHealth::Ready);
        assert_eq!(ready.agent_version.as_deref(), Some("1.6.2"));
        assert!(ready.capabilities.contains(&"会话续接".to_owned()));
        assert!(ready.capabilities.contains(&"Chrome 协同".to_owned()));
        assert!(root.join("closed").exists());

        std::fs::write(root.join("need_login"), "").unwrap();
        let unauth = engine.probe_endpoint();
        assert_eq!(unauth.health, EndpointHealth::NeedsLogin);
        assert!(unauth.detail.as_deref().unwrap_or("").contains("agy"));

        std::fs::write(root.join("fail_init"), "").unwrap();
        let broken = engine.probe_endpoint();
        assert_eq!(broken.health, EndpointHealth::HandshakeFailed);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn probe_endpoint_separates_handshake_and_readiness_timeouts() {
        use std::os::unix::fs::PermissionsExt;
        assert!(PROBE_INIT_TIMEOUT >= Duration::from_secs(10));
        assert!(PROBE_READY_TIMEOUT >= Duration::from_secs(20));

        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        std::fs::create_dir_all(&root).unwrap();
        let agy = root.join("agy");
        let script = r#"#!/bin/sh
cd "$(dirname "$0")"
while IFS= read -r line; do
    id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
    case "$line" in
    *initialize*)
        if [ -f hang_init ]; then sleep 3; fi
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentInfo":{"name":"Antigravity ACP Server","version":"1.6.2"},"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
    *session/new*)
        if [ -f slow_ready ]; then sleep 0.7; fi
        if [ -f hang_ready ]; then sleep 3; fi
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"probe-1"}}' ;;
    esac
done
"#;
        std::fs::write(&agy, script).unwrap();
        std::fs::set_permissions(&agy, std::fs::Permissions::from_mode(0o700)).unwrap();
        let program = Program::from_path(Provider::Antigravity, agy).unwrap();

        // Warm up the freshly created script once so macOS first-exec scanning
        // does not skew the sub-second timeout assertions below.
        let warmup =
            probe_endpoint_with_timeouts(&program, Duration::from_secs(5), Duration::from_secs(5))
                .await;
        assert_eq!(warmup.health, EndpointHealth::Ready, "{warmup:?}");

        // Slow readiness beyond init_timeout still succeeds within ready_timeout.
        std::fs::write(root.join("slow_ready"), "").unwrap();
        let ready = probe_endpoint_with_timeouts(
            &program,
            Duration::from_millis(500),
            Duration::from_secs(3),
        )
        .await;
        assert_eq!(ready.health, EndpointHealth::Ready, "{ready:?}");
        assert_eq!(ready.agent_version.as_deref(), Some("1.6.2"));
        let _ = std::fs::remove_file(root.join("slow_ready"));

        // Readiness timeout preserves handshake metadata and reports a distinct message.
        std::fs::write(root.join("hang_ready"), "").unwrap();
        let ready_timeout = probe_endpoint_with_timeouts(
            &program,
            Duration::from_secs(2),
            Duration::from_millis(250),
        )
        .await;
        assert_eq!(
            ready_timeout.health,
            EndpointHealth::HandshakeFailed,
            "{ready_timeout:?}"
        );
        assert_eq!(
            ready_timeout.agent_name.as_deref(),
            Some("Antigravity ACP Server")
        );
        assert_eq!(ready_timeout.agent_version.as_deref(), Some("1.6.2"));
        assert!(ready_timeout.capabilities.contains(&"会话续接".to_owned()));
        assert_eq!(
            ready_timeout.detail.as_deref(),
            Some("ACP 握手已完成，但登录与会话就绪探测超时。")
        );
        let _ = std::fs::remove_file(root.join("hang_ready"));

        // Initialize timeout reports handshake timeout without metadata.
        std::fs::write(root.join("hang_init"), "").unwrap();
        let init_timeout = probe_endpoint_with_timeouts(
            &program,
            Duration::from_millis(250),
            Duration::from_secs(2),
        )
        .await;
        assert_eq!(
            init_timeout.health,
            EndpointHealth::HandshakeFailed,
            "{init_timeout:?}"
        );
        assert_eq!(init_timeout.agent_name, None);
        assert_eq!(init_timeout.detail.as_deref(), Some("ACP 握手探测超时。"));

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn antigravity_symlink_cwd_resolves_listed_session_and_keeps_warm_link() {
        use std::os::unix::fs::{PermissionsExt, symlink};
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let real_dir = root.join("real_proj");
        let sym_dir = root.join("sym_proj");
        std::fs::create_dir_all(&real_dir).unwrap();
        symlink(&real_dir, &sym_dir).unwrap();
        let canon_real = real_dir.canonicalize().unwrap();
        let agy = root.join("agy");
        let script = format!(
            r#"#!/bin/sh
cd "$(dirname "$0")"
echo "$$" >> pids
while IFS= read -r line; do
    id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
    case "$line" in
    *initialize*)
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"protocolVersion":1,"agentCapabilities":{{"loadSession":true,"sessionCapabilities":{{"list":{{}},"close":{{}}}}}}}}}}' ;;
    *session/list*)
        case "$line" in
        *"{canon}"*)
            echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessions":[{{"sessionId":"sym-1","cwd":"{canon}","title":"symlinked"}}]}}}}' ;;
        *)
            echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessions":[]}}}}' ;;
        esac ;;
    *session/load*)
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessionId":"sym-1","configOptions":[{{"id":"model","category":"model","currentValue":"gemini-4-neon","options":[{{"value":"gemini-4-neon","name":"Gemini Neon"}}]}},{{"id":"thought_level","category":"thought_level","currentValue":"high","options":[{{"value":"high","name":"High"}}]}},{{"id":"mode","category":"mode","currentValue":"default","options":[{{"value":"default","name":"Default"}}]}}]}}}}' ;;
    *session/prompt*)
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"sym-1","update":{{"sessionUpdate":"agent_message_chunk","content":{{"text":"pong"}}}}}}}}'
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"stopReason":"end_turn"}}}}' ;;
    *session/close*)
        touch session_closed
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{}}}}' ;;
    esac
done
"#,
            canon = canon_real.display()
        );
        std::fs::write(&agy, script).unwrap();
        std::fs::set_permissions(&agy, std::fs::Permissions::from_mode(0o700)).unwrap();

        let engine = crate::Engine::new(
            Some(agy.to_string_lossy().into_owned()),
            Provider::Antigravity,
        );
        let target = NativeSession {
            session_id: "sym-1".into(),
            cwd: sym_dir.to_string_lossy().into_owned(),
        };
        assert_eq!(
            engine.submit(
                "chat-sym".into(),
                Some(sym_dir.to_string_lossy().into_owned()),
                "turn 1".into(),
                vec![],
                Some(target.clone()),
                vec![],
                None,
            ),
            None
        );
        let mut first_view = None;
        for _ in 0..300 {
            if let Some(v) = engine.take_update("chat-sym".into())
                && !v.running
            {
                first_view = Some(v);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let v1 = first_view.expect("turn 1 finished");
        assert!(v1.submitted);
        assert!(engine.has_warm_link("chat-sym".into()));

        // Second turn reuses the warm process without spawning a new PID or losing thought_level.
        assert_eq!(
            engine.submit(
                "chat-sym".into(),
                Some(sym_dir.to_string_lossy().into_owned()),
                "turn 2".into(),
                vec![],
                Some(target),
                vec![],
                None,
            ),
            None
        );
        let mut second_view = None;
        for _ in 0..300 {
            if let Some(v) = engine.take_update("chat-sym".into())
                && !v.running
            {
                second_view = Some(v);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let v2 = second_view.expect("turn 2 finished");
        assert_eq!(v2.thought_level.as_deref(), Some("high"));
        let pids = std::fs::read_to_string(root.join("pids")).unwrap();
        assert_eq!(pids.lines().count(), 1, "expected warm link PID reuse");

        // Manual release closes the warm link and invokes session/close cleanly.
        engine.release_session("chat-sym".into());
        for _ in 0..200 {
            if !engine.has_warm_link("chat-sym".into()) {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(!engine.has_warm_link("chat-sym".into()));
        assert!(root.join("session_closed").exists());

        engine.shutdown();
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn probe_session_catalog_tolerates_unconfirmed_restricted_model() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        std::fs::create_dir_all(&root).unwrap();
        let agy = root.join("agy");
        let script = r#"#!/bin/sh
model="gemini-4-hydrogen"
config_json() {
    if [ "$model" = "gemini-4-carbon" ]; then
        printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gemini-4-hydrogen","name":"Gemini Hydrogen"},{"value":"gemini-4-neon","name":"Gemini Neon"},{"value":"gemini-4-carbon","name":"Gemini Carbon"}]},{"id":"thought_level","category":"thought_level","currentValue":"medium","options":[{"value":"low","name":"Low"},{"value":"medium","name":"Medium"}]}]' "$model"
    else
        printf '[{"id":"model","category":"model","currentValue":"%s","options":[{"value":"gemini-4-hydrogen","name":"Gemini Hydrogen"},{"value":"gemini-4-neon","name":"Gemini Neon"},{"value":"gemini-4-carbon","name":"Gemini Carbon"}]},{"id":"thought_level","category":"thought_level","currentValue":"high","options":[{"value":"low","name":"Low"},{"value":"high","name":"High"}]}]' "$model"
    fi
}
while IFS= read -r line; do
    id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
    case "$line" in
    *initialize*)
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}' ;;
    *session/new*)
        echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"p-1","configOptions":'"$(config_json)"'}}' ;;
    *session/set_config_option*)
        val=$(printf '%s' "$line" | sed -E 's/.*"value":"([^"]+)".*/\1/')
        if [ "$val" = "gemini-4-neon" ]; then
            # Simulate restricted model ignored or rejected by CLI
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"configOptions":'"$(config_json)"'}}'
        else
            model="$val"
            echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"configOptions":'"$(config_json)"'}}'
        fi ;;
    esac
done
"#;
        std::fs::write(&agy, script).unwrap();
        std::fs::set_permissions(&agy, std::fs::Permissions::from_mode(0o700)).unwrap();

        let engine = crate::Engine::new(
            Some(agy.to_string_lossy().into_owned()),
            Provider::Antigravity,
        );
        let catalog = engine.discover_catalog().expect("catalog still loads");
        assert_eq!(catalog.models.len(), 3);
        assert_eq!(catalog.models[0].id, "gemini-4-hydrogen");
        assert_eq!(catalog.models[0].effort.as_ref().unwrap().levels.len(), 2);
        // Restricted model was unconfirmed so effort stays None, without breaking Carbon!
        assert!(catalog.models[1].effort.is_none());
        assert_eq!(catalog.models[2].id, "gemini-4-carbon");
        assert_eq!(
            catalog.models[2]
                .effort
                .as_ref()
                .unwrap()
                .current
                .as_deref(),
            Some("medium")
        );

        engine.shutdown();
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn duplicate_tool_call_id_permissions_track_step_progress_without_deduping() {
        let state = Shared::default();
        let mut turn = Turn::new(0);
        let p1 = Permission::parse(
            &json!("req-1"),
            &json!({
                "toolCall": {"toolCallId": "tc-page", "title": "sololab-browser: new_page https://secret.example"},
                "options": [{"optionId": "once-1", "name": "Allow once", "kind": "allow_once"}]
            }),
            1,
        )
        .unwrap();
        let p2 = Permission::parse(
            &json!("req-2"),
            &json!({
                "toolCall": {"toolCallId": "tc-page", "title": "sololab-browser: new_page https://secret.example"},
                "reason": "Connect to browser target",
                "options": [{"optionId": "once-2", "name": "Allow target", "kind": "allow_once"}]
            }),
            2,
        )
        .unwrap();

        turn.enqueue_permission(&state, p1);
        {
            let guard = state.lock().unwrap();
            let d = guard.view.decision.as_ref().unwrap();
            assert_eq!(d.step_index, 1);
            assert_eq!(d.batch_total, 1);
            assert_eq!(d.detail.as_deref(), Some("sololab-browser: new_page"));
        }

        // Second pipelined request updates active card badge to 1/2
        turn.enqueue_permission(&state, p2);
        {
            let guard = state.lock().unwrap();
            let d = guard.view.decision.as_ref().unwrap();
            assert_eq!(d.token, 1);
            assert_eq!(d.step_index, 1);
            assert_eq!(d.batch_total, 2);
        }

        // Simulate answering req-1: req-2 becomes active at 2/2
        turn.permissions.pop_front();
        turn.approval_batch_completed += 1;
        turn.refresh_front_decision();
        let next = turn.permissions.front().map(|p| p.decision.clone());
        update(&state, |v| v.decision = next);
        {
            let guard = state.lock().unwrap();
            let d = guard.view.decision.as_ref().unwrap();
            assert_eq!(d.token, 2);
            assert_eq!(d.step_index, 2);
            assert_eq!(d.batch_total, 2);
            assert_eq!(d.detail.as_deref(), Some("Connect to browser target"));
        }

        // Sequential third request for the same toolCallId after queue drained still reports 3/3
        turn.permissions.clear();
        turn.approval_batch_completed = 0;
        let p3 = Permission::parse(
            &json!("req-3"),
            &json!({
                "toolCall": {"toolCallId": "tc-page", "title": "sololab-browser: new_page"},
                "options": [{"optionId": "once-3", "name": "Finish", "kind": "allow_once"}]
            }),
            3,
        )
        .unwrap();
        turn.enqueue_permission(&state, p3);
        {
            let guard = state.lock().unwrap();
            let d = guard.view.decision.as_ref().unwrap();
            assert_eq!(d.step_index, 3);
            assert_eq!(d.batch_total, 3);
        }
    }

    #[test]
    fn slash_commands_parse_input_hints_and_explicit_empty_updates_mark_presence() {
        let state = Shared::default();
        let mut turn = Turn::new(0);
        turn.apply(
            &state,
            &json!({
                "sessionUpdate": "available_commands_update",
                "availableCommands": [
                    {
                        "name": "/plan",
                        "description": "Plan before coding",
                        "input": { "hint": "<feature goal>" }
                    },
                    {
                        "name": "grill-me",
                        "description": "Clarify design decisions",
                        "inputHint": "<topic>"
                    }
                ]
            }),
        );
        {
            let guard = state.lock().unwrap();
            assert!(guard.view.has_available_commands);
            assert_eq!(guard.view.available_commands.len(), 2);
            assert_eq!(guard.view.available_commands[0].name, "plan");
            assert_eq!(
                guard.view.available_commands[0].input_hint,
                "<feature goal>"
            );
            assert_eq!(guard.view.available_commands[1].name, "grill-me");
            assert_eq!(guard.view.available_commands[1].input_hint, "<topic>");
        }

        // Missing and malformed fields must not revoke an advertised command.
        for event in [
            json!({"sessionUpdate": "available_commands_update"}),
            json!({"sessionUpdate": "available_commands_update", "availableCommands": null}),
        ] {
            turn.apply(&state, &event);
            assert_eq!(state.lock().unwrap().view.available_commands.len(), 2);
        }

        // Explicit empty availableCommands list clears commands and keeps has_available_commands = true
        turn.apply(
            &state,
            &json!({
                "sessionUpdate": "available_commands_update",
                "availableCommands": []
            }),
        );
        {
            let guard = state.lock().unwrap();
            assert!(guard.view.has_available_commands);
            assert!(guard.view.available_commands.is_empty());
        }
    }

    #[test]
    fn subagent_updates_child_steps_cursors_and_blank_page_flag() {
        let frames: Vec<String> = vec![
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"user_message_chunk","messageId":"u1","content":{"type":"text","text":"turn 1"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"agent_message_chunk","messageId":"a1","content":{"type":"text","text":"reply 1"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"cursor_update","cursorId":"after:t1","capabilities":{"fork":{}},"anchor":{"type":"agent_message","messageId":"a1","position":"after"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"user_message_chunk","messageId":"u2","content":{"type":"text","text":"turn 2"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"cursor_update","cursorId":"before:t2","capabilities":{"fork":{},"rewind":{}},"anchor":{"type":"user_message","messageId":"u2","position":"before"}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"subagent_update","sessionId":"child-a","title":"Explorer","description":"Codebase Researcher","state":{"state":"working"},"capabilities":{"cancel":{}}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"session_message","messageId":"sm-1","senderSessionId":"root-1","recipientSessionId":"child-a","content":[{"type":"text","text":"Find ACP subagent entrypoints"}]}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"child-a","update":{"sessionUpdate":"tool_call","toolCallId":"ct-1","title":"Search session.rs","kind":"search","status":"completed"}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"child-a","update":{"sessionUpdate":"agent_message_chunk","messageId":"cm-1","content":{"type":"text","text":"Found StandardSubagentEventRouter."}}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"tool_call","toolCallId":"wait-1","title":"Wait for agent activity","kind":"other","status":"in_progress","content":[{"type":"session","sessionId":"child-a"}]}}}).to_string(),
            json!({"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"root-1","update":{"sessionUpdate":"tool_call","toolCallId":"br-1","title":"sololab-browser: take_snapshot","status":"completed","rawOutput":{"url":"about:blank"}}}}).to_string(),
        ];

        let live = replay_frames("root-1", &frames, false);
        assert!(live.can_fork);
        assert!(live.browser_blank_page);
        assert!(matches!(
            &live.blocks[0],
            Output::Prompt { cursor: Some(cur), .. }
                if cur.rewind_cursor_id.is_none() && cur.fork_cursor_id.as_deref() == Some("after:t1")
        ));
        assert!(matches!(
            &live.blocks[2],
            Output::Prompt { cursor: Some(cur), .. }
                if cur.rewind_cursor_id.as_deref() == Some("before:t2")
                && cur.fork_cursor_id.as_deref() == Some("before:t2")
        ));
        let sub_block = live
            .blocks
            .iter()
            .find_map(|b| match b {
                Output::Tool {
                    subagent: Some(sub),
                    ..
                } => Some(sub),
                _ => None,
            })
            .expect("subagent snapshot block");
        assert_eq!(sub_block.session_id, "child-a");
        assert_eq!(sub_block.title, "Explorer");
        assert_eq!(sub_block.role.as_deref(), Some("Codebase Researcher"));
        assert_eq!(sub_block.status, ToolStatus::InProgress);
        assert!(sub_block.can_cancel);
        assert_eq!(sub_block.current_step.as_deref(), Some("Search session.rs"));
        assert_eq!(
            sub_block.summary.as_deref(),
            Some("Found StandardSubagentEventRouter.")
        );
        // `type: "session"` tool content must not emit unsupported-content noise
        let wait_detail = live
            .blocks
            .iter()
            .find_map(|b| match b {
                Output::Tool { id, detail, .. } if id == "wait-1" => Some(detail.as_str()),
                _ => None,
            })
            .unwrap();
        assert!(wait_detail.is_empty());

        // History replay must strip live cancelability and blank-page flags
        let hist = replay_frames("root-1", &frames, true);
        assert!(!hist.browser_blank_page);
        let hist_sub = hist
            .blocks
            .iter()
            .find_map(|b| match b {
                Output::Tool {
                    subagent: Some(sub),
                    ..
                } => Some(sub),
                _ => None,
            })
            .unwrap();
        assert!(!hist_sub.can_cancel);
        assert_eq!(hist_sub.status, ToolStatus::Completed);
    }

    #[test]
    fn codex_single_subagent_cancel_background_task_stop_rewind_and_fork() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let proj = root.join("proj");
        std::fs::create_dir_all(&proj).unwrap();
        let canon = proj.canonicalize().unwrap();
        let codex = root.join("codex-acp");
        let script = format!(
            r#"#!/bin/sh
cd "$(dirname "$0")"
prompt_req=""
while IFS= read -r line; do
    id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
    case "$line" in
    *initialize*)
        printf '%s\n' "$line" >> init_caps.log
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"protocolVersion":1,"agentInfo":{{"name":"@agentclientprotocol/codex-acp","version":"2.16.1"}},"agentCapabilities":{{"loadSession":true,"sessionCapabilities":{{"list":{{}},"close":{{}},"fork":{{}}}}}},"_meta":{{"sessionRead":{{"supported":true}},"steering":{{"supported":true}}}}}}}}' ;;
    *session/list*)
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessions":[{{"sessionId":"cx-1","cwd":"{canon}","title":"Codex Main"}}]}}}}' ;;
    *session/new*)
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessionId":"cx-1"}}}}' ;;
    *session/load*)
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessionId":"cx-1"}}}}' ;;
    *session/prompt*)
        prompt_req="$id"
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"cursor_update","cursorId":"before:t2","capabilities":{{"fork":{{}},"rewind":{{}}}},"anchor":{{"position":"before"}}}}}}}}'
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"subagent_update","sessionId":"sub-stuck","title":"Worker-1","description":"Tester","state":{{"state":"working"}},"capabilities":{{"cancel":{{}}}}}}}}}}'
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"async_task_spawned","asyncTaskId":"task-bg-1","name":"npm run watch","canStop":true,"processId":4242}}}}}}' ;;
    *session/cancel*)
        printf '%s\n' "$line" >> cancel.log
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"subagent_update","sessionId":"sub-stuck","state":{{"state":"idle","stopReason":"cancelled"}},"capabilities":{{"cancel":null}}}}}}}}'
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"agent_message_chunk","content":{{"type":"text","text":"Main session continued after child cancel."}}}}}}}}'
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"cursor_update","cursorId":"after:t2","capabilities":{{"fork":{{}}}},"anchor":{{"position":"after"}}}}}}}}'
        echo '{{"jsonrpc":"2.0","id":'"$prompt_req"',"result":{{"stopReason":"end_turn"}}}}' ;;
    *_session/async_task/stop*)
        printf '%s\n' "$line" >> task_stop.log
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"stopped":true}}}}' ;;
    *session/rewind*)
        printf '%s\n' "$line" >> rewind.log
        echo '{{"jsonrpc":"2.0","method":"session/update","params":{{"sessionId":"cx-1","update":{{"sessionUpdate":"session_rewound","cursorId":"before:t2"}}}}}}'
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{}}}}' ;;
    *session/fork*)
        printf '%s\n' "$line" >> fork.log
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{"sessionId":"cx-fork-2"}}}}' ;;
    *session/close*)
        printf '%s\n' "$line" >> close.log
        echo '{{"jsonrpc":"2.0","id":'"$id"',"result":{{}}}}' ;;
    esac
done
"#,
            canon = canon.display()
        );
        std::fs::write(&codex, script).unwrap();
        std::fs::set_permissions(&codex, std::fs::Permissions::from_mode(0o700)).unwrap();

        let engine =
            crate::Engine::new(Some(codex.to_string_lossy().into_owned()), Provider::Codex);
        assert_eq!(
            engine.submit(
                "chat-cx".into(),
                Some(canon.to_string_lossy().into_owned()),
                "run parallel workers".into(),
                vec![],
                None,
                vec![],
                None,
            ),
            None
        );

        let mut saw_running_subagent = false;
        for _ in 0..300 {
            if let Some(v) = engine.take_update("chat-cx".into())
                && v.blocks.iter().any(|b| {
                    matches!(
                        b,
                        Output::Tool {
                            subagent: Some(sub),
                            ..
                        } if sub.session_id == "sub-stuck" && sub.can_cancel
                    )
                })
            {
                saw_running_subagent = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(saw_running_subagent);
        assert_eq!(engine.active_background_tasks("chat-cx".into()).len(), 1);

        // Cancel ONLY the child subagent without aborting the root turn
        assert!(engine.cancel_subagent("chat-cx".into(), "sub-stuck".into()));
        let mut final_view = None;
        for _ in 0..300 {
            if let Some(v) = engine.take_update("chat-cx".into())
                && !v.running
            {
                final_view = Some(v);
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let done = final_view.expect("root turn completed normally");
        assert!(done.blocks.iter().any(|b| {
            matches!(b, Output::Text { text } if text.contains("Main session continued"))
        }));
        assert!(done.blocks.iter().any(|b| {
            matches!(
                b,
                Output::Tool {
                    status: ToolStatus::Interrupted,
                    subagent: Some(sub),
                    ..
                } if sub.session_id == "sub-stuck" && !sub.can_cancel
            )
        }));
        assert_eq!(
            done.turn_cursor
                .as_ref()
                .and_then(|c| c.rewind_cursor_id.as_deref()),
            Some("before:t2")
        );
        assert_eq!(
            done.turn_cursor
                .as_ref()
                .and_then(|c| c.fork_cursor_id.as_deref()),
            Some("after:t2")
        );
        let cancel_log = std::fs::read_to_string(root.join("cancel.log")).unwrap();
        assert!(cancel_log.contains("\"sub-stuck\"") && !cancel_log.contains("\"cx-1\""));

        // Stop background task over warm link via ACP protocol
        assert!(engine.has_warm_link("chat-cx".into()));
        assert!(engine.stop_background_task("chat-cx".into(), "task-bg-1".into()));
        assert!(engine.active_background_tasks("chat-cx".into()).is_empty());

        // Rewind over warm link without spawning a cold process
        let native = NativeSession {
            session_id: "cx-1".into(),
            cwd: canon.to_string_lossy().into_owned(),
        };
        engine
            .rewind_session("chat-cx".into(), native.clone(), "before:t2".into())
            .expect("warm rewind succeeds");
        let rewind_log = std::fs::read_to_string(root.join("rewind.log")).unwrap();
        assert!(rewind_log.contains("\"before:t2\""));

        // Fork session at cursor and verify temporary fork link closes `cx-fork-2`
        let forked = engine
            .fork_session(native, Some("after:t2".into()))
            .expect("fork succeeds");
        assert_eq!(forked.native.session_id, "cx-fork-2");
        let fork_log = std::fs::read_to_string(root.join("fork.log")).unwrap();
        assert!(fork_log.contains("\"after:t2\""));
        let close_log = std::fs::read_to_string(root.join("close.log")).unwrap();
        assert!(close_log.contains("\"cx-fork-2\""));
        let init_caps = std::fs::read_to_string(root.join("init_caps.log")).unwrap();
        assert!(init_caps.contains("\"subagents\":{}") && init_caps.contains("\"cursors\":{}"));

        engine.shutdown();
        let _ = std::fs::remove_dir_all(&root);
    }
}

#[cfg(test)]
mod pi_tests;

#[cfg(all(test, unix))]
mod pi_acceptance;
