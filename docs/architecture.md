# Sololab 技术架构方案（Swift UI + Rust Core）

> **核心策略**：**Swift（SwiftUI + AppKit）专注 macOS 原生外观、材质、排版与 120fps 物理交互动效**；**Rust 负责 ACP 协议引擎、本地 CLI 子进程托管、多 Agent 并发状态机、持久化存储与工作区索引**。

---

## 1. 为什么选择 Swift + Rust 混合架构

| 维度 | Swift 层（UI / macOS Native Shell） | Rust 层（`sololab-core` 业务内核） |
| --- | --- | --- |
| **核心职责** | 窗口融合壳、材质与色彩、排版、弹簧动效、中文 IME 输入框、快捷键与交互态 | ACP JSON-RPC 2.0 协议、本机 CLI 子进程池、事件流合批、权限状态机、SQLite/FTS5 存储、文件与 Git 索引 |
| **核心优势** | 原生 120Hz ProMotion、AppKit 精准控制（红绿灯/材质/NSTextView）、零 WebView 内存负担 | 极低内存与零 GC 抖动、Tokio 高并发异步 I/O、安全可靠的进程/管道生命周期控制、天然可复用与可测试 |
| **演进红利** | 可以长期独立打磨 UI/UX 与 Design Lab，不被底层协议细节污染 | 核心能力与 UI 完全解耦，未来可扩展出 CLI、Raycast/MCP 桥接或跨端复用 |

---

## 2. 总体分层架构

```mermaid
flowchart TB
    subgraph Swift["macOS App — Swift (SwiftUI + AppKit)"]
        Shell["Window Shell (AppKit NSWindow)\nFramed Canvas / Traffic Lights / Vibrancy"]
        Views["Workbench UI (SwiftUI)\nSidebar / Focus Conversation / Floating Composer"]
        BridgeUI["AppKit Components\nIME-Safe NSTextView / High-Perf Scroll / Shortcuts"]
        Store["Presentation State (@Observable @MainActor)\nPer-Session Isolated View Models"]
    end

    subgraph FFI["Swift ↔ Rust Bridge (UniFFI)"]
        Binding["Generated Type-Safe Swift Bindings\nAsync Commands + Streaming Callback Interface"]
    end

    subgraph Rust["Core Engine — Rust (sololab-core / Tokio)"]
        Facade["WorkbenchEngine Facade\nSession Lifecycle / Command Dispatch"]
        ACP["ACP Protocol Runtime\nJSON-RPC 2.0 NDJSON Codec / Permission State Machine"]
        Proc["Subprocess Manager\nProcess Group (setpgid) / Login Shell PATH / Stderr RingBuffer"]
        Coalescer["Event Coalescer\n~16ms Frame-Aligned Token Batching"]
        Storage["Persistence Layer\nSQLite (rusqlite) + FTS5 Search"]
        Workspace["Workspace Intelligence\nignore Walker / notify FSEvents / Git Status & Diff"]
    end

    subgraph Local["Local Environment"]
        CLIs["Local ACP CLIs\nclaude-code-acp · codex-acp · gemini · opencode · custom"]
        Repo["User Git Repositories & Files"]
    end

    Shell --> Views
    Views --> BridgeUI
    Views --> Store
    Store <--> Binding
    Binding <--> Facade
    Facade --> ACP
    Facade --> Storage
    Facade --> Workspace
    ACP --> Proc
    ACP --> Coalescer
    Coalescer --> Binding
    Proc <-->|stdin/stdout NDJSON| CLIs
    Workspace <--> Repo
```

---

## 3. Swift ↔ Rust 桥接选型：UniFFI（内嵌静态库）

### 推荐方案：`uniffi-rs` 编译为 `SololabCore.xcframework`（或静态库 + Swift Package）

**为什么优先选进程内 UniFFI，而非本地 HTTP/UDS Sidecar Daemon？**

1. **单 Bundle 分发与零运维**：App 启动即用，不需要管理后台 Daemon 端口冲突、Socket 权限、孤儿 Daemon 生命周期或版本错配。
2. **极低延迟与强类型契约**：Rust 的 `enum`、`struct`、`async fn` 与回调接口直接生成强类型 Swift 代码，编译期即可发现前后端契约不一致。
3. **优雅的流式推送**：Swift 侧实现 UniFFI 的 `EventSink`（Callback Interface），Rust 侧的 `Coalescer` 按 ~16ms 节拍直接推送强类型批量事件（`Vec<SessionEventBatch>`），再投递给对应 `AgentSession` 的 `@MainActor`。
4. **保留未来扩展性**：Rust 内部所有业务逻辑都放在纯 Rust 的 `sololab-core` crate 中，FFI 仅是一层薄薄的 `sololab-ffi` 包装；未来如果需要独立 Daemon 或 CLI，直接加一个 `sololab-daemon` crate 复用全部内核即可。

### 契约接口设计示意（概念模型）

```rust
// Rust → Swift 暴露的核心命令面（极简、清晰、面向状态机）
#[uniffi::export(async_runtime = "tokio")]
impl SololabEngine {
    // 生命周期与配置
    pub fn list_agent_profiles(&self) -> Vec<AgentProfile>;
    pub fn upsert_agent_profile(&self, profile: AgentProfile) -> Result<(), CoreError>;
    pub async fn probe_agent_cli(&self, profile_id: String) -> CliHealthReport;

    // 工作区与会话
    pub fn list_workspaces(&self) -> Vec<WorkspaceSummary>;
    pub fn create_session(&self, workspace_id: String, agent_id: String) -> Result<SessionSnapshot, CoreError>;
    pub fn load_session(&self, session_id: String) -> Result<SessionDetail, CoreError>;

    // ACP 对话交互
    pub async fn send_prompt(&self, input: PromptRequest) -> Result<TurnHandle, CoreError>;
    pub async fn cancel_turn(&self, session_id: String) -> Result<(), CoreError>;
    pub async fn resolve_permission(&self, request_id: String, decision: PermissionDecision) -> Result<(), CoreError>;

    // 检索与 @ 上下文补全
    pub fn search_sessions(&self, query: String, limit: u32) -> Vec<SearchHit>;
    pub fn fuzzy_find_files(&self, workspace_id: String, query: String, limit: u32) -> Vec<FileCandidate>;
}
```

> **重要设计**：在 UI/UX 打磨阶段（Phase 0），Swift 侧定义一个同构的 `protocol CoreEngineClient`，先由轻量 `PreviewMockEngine` 实现；待 Phase 1 接通 `sololab-ffi` 时直接无缝切换为 `RustCoreEngineClient`，**UI 代码零重构**。

---

## 4. Rust 核心子系统设计

### 4.1 ACP 协议与本地 CLI 进程运行时 (`sololab-acp`)

1. **NDJSON JSON-RPC 2.0 双向信道**
   - 完整实现 ACP 握手与会话生命周期：`initialize` → `session/new` / `session/load` → `session/prompt` → `session/update`（流式增量）→ `session/request_permission`（反向请求挂起）→ `session/cancel`。
   - 严格区分 stdout（协议帧）与 stderr（诊断日志），stderr 写入固定容量环形缓冲区，支持 UI 侧查看完整故障上下文。

2. **macOS 登录 Shell 环境变量解析**
   - 从 Finder / Dock 启动的 macOS App 不具备终端里的 `PATH`（常缺失 `/opt/homebrew/bin`、`~/.nvm`、`~/.local/bin`、`~/.cargo/bin`）。
   - Rust 引擎初始化时异步执行一次受超时保护的登录 Shell 探测（读取用户默认 Shell 的 `env -0` 并缓存），确保所有本机 CLI 无需用户手填绝对路径即可运行，同时支持在每个 Agent Profile 上覆盖环境变量。

3. **进程池、隔离与安全清理**
   - 每个活跃子进程通过 `pre_exec` 创建独立进程组（`setpgid(0, 0)`）。
   - 取消任务时先发 ACP `session/cancel`，超时（400ms）后向进程组发 `SIGTERM`，再超时发 `SIGKILL`。
   - 应用退出或引擎 Drop 时统一清场，杜绝后台残留子进程。

4. **权限审批状态机**
   - 收到 `session/request_permission` 时在 Rust 侧挂起对应的 `tokio::sync::oneshot::Sender<PermissionDecision>`。
   - 支持会话级白名单策略（`Allow Once` / `Allow Session` / `Deny`），并在取消 turn 时自动安全释放挂起状态。

### 4.2 高频流式背压与帧对齐合批 (`EventCoalescer`)

- 本地 CLI（尤其是 fast model 或批量 tool output）可能以每秒数千次小 chunk 推送 `session/update`。
- Rust 侧维护每会话独立的聚合器：
  - 将 16ms 窗口内连续的 `message_delta` 合并为一条字符串增量、`thought_delta` 合并为一条增量。
  - 状态跃迁事件（`tool_started`、`permission_requested`、`turn_completed`）**立即刷新**不等待窗口。
- 效果：无论后台并发跑几个 CLI，跨越 FFI 进入 Swift `@MainActor` 的频率稳定收敛在 ≤60Hz/120Hz 帧预算内，杜绝主线程卡顿。

### 4.3 持久化存储 (`sololab-storage`)

- 使用 **SQLite（`rusqlite` + WAL 模式）** 存储在 `~/Library/Application Support/Sololab/sololab.db`：
  - `workspaces`：项目路径、展示名、上次打开时间、偏好设置。
  - `agent_profiles`：通用本地 ACP CLI 注册表（命令、参数、环境变量、语义色、启用状态）。
  - `sessions`：会话元数据、置顶状态、关联 Agent、未发送草稿、累计 Token/耗时统计。
  - `messages` & `tool_calls`：完整对话历史、思考链、工具调用输入输出与 Diff 摘要。
  - `messages_fts`（FTS5 虚拟表）：支撑 `⌘K` 毫秒级全库历史检索。

### 4.4 工作区与 Git 感知 (`sololab-workspace`)

- **`@` 上下文文件检索**：基于 Rust `ignore` crate（与 ripgrep 同源，原生遵守 `.gitignore`），毫秒级扫描大型仓库并支持模糊排序。
- **文件变动与 Git 状态**：基于 `notify`（底层对接 macOS FSEvents）监听工作区变化，按需异步读取当前分支与变更摘要，不在 UI 主线程做任何磁盘 I/O。

---

## 5. Swift 原生表现层边界设计

| 组件 | 技术方案 | 关键体验目标 |
| --- | --- | --- |
| **窗口与外框** | AppKit `NSWindow` 定制（`fullSizeContentView` + 自定义红绿灯偏移 + 拖拽区） | 复刻 Arc / Dia 级别的「外框承载内容画布」整体感，无割裂双顶栏 |
| **侧边栏材质** | `NSVisualEffectView`（`.sidebar` / `.underWindowBackground`）叠加微调染色 | 桌面壁纸通透感 + 失焦平滑退暗 |
| **会话渲染** | SwiftUI `LazyVStack` + 增量 Block AST 缓存（已完成块冻结，仅流式尾块重算） | 流式吐字不闪烁、不丢文本选区、120fps 跟手滚动 |
| **多行输入框** | AppKit `NSTextView` 封装（检测 `hasMarkedText()`） | 中文/日文 IME 选词回车零误触、支持粘贴图片与 `@` 浮层补全 |
| **动效体系** | SwiftUI 临界阻尼弹簧 + `matchedGeometryEffect` + `.contentTransition(.numericText())` | 随时可打断、按下即反馈、高频快捷键零动画、兼容 `Reduce Motion` |

---

## 6. 规划后的仓库目录结构（待进入代码实现时搭建）

```text
Sololab-Swift/
├── docs/                          # 设计规范、技术架构与路线图（当前阶段）
├── core/                          # Rust Workspace
│   ├── Cargo.toml
│   └── crates/
│       ├── sololab-acp/           # ACP JSON-RPC 协议与子进程管理
│       ├── sololab-storage/       # SQLite + FTS5 持久化
│       ├── sololab-workspace/     # 文件索引、FSEvents、Git 感知
│       ├── sololab-core/          # 统一业务编排引擎 + Mock 引擎
│       └── sololab-ffi/           # UniFFI 绑定导出层
├── app/                           # macOS 原生 Swift 工程
│   ├── Package.swift / Sololab.xcodeproj
│   └── Sources/
│       ├── DesignSystem/          # 色彩、材质、排版、弹簧动效与 Design Lab
│       ├── EngineBridge/          # CoreEngineClient 协议、Mock 与 UniFFI 适配
│       ├── Store/                 # @Observable 细粒度会话与工作台状态
│       ├── Window/                # AppKit NSWindow / 标题栏 / 快捷键桥接
│       └── Features/
│           ├── Sidebar/           # 侧边栏
│           ├── FocusSession/      # Focus 单会话流、内联工具时间线、权限审批
│           ├── Composer/          # 悬浮输入框 + @上下文补全
│           ├── CommandPalette/    # ⌘K 零延迟命令面板
│           └── AgentRegistry/     # 通用 ACP CLI 注册表设置
└── scripts/
    ├── build-rust-xcframework.sh  # 编译 Rust arm64/universal 库并生成 Swift 绑定
    └── run-app.sh                 # 本地快速构建并启动 Sololab.app
```

---

## 7. 构建与研发提速策略

为了确保在打磨 UI/UX 时**不被 Rust 编译拖慢迭代节奏**：

1. **双模式构建**：
   - **UI 精雕模式（默认）**：仅编译 Swift（增量 1–2 秒），使用同构 Mock 引擎 + Design Lab 快速调整像素与动效。
   - **全栈联调模式**：当 Rust 代码改动时才触发 `build-rust-xcframework.sh`（Cargo 增量编译 + 静态库缓存），Swift 侧直接链接预编译的 `SololabCore.xcframework`。
2. **自动化测试分层**：
   - Rust 层用 `cargo test` 覆盖 ACP JSON-RPC 协议帧、断包/粘包、取消超时、权限挂起、SQLite 迁移与 FTS5 检索（使用模拟 ACP stdio 子进程脚本做端到端测试）。
   - Swift 层聚焦状态归约测试与 Design Lab 视觉截图回归验收（Light / Dark 双模式）。
