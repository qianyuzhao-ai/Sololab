//! The only application engine. Swift owns editor state and renders turn snapshots.
mod browser;
pub use browser::{BrowserFailure, BrowserStatus};
mod history;
pub use history::*;
mod prompt;
mod session;
pub use session::pi::PiAttachmentReview;
mod usage;
pub use usage::*;
mod workspace;
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex},
};
use tokio::{runtime::Runtime, sync::mpsc, task::JoinHandle};
pub use workspace::*;

uniffi::setup_scaffolding!();

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum ToolKind {
    Read,
    Edit,
    Execute,
    Search,
    Mcp,
    #[default]
    #[serde(other)]
    Other,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum ToolStatus {
    #[default]
    Pending,
    InProgress,
    Completed,
    Failed,
    Interrupted,
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct FileDiff {
    pub path: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub old_text: Option<String>,
    pub new_text: String,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum MediaKind {
    Image,
    Audio,
    Resource,
    ResourceLink,
    #[default]
    #[serde(other)]
    Unsupported,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct MediaPayload {
    #[serde(default)]
    pub kind: MediaKind,
    #[serde(default)]
    pub mime_type: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub name: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub uri: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub data_base64: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub text_preview: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub byte_size: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct QuestionPromptItem {
    pub question: String,
    #[serde(default)]
    #[uniffi(default = [])]
    pub options: Vec<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub answer: Option<String>,
    #[serde(default)]
    #[uniffi(default = false)]
    pub multi_select: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct SlashCommandItem {
    pub name: String,
    #[serde(default)]
    #[uniffi(default = "")]
    pub description: String,
    #[serde(default)]
    #[uniffi(default = "")]
    pub input_hint: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub source: Option<String>,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum PlanStatus {
    #[default]
    Pending,
    InProgress,
    Completed,
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct PlanEntry {
    pub content: String,
    #[serde(default)]
    pub status: PlanStatus,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum DecisionCategory {
    #[default]
    Permission,
    ExtensionQuestion,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum DecisionOutcomeState {
    #[default]
    Selected,
    Cancelled,
    Expired,
    Failed,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct DecisionChoice {
    pub option_id: String,
    pub label: String,
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub scope_label: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub scope_target: Option<String>,
    #[serde(default)]
    #[uniffi(default = false)]
    pub modifies_persistent_rules: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct UninjectedSteer {
    #[serde(default)]
    #[uniffi(default = false)]
    pub retry_when_idle: bool,
    pub text: String,
    #[serde(default)]
    #[uniffi(default = [])]
    pub files: Vec<String>,
}

#[derive(
    Default, Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize,
)]
pub struct PromptCursor {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub pi_replay_digest: Option<String>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    #[uniffi(default = false)]
    pub pi_compacted: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    #[uniffi(default = false)]
    pub pi_local_command: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub rewind_cursor_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub fork_cursor_id: Option<String>,
}

impl PromptCursor {
    pub fn is_empty(&self) -> bool {
        self.rewind_cursor_id.is_none()
            && self.fork_cursor_id.is_none()
            && self.pi_replay_digest.is_none()
            && !self.pi_compacted
            && !self.pi_local_command
    }
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct SubagentSnapshot {
    pub session_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub parent_session_id: Option<String>,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub role: Option<String>,
    #[serde(default)]
    pub status: ToolStatus,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub current_step: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[uniffi(default = [])]
    pub recent_steps: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub summary: Option<String>,
    #[serde(skip)]
    #[uniffi(default = false)]
    pub can_cancel: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct AcpBackgroundTask {
    pub task_id: String,
    pub session_id: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub tool_call_id: Option<String>,
    pub command: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub pid: Option<u32>,
    #[serde(default)]
    #[uniffi(default = true)]
    pub can_stop: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ForkedSession {
    pub native: NativeSession,
    pub catalog: Option<SessionCatalog>,
}

#[derive(
    Clone, Copy, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize,
)]
pub struct ContextUsage {
    pub used: u64,
    pub size: u64,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
#[serde(rename_all = "snake_case")]
pub enum EndpointHealth {
    #[default]
    MissingBinary,
    HandshakeFailed,
    NeedsLogin,
    Ready,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct EndpointProbe {
    pub health: EndpointHealth,
    #[serde(default)]
    #[uniffi(default = None)]
    pub executable_path: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub agent_name: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub agent_version: Option<String>,
    #[serde(default)]
    #[uniffi(default = [])]
    pub capabilities: Vec<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub detail: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum, serde::Serialize, serde::Deserialize)]
#[expect(
    clippy::large_enum_variant,
    reason = "UniFFI exports Tool fields directly. Boxing its subagent would change the shared Swift interface."
)]
pub enum Output {
    Prompt {
        text: String,
        files: Vec<String>,
        // Only the local composer supplies paths. ACP replay labels are display-only.
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        #[uniffi(default = [])]
        local_paths: Vec<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        #[uniffi(default = None)]
        cursor: Option<PromptCursor>,
    },
    Thought {
        text: String,
    },
    Plan {
        #[serde(default)]
        #[uniffi(default = None)]
        plan_id: Option<String>,
        #[serde(default)]
        #[uniffi(default = None)]
        markdown: Option<String>,
        #[serde(default)]
        #[uniffi(default = [])]
        entries: Vec<PlanEntry>,
    },
    Media {
        payload: MediaPayload,
    },
    QuestionSummary {
        #[serde(default)]
        #[uniffi(default = "")]
        id: String,
        title: String,
        #[serde(default)]
        status: ToolStatus,
        #[serde(default)]
        #[uniffi(default = [])]
        items: Vec<QuestionPromptItem>,
    },
    Code {
        language: String,
        source: String,
    },
    Text {
        text: String,
    },
    Tool {
        #[serde(default)]
        #[uniffi(default = "")]
        id: String,
        #[serde(default)]
        kind: ToolKind,
        title: String,
        #[serde(default)]
        status: ToolStatus,
        #[serde(default)]
        #[uniffi(default = [])]
        locations: Vec<String>,
        #[serde(default)]
        #[uniffi(default = [])]
        diffs: Vec<FileDiff>,
        #[serde(default)]
        #[uniffi(default = None)]
        terminal_output: Option<String>,
        #[serde(default)]
        #[uniffi(default = [])]
        media: Vec<MediaPayload>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        #[uniffi(default = None)]
        subagent: Option<SubagentSnapshot>,
        #[serde(skip)]
        #[uniffi(default = None)]
        raw_input_json: Option<String>,
        #[serde(skip)]
        #[uniffi(default = None)]
        raw_output_json: Option<String>,
        #[serde(skip)]
        #[uniffi(default = None)]
        browser_failure: Option<BrowserFailure>,
        // Raw tool arguments and output are for live display only.
        #[serde(skip)]
        #[uniffi(default = "")]
        detail: String,
    },
    DecisionRecord {
        #[serde(default)]
        category: DecisionCategory,
        title: String,
        #[serde(default)]
        #[uniffi(default = None)]
        choice: Option<String>,
        #[serde(default)]
        outcome: DecisionOutcomeState,
    },
    Note {
        text: String,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Decision {
    pub token: u64,
    pub category: DecisionCategory,
    pub title: String,
    pub tool_kind: ToolKind,
    #[uniffi(default = None)]
    pub tool_call_id: Option<String>,
    #[uniffi(default = 1)]
    pub step_index: u32,
    #[uniffi(default = 1)]
    pub batch_total: u32,
    pub detail: Option<String>,
    pub diffs: Vec<FileDiff>,
    pub choices: Vec<String>,
    pub options: Vec<DecisionChoice>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct ModelEffort {
    pub current: Option<String>,
    pub levels: Vec<ConfigOptionChoice>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct ModelOption {
    pub id: String,
    pub name: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub effort: Option<ModelEffort>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub speed: Option<ModelEffort>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct ConfigOptionChoice {
    pub value: String,
    pub name: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub description: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize)]
pub struct ModeOption {
    pub id: String,
    pub name: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub description: Option<String>,
}

#[derive(
    Default, Clone, Debug, PartialEq, Eq, uniffi::Record, serde::Serialize, serde::Deserialize,
)]
pub struct SessionCatalog {
    pub model_config_id: Option<String>,
    pub current_model_id: Option<String>,
    pub models: Vec<ModelOption>,
    pub thought_config_id: Option<String>,
    pub current_thought_level: Option<String>,
    pub thought_levels: Vec<ConfigOptionChoice>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub speed_config_id: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub current_speed: Option<String>,
    #[serde(default)]
    #[uniffi(default = [])]
    pub speeds: Vec<ConfigOptionChoice>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub mode_config_id: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub current_mode_id: Option<String>,
    #[serde(default)]
    #[uniffi(default = [])]
    pub modes: Vec<ModeOption>,
    #[serde(default)]
    #[uniffi(default = [])]
    pub available_commands: Vec<SlashCommandItem>,
}

#[derive(Default, Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TurnConfig {
    pub model_config_id: Option<String>,
    pub model_id: Option<String>,
    pub thought_config_id: Option<String>,
    pub thought_level: Option<String>,
    #[uniffi(default = None)]
    pub speed_config_id: Option<String>,
    #[uniffi(default = None)]
    pub speed: Option<String>,
    #[uniffi(default = None)]
    pub mode_config_id: Option<String>,
    #[uniffi(default = None)]
    pub mode_id: Option<String>,
}

#[derive(Default, Clone, uniffi::Record)]
pub struct TurnView {
    pub native: Option<NativeSession>,
    pub replay: Option<Vec<Output>>,
    pub running: bool,
    pub submitted: bool,
    pub session_in_use: bool,
    pub reply_completed_at: Option<f64>,
    pub model: Option<String>,
    pub model_id: Option<String>,
    pub thought_level: Option<String>,
    #[uniffi(default = None)]
    pub speed: Option<String>,
    pub mode_id: Option<String>,
    pub catalog: Option<SessionCatalog>,
    pub context_usage: Option<ContextUsage>,
    pub turn_usage: Option<TurnUsage>,
    pub session_title: Option<String>,
    #[uniffi(default = None)]
    pub pi_environment: Option<String>,
    #[uniffi(default = [])]
    pub pi_notices: Vec<String>,
    #[uniffi(default = false)]
    pub pi_compacted: bool,
    #[uniffi(default = false)]
    pub pi_branch_changed: bool,
    pub available_commands: Vec<SlashCommandItem>,
    pub has_available_commands: bool,
    #[uniffi(default = false)]
    pub can_steer: bool,
    #[uniffi(default = false)]
    pub can_fork: bool,
    #[uniffi(default = None)]
    pub turn_cursor: Option<PromptCursor>,
    #[uniffi(default = [])]
    pub background_tasks: Vec<AcpBackgroundTask>,
    #[uniffi(default = false)]
    pub browser_blank_page: bool,
    #[uniffi(default = [])]
    pub uninjected_steers: Vec<UninjectedSteer>,
    pub diagnostic: Option<String>,
    pub blocks: Vec<Output>,
    pub decision: Option<Decision>,
}

#[uniffi::export]
pub fn replay_acp_frames(session_id: String, lines: Vec<String>, as_history: bool) -> TurnView {
    session::replay_frames(&session_id, &lines, as_history)
}

#[derive(Default)]
struct State {
    view: TurnView,
    session_cost: Option<UsageCost>,
    dirty: bool,
    cancel_requested: bool,
    warm_link: bool,
    can_steer: bool,
    can_fork: bool,
    bound: Option<NativeSession>,
}

type Shared = Arc<Mutex<State>>;

fn update(state: &Shared, change: impl FnOnce(&mut TurnView)) {
    let mut state = state.lock().unwrap();
    change(&mut state.view);
    state.dirty = true;
}

enum Command {
    Send(
        Option<String>,
        Option<Arc<browser::Grant>>,
        String,
        Vec<String>,
        Option<NativeSession>,
        Vec<Output>,
        Option<Box<TurnConfig>>,
    ),
    Answer(u64, String),
    Steer(String, Vec<String>),
    CancelSubagent(String),
    StopBackgroundTask(String, tokio::sync::oneshot::Sender<bool>),
    Rewind(
        String,
        tokio::sync::oneshot::Sender<Result<(), HistoryError>>,
    ),
    Cancel,
    Release,
}

struct Session {
    browser: Option<Arc<browser::Grant>>,
    commands: mpsc::Sender<Command>,
    state: Shared,
    worker: JoinHandle<()>,
}

#[derive(
    Default, Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, serde::Serialize, serde::Deserialize,
)]
pub enum Provider {
    #[default]
    Antigravity,
    Codex,
    Grok,
    Pi,
}

impl Provider {
    fn binary(self) -> &'static str {
        match self {
            Self::Antigravity => "agy",
            Self::Codex => "codex-acp",
            Self::Grok => "grok",
            Self::Pi => "pi-acp",
        }
    }

    fn storage_key(self, id: &str) -> String {
        format!("{}:{id}", self.binary())
    }
}

#[derive(Clone)]
struct Program {
    path: PathBuf,
    provider: Provider,
}

impl Program {
    fn from_path(provider: Provider, path: PathBuf) -> Result<Self, String> {
        if !path.is_absolute() {
            return Err("请指定 ACP 入口的绝对路径。".into());
        }
        if provider == Provider::Codex && path.file_name().is_some_and(|name| name == "codex") {
            return Err("Codex 需要 codex-acp 适配器，不能直接启动 codex。请在仓库根目录运行 ./scripts/install-codex-acp.sh 安装受管适配器。".into());
        }
        if provider == Provider::Pi
            && (path.file_name().is_some_and(|name| name == "pi")
                || prompt::find_binary("pi").is_some_and(|pi| {
                    pi.canonicalize()
                        .is_ok_and(|target| path.canonicalize().ok() == Some(target))
                }))
        {
            return Err(
                "Pi 需要 pi-acp 适配器，请运行 ./scripts/install-pi-acp.sh，不能直接选择 pi。"
                    .into(),
            );
        }
        Ok(Self { path, provider })
    }

    fn cwd(&self, path: &std::path::Path) -> Result<PathBuf, String> {
        match self.provider {
            Provider::Codex | Provider::Grok | Provider::Pi => path
                .canonicalize()
                .map_err(|e| format!("无法访问会话目录：{e}")),
            Provider::Antigravity => {
                if !path.is_dir() {
                    return Err(format!("无法访问会话目录：{}", path.display()));
                }
                Ok(path.to_owned())
            }
        }
    }
}

#[derive(uniffi::Object)]
pub struct Engine {
    sessions: Mutex<HashMap<String, Session>>,
    closing: Mutex<Vec<JoinHandle<()>>>,
    catalog: session::Catalog,
    runtime: Runtime,
    program: Result<Program, String>,
}

#[uniffi::export]
impl Engine {
    #[uniffi::constructor]
    pub fn new(executable: Option<String>, provider: Provider) -> Self {
        let binary = provider.binary();
        let program = executable
            .map(PathBuf::from)
            .or_else(|| prompt::find_binary(binary))
            .ok_or_else(|| match provider {
                Provider::Codex => "未找到 codex-acp 适配器，请在仓库根目录运行 ./scripts/install-codex-acp.sh 安装受管适配器，或在设置中指定路径。".into(),
                Provider::Pi => "未找到 pi-acp，请在仓库根目录运行 ./scripts/install-pi-acp.sh 或指定适配器路径。".into(),
                _ => format!("未找到 {binary}，请在设置中指定 ACP 入口。"),
            })
            .and_then(|path| Program::from_path(provider, path));
        Self {
            sessions: Mutex::default(),
            closing: Mutex::default(),
            catalog: session::Catalog::default(),
            runtime: tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
                .unwrap(),
            program,
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn submit(
        &self,
        id: String,
        directory: Option<String>,
        text: String,
        files: Vec<String>,
        native: Option<NativeSession>,
        cached: Vec<Output>,
        config: Option<TurnConfig>,
    ) -> Option<String> {
        let exe = match &self.program {
            Ok(program) => program,
            Err(error) => return Some(error.clone()),
        };
        if text.trim().is_empty() && files.is_empty() {
            return Some("请输入消息或添加附件。".into());
        }
        if let (Some(dir), Some(target)) = (&directory, &native)
            && !history::same_dir(dir, &target.cwd)
        {
            return Some("原会话目录已改变，已阻止发送。".into());
        }
        let mut sessions = self.sessions.lock().unwrap();
        let session = sessions
            .entry(id)
            .or_insert_with(|| self.start_session(exe));
        let mut state = session.state.lock().unwrap();
        if state.view.running {
            return Some("当前会话正在运行。".into());
        }
        if session.browser.is_some()
            && let Some(bound) = &state.bound
            && !native.as_ref().is_some_and(|n| {
                n.session_id == bound.session_id && history::same_dir(&n.cwd, &bound.cwd)
            })
        {
            return Some("浏览器授权仅适用于原会话和目录。".into());
        }
        if session
            .commands
            .try_send(Command::Send(
                directory,
                session.browser.clone(),
                text,
                files,
                native,
                cached,
                config.map(Box::new),
            ))
            .is_err()
        {
            return Some("当前会话已断开，请新建聊天。".into());
        }
        state.cancel_requested = false;
        // A reused warm link needs its last confirmed config IDs on the next turn.
        let catalog = if matches!(exe.provider, Provider::Antigravity | Provider::Codex)
            || (exe.provider == Provider::Pi && state.warm_link)
        {
            state.view.catalog.take()
        } else {
            None
        };
        let can_steer = state.can_steer;
        let can_fork = state.can_fork;
        let background_tasks = std::mem::take(&mut state.view.background_tasks);
        state.view = TurnView {
            running: true,
            catalog,
            can_steer,
            can_fork,
            background_tasks,
            ..Default::default()
        };
        state.dirty = true;
        None
    }

    /// At most one pending snapshot, regardless of how many chunks arrived.
    pub fn take_update(&self, id: String) -> Option<TurnView> {
        let sessions = self.sessions.lock().unwrap();
        let mut state = sessions.get(&id)?.state.lock().unwrap();
        if !std::mem::take(&mut state.dirty) {
            return None;
        }
        let replay = state.view.replay.take();
        let pi_environment = state.view.pi_environment.take();
        let uninjected_steers = std::mem::take(&mut state.view.uninjected_steers);
        Some(TurnView {
            replay,
            pi_environment,
            uninjected_steers,
            ..state.view.clone()
        })
    }

    pub fn can_steer(&self, id: String) -> bool {
        self.sessions.lock().unwrap().get(&id).is_some_and(|s| {
            let state = s.state.lock().unwrap();
            state.view.running && !state.cancel_requested && state.can_steer
        })
    }

    pub fn steer(&self, id: String, text: String, files: Vec<String>) -> bool {
        if text.trim().is_empty() && files.is_empty() {
            return false;
        }
        let sessions = self.sessions.lock().unwrap();
        let Some(s) = sessions.get(&id) else {
            return false;
        };
        let state = s.state.lock().unwrap();
        if !state.view.running || state.cancel_requested || !state.can_steer {
            return false;
        }
        // Pair with the receiver closing the steering window under the same lock.
        s.commands.try_send(Command::Steer(text, files)).is_ok()
    }

    pub fn cancel_subagent(&self, id: String, child_session_id: String) -> bool {
        let child = child_session_id.trim();
        if child.is_empty() {
            return false;
        }
        let sessions = self.sessions.lock().unwrap();
        let Some(s) = sessions.get(&id) else {
            return false;
        };
        let state = s.state.lock().unwrap();
        if !state.view.running || state.cancel_requested {
            return false;
        }
        drop(state);
        s.commands
            .try_send(Command::CancelSubagent(child.to_owned()))
            .is_ok()
    }

    pub fn active_background_tasks(&self, id: String) -> Vec<AcpBackgroundTask> {
        self.sessions
            .lock()
            .unwrap()
            .get(&id)
            .map(|s| s.state.lock().unwrap().view.background_tasks.clone())
            .unwrap_or_default()
    }

    pub fn stop_background_task(&self, id: String, task_id: String) -> bool {
        let trimmed = task_id.trim();
        if trimmed.is_empty() {
            return false;
        }
        let sender = {
            let sessions = self.sessions.lock().unwrap();
            let Some(s) = sessions.get(&id) else {
                return false;
            };
            let state = s.state.lock().unwrap();
            if !state.view.running && !state.warm_link {
                return false;
            }
            s.commands.clone()
        };
        let (tx, rx) = tokio::sync::oneshot::channel();
        if sender
            .try_send(Command::StopBackgroundTask(trimmed.to_owned(), tx))
            .is_err()
        {
            return false;
        }
        self.runtime.block_on(async {
            tokio::time::timeout(std::time::Duration::from_secs(5), rx)
                .await
                .ok()
                .and_then(std::result::Result::ok)
                .unwrap_or(false)
        })
    }

    pub fn cancel(&self, id: String) {
        if let Some(s) = self.sessions.lock().unwrap().get(&id) {
            let mut state = s.state.lock().unwrap();
            if state.view.running && !state.cancel_requested {
                state.cancel_requested = s.commands.try_send(Command::Cancel).is_ok();
            }
        }
    }

    // Keep the legacy display-label entry point for existing clients. The
    // native UI submits the exact option ID and the token captured by its card.
    pub fn answer(&self, id: String, token: u64, choice: String) {
        let option_id = self.sessions.lock().unwrap().get(&id).and_then(|session| {
            let state = session.state.lock().unwrap();
            let decision = state.view.decision.as_ref().filter(|d| d.token == token)?;
            let index = decision.choices.iter().position(|label| label == &choice)?;
            Some(decision.options[index].option_id.clone())
        });
        if let Some(option_id) = option_id {
            self.answer_option(id, token, option_id);
        }
    }

    pub fn answer_option(&self, id: String, token: u64, option_id: String) -> bool {
        let sessions = self.sessions.lock().unwrap();
        let Some(session) = sessions.get(&id) else {
            return false;
        };
        let mut state = session.state.lock().unwrap();
        if state.cancel_requested
            || !state.view.running
            || !state.view.decision.as_ref().is_some_and(|d| {
                d.token == token && d.options.iter().any(|o| o.option_id == option_id)
            })
            || session
                .commands
                .try_send(Command::Answer(token, option_id))
                .is_err()
        {
            return false;
        }
        state.view.decision = None;
        state.dirty = true;
        true
    }

    pub fn close(&self, id: String) {
        if let Some(s) = self.sessions.lock().unwrap().remove(&id) {
            if let Some(grant) = s.browser {
                grant.revoke();
            }
            drop(s.commands);
            let mut closing = self.closing.lock().unwrap();
            closing.retain(|job| !job.is_finished());
            closing.push(s.worker);
        }
    }

    pub fn has_warm_link(&self, id: String) -> bool {
        self.sessions
            .lock()
            .unwrap()
            .get(&id)
            .is_some_and(|s| s.state.lock().unwrap().warm_link)
    }

    pub fn release_session(&self, id: String) {
        if let Some(s) = self.sessions.lock().unwrap().get(&id)
            && !s.state.lock().unwrap().view.running
        {
            let _ = s.commands.try_send(Command::Release);
        }
    }

    pub fn release_idle_sessions(&self) {
        let sessions = self.sessions.lock().unwrap();
        for s in sessions.values() {
            if !s.state.lock().unwrap().view.running {
                let _ = s.commands.try_send(Command::Release);
            }
        }
    }

    pub fn probe_endpoint(&self) -> EndpointProbe {
        match &self.program {
            Err(error) => EndpointProbe {
                health: EndpointHealth::MissingBinary,
                executable_path: None,
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(error.clone()),
            },
            Ok(exe) if exe.provider == Provider::Pi && !exe.path.is_file() => EndpointProbe {
                health: EndpointHealth::MissingBinary,
                executable_path: None,
                agent_name: None,
                agent_version: None,
                capabilities: Vec::new(),
                detail: Some(
                    "未找到 pi-acp，请检查自定义路径或运行 ./scripts/install-pi-acp.sh。".into(),
                ),
            },
            Ok(exe) => self.runtime.block_on(session::probe_endpoint(exe)),
        }
    }

    pub fn shutdown(&self) {
        let mut jobs = std::mem::take(&mut *self.closing.lock().unwrap());
        for (_, s) in self.sessions.lock().unwrap().drain() {
            if let Some(grant) = s.browser {
                grant.revoke();
            }
            drop(s.commands);
            jobs.push(s.worker);
        }
        self.runtime.block_on(async {
            self.catalog.shutdown().await;
            for job in jobs {
                let _ = job.await;
            }
        });
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.shutdown()
    }
}

impl Engine {
    fn start_session(&self, exe: &Program) -> Session {
        let (tx, rx) = mpsc::channel(8);
        let state = Shared::default();
        let worker = self
            .runtime
            .spawn(session::run(exe.clone(), rx, state.clone()));
        Session {
            browser: None,
            commands: tx,
            state,
            worker,
        }
    }
}
