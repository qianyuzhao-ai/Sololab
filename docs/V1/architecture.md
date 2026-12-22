# Sololab 技术架构方案（Swift UI + Rust Core）

> **核心策略**：**Swift（SwiftUI + AppKit）专注 macOS 原生外观、材质、排版与 120fps 物理交互动效**；**Rust 负责 ACP 协议引擎、本地 CLI 子进程托管、多 Agent 并发状态机、持久化存储与工作区索引**。

---

## 1. 为什么选择 Swift + Rust 混合架构

| 维度 | Swift 层（`Sololab-Swift` 仓库：macOS Native Shell） | Rust 层（`Sololab-Rust` 仓库：`sololab-core` 业务内核） |
| --- | --- | --- |
| **核心职责** | 窗口、材质、排版、动效、设计系统门禁、IME 与交互态 | ACP JSON-RPC、会话独占进程、事件合批、权限状态机、SQLite/FTS5、文件与 Git 索引 |
| **核心优势** | 原生 120Hz ProMotion、AppKit 精准控制（红绿灯/材质/NSTextView）、零 WebView 内存负担 | 极低内存与零 GC 抖动、Tokio 高并发异步 I/O、安全可靠的进程/管道生命周期控制、天然可复用与可测试 |
| **演进红利** | 独立仓库极速编译（增量 1–2s），长期专注打磨 UI/UX 与设计系统，不被底层协议细节与 Cargo 构建污染 | 核心能力与 UI 物理隔离、完全解耦，未来可扩展出 CLI、Raycast/MCP 桥接或跨端复用 |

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
        Coalescer["Event Coalescer\n~16ms Delta Batching"]
        Storage["Persistence Layer\nSQLite (rusqlite) + FTS5 Search"]
        Workspace["Workspace Intelligence\nignore Walker / notify FSEvents / Git Status & Diff"]
    end

    subgraph Local["Local Environment"]
        CLIs["ACP entry points: agy acp · codex-acp · grok agent stdio · pi-acp"]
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
    pub async fn list_agent_profiles(&self) -> Vec<AgentProfile>;
    pub async fn upsert_agent_profile(&self, profile: AgentProfile) -> Result<(), CoreError>;
    pub async fn probe_agent_cli(&self, profile_id: String) -> CliHealthReport;

    // 工作区与会话
    pub async fn list_workspaces(&self) -> Vec<WorkspaceSummary>;
    pub async fn create_session(&self, workspace_id: String, agent_id: String) -> Result<SessionSnapshot, CoreError>;
    pub async fn read_local_history(&self, session_id: String) -> Result<SessionDetail, CoreError>;
    pub async fn reconnect_session(&self, session_id: String) -> Result<SessionSnapshot, CoreError>;
    pub async fn close_session(&self, session_id: String) -> Result<(), CoreError>;
    pub fn subscribe(&self, session_id: String, sink: Box<dyn EventSink>) -> Result<Subscription, CoreError>;

    // ACP 对话交互
    pub async fn send_prompt(&self, input: PromptRequest) -> Result<TurnHandle, CoreError>;
    pub async fn cancel_turn(&self, session_id: String) -> Result<(), CoreError>;
    pub async fn resolve_permission(&self, token: String, option_id: String) -> Result<(), CoreError>;

    // 检索与 @ 上下文补全
    pub async fn search_sessions(&self, query: String, limit: u32) -> Vec<SearchHit>;
    pub async fn fuzzy_find_files(&self, workspace_id: String, query: String, limit: u32) -> Vec<FileCandidate>;
}
```

> Phase 0 的 PreviewMockEngine 与 Phase 1 的 RustCoreEngineClient 遵循同一份[引擎契约](engine-contract.md)。通过相同场景测试验证两者行为。

---

## 4. Rust 核心子系统设计

### 4.1 ACP 协议与本地 CLI 进程运行时 (`sololab-acp`)

1. **NDJSON JSON-RPC 2.0 双向信道**
   - initialize 后协商版本、认证与能力。新建走 session/new，续接按能力走 session/load。session/prompt 期间可交错收到更新和反向请求。正常结束以 prompt 响应为准，停止时才发送 session/cancel。
   - 严格区分 stdout（协议帧）与 stderr（诊断日志），stderr 写入固定容量环形缓冲区，支持 UI 侧查看脱敏后的近期故障上下文。

2. **macOS 登录 Shell 环境变量解析**
   - 从 Finder / Dock 启动的 macOS App 不具备终端里的 `PATH`（常缺失 `/opt/homebrew/bin`、`~/.nvm`、`~/.local/bin`、`~/.cargo/bin`）。
   - 异步限时探测登录 Shell 的 PATH，允许手动指定四组程序路径。只缓存必要路径，不保存完整环境快照。

3. **每个活跃会话独占一个 ACP 入口进程**
   - 每个活跃子进程通过 `pre_exec` 创建独立进程组（`setpgid(0, 0)`）。
   - 停止先取消当前轮次、回复所有未决审批并等待原 prompt 终态。超时后只对本会话进程组升级信号，具体见[生命周期](engine-contract.md)。
   - 正常退出时显式异步关闭并回收；Drop 仅作兜底。共享服务不属于清理范围。

4. **权限审批状态机**
   - 按连接和原始 JSON-RPC ID 关联待办，独立等待用户选择，持续读取其他消息。
   - 按[四家权限契约](acp-compatibility.md)动态返回 selected 或 cancelled。禁止固定三按钮和客户端自动记忆授权。

### 4.2 高频流式背压与事件合批 (`EventCoalescer`)

- 本地 CLI（尤其是 fast model 或批量 tool output）可能以每秒数千次小 chunk 推送 `session/update`。
- Rust 侧维护每会话独立的聚合器：
  - 将 16ms 窗口内连续的 `message_delta` 合并为一条字符串增量、`thought_delta` 合并为一条增量。
  - 状态跃迁事件（`tool_started`、`permission_requested`、`turn_completed`）**立即刷新**不等待窗口。
- 全局调度器统一向 Swift 投递。限制待处理批次和字节数，积压时合并增量或用包含待办的最新快照重同步，不丢终态。16ms 是内容合批目标，120Hz 显示每帧约 8.33ms，两项分别测量。

### 4.3 持久化存储 (`sololab-storage`)

- 使用 **SQLite（`rusqlite` + WAL 模式）** 存储在 `~/Library/Application Support/Sololab/sololab.db`：
  - `workspaces`：项目路径、展示名、上次打开时间、偏好设置。
  - `agent_profiles`：四家配置、可执行文件路径、非敏感参数与 Keychain 引用。
  - `sessions`：本地 ID、工作区与配置、可选 ACP 会话 ID、检查点、草稿和统计。
  - `messages` 与 `tool_calls`：可见消息、Agent 提供的思考摘要、脱敏工具记录和 Diff 摘要。回放与本地历史按[引擎契约](engine-contract.md)对齐。
  - `cli_session_links`：按[外部历史命令](engine-contract.md)关联 CLI 配置、历史存储范围、原生 ID、ACP ID、原目录与本地会话。列表按需查询，只有已保存到 Sololab 的正文进入全文索引。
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

## 6. 仓库组织结构（双仓库拓扑）

项目采用**双仓库物理拆分**组织：macOS 原生界面与设计系统独立维护在 `Sololab-Swift`，Rust 核心运行时独立维护在 `Sololab-Rust`（不再在 `Sololab-Swift` 内嵌套 `core/` 目录）。

### 6.1 `Sololab-Swift`（当前仓库：macOS 前端与设计系统）

```text
Sololab-Swift/
├── .claude/
│   └── settings.json                        # 编辑后自动触发设计系统校验的 Agent Hook
├── .github/workflows/
│   └── ds-validate.yml                      # CI 设计系统静态校验门禁
├── AGENTS.md                                # Agent 编码规范与设计系统强制约束
├── DESIGN.md                                # 设计系统唯一事实源（YAML 令牌定义 + 语义规范）
├── ds-baseline.json                         # 设计系统静态校验违规基线
├── docs/                                    # 产品规格、技术架构、ACP 调研与路线图
│   ├── README.md
│   └── V1/                                  # V1 各专项文档与 CLI 协议合成样本（fixtures/）
├── app/                                     # macOS 原生 SwiftPM 工程（Swift 6.0 / macOS 27）
│   ├── Package.swift
│   ├── README.md
│   ├── Sources/
│   │   ├── SololabApp.swift                 # 应用入口，组装 WorkbenchStore 与引擎客户端
│   │   ├── DesignSystem/                    # Agent 友好设计系统与规范总览
│   │   │   ├── DesignTokens.generated.swift # 由 DESIGN.md 自动生成的 DS.* 强类型令牌
│   │   │   ├── ComponentMeta.swift          # 组件元数据契约（用途、限额、允许修饰符）
│   │   │   ├── Components/                  # 可复用基础组件及配套 *.meta.swift 契约
│   │   │   │                                # (ActionButton / AgentBadge / ContextPill /
│   │   │   │                                #  IconButton / SearchField / SettingRow / SidebarRow)
│   │   │   ├── DesignLab.swift              # 设计系统规范总览面板（⇧⌘D / 侧栏底部入口）
│   │   │   └── KitchenSink/                 # 规范总览 7 大检视分区（色彩/排版/形状/动效/组件/极限态/组合）
│   │   ├── EngineBridge/                    # CoreEngineClient 协议、PreviewMockEngine 与 Samples（Phase 1 对接 UniFFI）
│   │   ├── Store/                           # @Observable @MainActor 工作台与会话状态（WorkbenchStore / Conversation）
│   │   ├── Window/                          # 窗口外壳、单行顶栏、侧栏拖拽调宽手柄与全局快捷键（Workbench）
│   │   └── Features/
│   │       ├── Sidebar/                     # 可折叠染色项目卡片、置顶区、无分组聊天与右键菜单（Sidebar / SidebarContextMenu）
│   │       ├── FocusSession/                # Focus 单会话阅读画布、内联时间线与审批卡（ConversationView / BlockView）
│   │       ├── Composer/                    # 雕塑感悬浮输入框与 IME 安全 NSTextView（Composer / Editor）
│   │       └── AgentRegistry/               # 四家 CLI Agent 选择器（AgentPicker）
│   └── Tests/
│       └── SololabTests/                    # Mock 引擎与工作台状态单元测试（MockTests / WorkbenchStoreTests）
└── scripts/
    ├── ds-theme.swift                       # 解析 DESIGN.md 生成 DesignTokens.generated.swift
    ├── ds-validate.swift                    # 设计系统静态校验器（拦截硬编码样式、组件越界与违规修饰符）
    └── run-app.sh                           # 本地编译、临时签名并启动 app/.build/Sololab.app
```

> **后续演进目录说明**：`⌘K` 全库检索面板（`Features/CommandPalette/`）将在 Phase 2 随 FTS5 索引接入落地；通用搜索框控件已沉淀至 `DesignSystem/Components/SearchField.swift`。

### 6.2 `Sololab-Rust`（独立内核仓库：Rust 业务引擎与 ACP 运行时）

```text
Sololab-Rust/
├── Cargo.toml                               # Rust Workspace
├── crates/
│   ├── sololab-acp/                         # ACP JSON-RPC 协议与会话独占子进程管理
│   ├── sololab-storage/                     # SQLite + FTS5 持久化与外部 CLI 历史链接
│   ├── sololab-workspace/                   # 文件索引（ignore）、FSEvents（notify）与 Git 感知
│   ├── sololab-core/                        # 统一业务编排引擎与事件合批器
│   └── sololab-ffi/                         # UniFFI 绑定导出层
└── scripts/                                 # 产出 SololabCore.xcframework 与 Swift 强类型绑定供 Sololab-Swift 接入
```

---

## 7. 构建、校验与双仓库协作策略

为了确保前端 UI/UX 打磨**彻底免受 Rust 编译拖累**，同时保证多 Agent 协作时的视觉与契约一致性：

1. **双仓解耦构建**：
   - **前端独立精雕模式（`Sololab-Swift` 默认）**：纯 SwiftPM 编译（增量 1–2 秒），依托同构 `PreviewMockEngine` 与内置规范总览（`DesignLab`）快速迭代界面与交互。
   - **跨仓全栈联调模式（Phase 1 起）**：`Sololab-Rust` 编译导出 `SololabCore.xcframework` 及 UniFFI Swift 绑定，`Sololab-Swift` 在 `EngineBridge/` 层直接链接预编译产物并实现 `CoreEngineClient`。
2. **自动化门禁与测试分层**：
   - **`Sololab-Swift` 设计系统门禁**：每次修改 `DESIGN.md` 后执行 `swift scripts/ds-theme.swift` 重新生成令牌；每次修改 Swift UI 代码后强制通过 `swift scripts/ds-validate.swift`（CI 与本地 Agent Hook 双重守护，零硬编码漂移）。
   - **`Sololab-Swift` 状态与视觉测试**：`swift test --package-path app` 覆盖工作台状态归约与模拟流，配合 Light / Dark 双模式视觉验收。
   - **`Sololab-Rust` 内核测试**：`cargo test` 覆盖 ACP JSON-RPC 协议帧、断包/粘包、取消超时、权限挂起、SQLite 迁移与 FTS5 检索。
