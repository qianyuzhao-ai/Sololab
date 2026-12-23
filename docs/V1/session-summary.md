# 会话摘要按钮与浮层方案

**状态**　2026-12-23 Phase 1 已实现。纯本地实时识别与展示方案，不调用任何 AI 模型、零额外 Token 消耗。

Sololab 在主窗口顶栏右上角（紧邻「右侧栏」按钮左侧）提供轻量级 **「摘要」** 入口：无需打断阅读，点击即可在锚定 Popover 中一目了然地查看当前会话的**工作项目与 Git 分支**、**Agent / 模型 / 上下文水位与 Token 消耗**，以及**由本对话命令启动的活跃后台进程**（如 React 项目的 `pnpm dev`），并支持一键强制停止。

---

## 与 ACP 约束的边界

本方案严格遵守 [ACP 连接规则](acp-compatibility.md#连接规则)：

- **纯本地只读识别，零 AI 生成**：摘要浮层不做任何自然语言总结，不向任何模型服务（含第三方 REST API）发起推理请求，也不向 Agent CLI 注入任何隐藏 Prompt 或非 ACP 命令。
- **元数据完全来自既有 ACP 快照与本机状态**：
  - 会话 Agent、模型、推理等级、权限模式、上下文水位（`contextUsage`）与轮次 Token 消耗（`usage`）全部来自 Sololab 已收到的标准 ACP 事件与本地 SQLite 持久化记录；缺失字段按 [输出与界面适配](output-and-ui.md) 显示为 `暂未上报` 或 `—`，禁止推算或伪造。
  - Git 分支仅对当前工作目录做本地只读探测，不读取任何 CLI 私有历史、凭据或配置目录。
  - 后台进程识别仅基于当前登录用户的操作系统进程表（Darwin `libproc` / `sysctl`）与当前会话的 ACP 进程树 / `ToolItem` 执行记录，**严格只操作由本对话启动的业务子进程**，绝不干扰或误杀 ACP 主连接进程及其他会话/外部终端的进程。

---

## 一、显示方式：顶栏按钮状态与 Popover 浮层

### 1.1 顶栏按钮位置与四态规范

替换 [Workbench.swift](../../app/Sources/Window/Workbench.swift) 右上角 `ToolbarItem(placement: .primaryAction)` 中的「摘要」占位按钮，保持与右侧「切换右侧栏」按钮并列，遵循 macOS 27 原生 Toolbar Liquid Glass 样式：

| 状态 | 触发条件 | 图标与视觉反馈 | 交互行为 |
| --- | --- | --- | --- |
| **禁用态（空会话）** | `current.blocks.isEmpty && current.native == nil && !current.running && !current.syncing` | 置灰不可点击（`.disabled(true)`），Tooltip：`摘要（发送消息后可用）` | 点击与快捷键均不触发；若展开期间切到空会话，自动收起 Popover |
| **可点态（常规）** | 会话已有对话块、已关联原生会话，或正在运行 / 同步 | 原生图标 `doc.plaintext`，Tooltip：`会话摘要  ⌥I`（随快捷键设置动态更新） | 单击或按快捷键展开锚定 Popover |
| **激活态（展开中）** | `showingSummary == true` | 图标切换为填充高亮反馈（`doc.plaintext.fill`，由系统激活色 / `DS.Color.accent` 承载） | 再次单击、按 `Esc` 或点击浮层外部区域收起 |
| **动态微提示态** | ① 浮层内正在刷新探测；或 ② 本对话存在存活的后台进程 | ① 刷新时在 Popover 顶栏右侧显示 `.controlSize(.mini)` 加载态；② 存在活跃后台进程时，在按钮图标角标叠加 `6pt` `DS.Color.statusSuccess` 微圆点（不堆砌数字胶囊），Tooltip 追加 `· N 个活跃后台进程` | 提醒用户本对话仍有后台服务在运行，点开即可查看端口或一键停止 |

- **快捷键集成**：在 [ShortcutRegistry.swift](../../app/Sources/Store/ShortcutRegistry.swift) 新增 `ShortcutAction.toggleSessionSummary`（默认 `⌥I`，避开系统保留键及既有 `⌥D`、`⌥A`、`⇧⌥A`、`⌘N`、`⌃⌘S`、`⇧⌘D`），支持在「设置 → 快捷键」中自定义。

### 1.2 Popover 浮层形态与布局骨架

- **呈现方式**：直接挂载于顶栏「摘要」按钮的 `.popover(isPresented: $showingSummary, arrowEdge: .bottom)`，视觉锚点紧贴按钮下方，**完全不挤压 `720pt` 对话阅读画布**，与右侧栏职责解耦。
- **尺寸与滚动约束**：
  - 固定宽度 `summary-popover-width: 368pt`，最大高度 `summary-popover-max-height: 480pt`；
  - 板块 1（工作区与 Git）与板块 2（会话元信息与上下文水位）高度紧凑且固定置顶，仅在后台进程条目较多时对板块 3 做局部滚动，确保核心元信息始终一屏可见。
- **切换会话联动**：`current.id` 切换时，若目标会话非空则平滑刷新浮层快照；若目标为空会话则自动关闭 Popover。

```text
╭────────────────────────────────────────────────────────╮
│ 会话摘要                                         [↻]   │  ← 标题 + 刷新探测（探测中为 mini ProgressView）
├────────────────────────────────────────────────────────┤
│ 工作区与 Git                                            │
│  Sololab-Swift                       [⎇ main · 3 改动] │  ← 项目名 + ContextPill 分支胶囊
│  ~/Developer/Sololab-Swift              [复制] [访达]   │  ← 等宽路径缩写 + IconButton 快捷操作
├────────────────────────────────────────────────────────┤
│ 会话与用量                                              │
│  ● Antigravity · Gemini 2.5 Pro                        │  ← AgentBadge + 模型名
│  高推理 · 默认权限 · 已就绪                  ID: 8f3a…  │  ← 推理/权限模式/状态 + 可复制短会话 ID
│                                                        │
│  上下文占用                       54%   108K / 200K    │  ← 阶梯变色细进度条 + monospacedDigit
│  ████████████████░░░░░░░░░░░░░                         │
│                                                        │
│  Token 消耗    76.8K · 8 轮 · 估算 $0.14               │  ← 复用 UsageFormat（缺失显示 —）
│  输入 42.3K · 缓存 28.1K · 输出 6.4K                    │
├────────────────────────────────────────────────────────┤
│ 本对话后台进程 (1)                                      │
│  ● pnpm dev  ·  vite                     [🌐] [■ 停止] │  ← 绿点 + 折叠命令 + 打开端口 + 强制停止
│    PID 48210 · :5173 · 运行 12m                        │  ← 悬停 Tooltip 显示完整命令行与工作目录
╰────────────────────────────────────────────────────────╯
```

---

## 二、显示内容与本地识别规则

所有信息分为三大板块，全部从内存模型、本地 SQLite 与操作系统接口实时提取，**零 AI 总结**。

### 2.1 板块一：当前工作项目与 Git 分支

1. **工作目录解析优先级**
   - 优先匹配 `store.workspaceProjects` 中与 `current.project` 对应的 `WorkspaceProject.path`（展开 `~`）；
   - 无项目分组时，降级读取 `current.native?.cwd`；
   - 均不存在时展示 `独立对话（未绑定工作目录）`，跳过 Git 探测；
   - 若 `projectInfo?.directoryMissing == true`，使用 `DS.Color.statusWarning` 图标标注 `项目目录不可访问`。
2. **Git 状态只读探测（`GitWorkspaceInspector`）**
   - 在后台并发任务中执行，避免阻塞主线程，支持随 Popover 关闭或切换会话立即取消（`Task.cancel`）：
     - 先快速定位目录及上级目录的 `.git`（兼容普通仓库目录与 `git worktree` 的 `gitdir:` 文件指针）；若非 Git 仓库，直接返回 `.notARepository`，隐藏分支胶囊并显示次级提示 `非 Git 仓库`。
     - 对 Git 仓库执行单次轻量只读命令 `/usr/bin/git -C <dir> status --porcelain=v2 --branch`（超时上限 `1.5s`，若超时或 `git` 不可用则回退直接读取 `.git/HEAD` 至少拿到分支名/短提交哈希）：
       - **正常分支**：显示分支名（如 `main`、`feat/session-summary`）；
       - **Detached HEAD**：显示 `HEAD @ <7位短哈希>`；
       - **工作区改动与同步状态**：统计已修改/未跟踪文件数（如 `· 3 改动`）以及与上游分支的 ahead/behind（如 `↑2` / `↓1`），干净仓库仅显示分支名以保持克制。
   - 视觉组件：分支标签严格使用 [ContextPill](../../app/Sources/DesignSystem/Components/ContextPill.swift)（`systemImage: "arrow.triangle.branch"`），遵守 [AgentBadge.meta.swift](../../app/Sources/DesignSystem/Components/AgentBadge.meta.swift)「Git 分支不使用 Agent 身份色」的约束。
3. **快捷动作**
   - 路径行右侧提供 `IconButton`：「复制路径」与「在访达中显示」（目录存在时启用，复用 `store.revealInFinder`）。

### 2.2 板块二：会话元信息与上下文水位

1. **Agent、模型与会话状态**
   - 第一行：复用 [AgentBadge](../../app/Sources/DesignSystem/Components/AgentBadge.swift)（`showsName: true, isRunning: current.running`）搭配当前 `current.model`（截断模式 `.middle` / `.tail`）；
   - 第二行（紧凑元数据）：
     - `current.thoughtLevelName`（若有）；
     - `current.modeName`（若有；若为完全访问权限如 `dangerously-skip-permissions`，使用 `DS.Color.statusWarning` 轻提示）；
     - 运行状态摘要：`运行中` / `等待审批` / `同步中` / `已中断` / `外部锁定` / `已就绪`；
     - 若存在 `current.native?.sessionId`，在右侧展示脱敏短 ID，悬停看全量、点击一键复制。
2. **上下文水位（Context Window）**
   - 数据源：`current.contextUsage`（`used` / `size`）与 `current.contextUsagePercent`（与 [Composer.swift](../../app/Sources/Features/Composer/Composer.swift) 中的 `ContextUsageRingView` 完全一致）；
   - 展示方式：横向细进度条（高 `4pt`，圆角 `DS.Radius.full`）+ 等宽百分比 + 紧凑数字（如 `54% · 108K / 200K`，使用 `UsageFormat.tokens` 格式化）；
   - 色阶规则（与 `ContextUsageRingView` 统一）：
     - `< 65%`：`DS.Color.accent`
     - `65% – 84%`：`DS.Color.statusWarning`
     - `≥ 85%`：`DS.Color.statusDanger`
   - 缺失处理：`contextUsage == nil` 或 `size == 0` 时，进度条呈静默空槽（`DS.Color.surfaceSelected`），右侧显示 `暂未上报`（严禁显示 `0%` 或按字数估算）。
3. **本会话 Token 消耗**
   - 数据源：聚合当前会话的 `current.usage: [TurnUsage]`；若 `store.usageSamples` 中存在绑定到本 `chat.id`（或相同 `native.sessionId`）的已持久化样本，优先合并去重以覆盖历史轮次；
   - 计算与格式化：直接复用 [UsageReport.swift](../../app/Sources/Store/UsageReport.swift) 的 `UsageTotals`、`ModelPrice.lookup(_:)` 及 [UsageSettings.swift](../../app/Sources/Features/Settings/UsageSettings.swift) 的 `UsageFormat.tokens` / `UsageFormat.cost`；
   - 展示字段：
     - 主行：`总消耗`（如 `76.8K`）· `轮次数`（`TurnGrouping.split(current.blocks).count`）· `费用`（优先使用上报美元金额，否则按内置单价估算并标 `估算`，无单价或无数据时显示 `—`）；
     - 细分行：`输入` / `缓存读取` / `输出`，若存在 `thought > 0` 则追加 `推理`。若本会话尚无任何上报用量，显示 `本会话暂无 Token 记录`。

### 2.3 板块三：当前对话活跃的后台进程（仅限本对话 + 一键强制停止）

> **核心约束**：此板块**严格只显示由当前对话命令启动的活跃后台进程**，不展示用户在外部终端或其他对话中于同一目录下启动的无关进程；点击停止后确保可以强制停掉。

#### 1) 为什么必须结合「进程树追踪 + 会话命令归因」

查看现有 Rust 内核实现：
- [transport.rs](../../core/crates/sololab-acp/src/transport.rs) 启动 ACP 子进程时使用 `.process_group(0)` 创建独立进程组；
- [session.rs](../../core/crates/sololab-core/src/session.rs) 在一轮对话结束且 `client.can_load == true` 时，会调用 `link.io.close()` 向 `-pgid` 发送 `SIGTERM` 以释放原生会话文件锁。

因此，由本对话命令启动、且在用户打开「摘要」时仍存活的后台进程，必然处于以下两种形态之一：
1. **形态 A（运行期直接子进程）**：当前轮次仍在执行中，子进程仍挂在当前会话活跃 ACP 进程（`acp_pid`）的后代进程树中；
2. **形态 B（脱离进程组的持久后台进程）**：CLI 工具通过 `setsid` / `nohup` / 独立后台会话方式拉起了开发服务（例如 React 项目的 `pnpm dev` → `vite`、Next.js 的 `next dev`、后端 `cargo run` / `uvicorn`），使其脱离了 ACP 进程组从而在轮次结束后继续存活。

#### 2) 严格隔离的归属判定架构（杜绝混入外部进程）

扫描器通过 macOS 原生 Darwin 接口（`libproc` 的 `proc_listallpids` / `proc_pidinfo(PROC_PIDTBSDINFO)` / `PROC_PIDVNODEPATHINFO` / `PROC_PIDLISTFDS` + `PROC_PIDFDSOCKETINFO` 与 `sysctl(KERN_PROCARGS2)`）在毫秒级读取当前用户（`uid == getuid()`）的进程元数据，按以下两层机制精准归属到特定 `Conversation.id`：

```mermaid
flowchart TD
    Exec["会话执行 .tool(kind: .execute) 或轮次活跃"] --> Capture["实时记录会话进程追踪表<br/>SessionProcessLedger[chatID]"]
    Capture -->|"形态 A: 直接后代"| Tree["acp_pid 后代树<br/>(排除 ACP 入口与瞬态 shell)"]
    Capture -->|"形态 B: 轮次期新生脱离进程"| Diff["轮次前后目录进程差集<br/>(cwd 匹配 + 命令 token 匹配)"]
    Tree --> Bind["绑定 (pid, startTime, command) → chatID"]
    Diff --> Bind
    Bind --> Render["仅渲染归属当前 chatID 且仍存活的进程子树"]
    Reopen["应用重启 / 历史会话重开"] --> StrictMatch["严格交集回溯:<br/>1. cwd 在本会话工作目录下<br/>2. startTime 落在本会话活跃时间窗内<br/>3. argv 命中本会话 .tool(.execute) 命令<br/>4. 未被其他 chatID 占用"]
    StrictMatch --> Render
```

- **层 1：会话运行时进程账本（`SessionProcessLedger`，最高优先级与精度）**
  - **轮次开始快照**：在会话每次发送消息 / 启动 `.tool(kind: .execute)` 前，记录一次当前工作目录下已存在的外部进程集合 `baselinePIDs = Set<(pid, startTime)>`——凡在发送前就已存在的进程，永久视为外部进程，**绝不归入本对话**。
  - **运行期与轮次结束捕获**：
    - 若能获取当前会话的 `acp_pid`（Phase 2 由 Rust 暴露），直接追踪其全部后代进程；
    - 在工具执行期间及轮次结束后 `500ms`，扫描当前工作目录（canonical path 及其子目录）下**不在 `baselinePIDs` 中**的新增存活进程，并校验其命令行/进程名与本轮 `.tool(kind: .execute)` 产生的命令相关（剥离 `zsh -lc` / `sh -c` / `bash -c` 包装并抽取可执行程序与脚本参数，如 `pnpm dev` 关联 `pnpm`、`vite`、`node`），确认后将 `(pid, startTime, rootCommand, toolTitle)` 登记到 `SessionProcessLedger[chat.id]`。
  - **跨对话互斥**：同一 `(pid, startTime)` 只能归属唯一一个 `Conversation.id`，彻底防止同项目下多个并行对话互相显示或误停对方服务。
- **层 2：重启后的严格交集兜底（仅在账本尚无记录时启用）**
  - 若 Sololab 重启，而上一个会话启动的 `pnpm dev` 仍在后台存活，允许做一次**严格交集回溯**（四条全部满足才纳入，否则不显示）：
    1. 进程 `cwd` 等于或位于当前会话工作目录（canonical path）之下；
    2. 进程启动时间 `startTime` 晚于本会话创建时间（或早于 `lastReplyAt` 且误差窗口合理），排除明显早于本会话的常驻外部服务；
    3. 进程命令行或可执行名明确匹配本会话 `chat.blocks` 中 `.tool(kind: .execute)` 记录过的命令（如 `title` / `rawInputJSON` 中的 `pnpm dev`、`npm run dev`、`yarn dev`、`vite`、`next`、`python`、`cargo` 等）；
    4. 该 `(pid, startTime)` 未被其他会话认领，且不属于黑名单排除项。
- **固定排除列表（永远不显示、永远不可停止）**：
  - Sololab 自身及其子辅助进程；
  - 四家 ACP 入口及适配器主进程（`agy`、`codex-acp`、`codex`、`grok`、`pi-acp`、`pi`）；
  - 系统守护进程与其他用户进程（`uid != getuid()`）；
  - 仅作命令包装且子进程已退出的孤儿空壳。

#### 3) 父子进程树折叠展示

前端工具链启动一次 `pnpm dev` 通常会形成 `pnpm` → `sh -c vite` → `node .../vite` 三层父子链。`SessionProcessMonitor` 将归属本会话的进程按 `ppid` 聚类折叠为**单条顶层进程项**：

- **展示内容**：
  - **状态点**：运行中为 `DS.Color.statusSuccess` 实心圆点，停止中切换为 `.controlSize(.mini)` 加载圈；
  - **主标题**：顶层易读命令（如 `pnpm dev`）+ 若子进程为具体开发服务器则补充简名（如 `· vite`）；
  - **元数据副行**：`PID 48210` · 监听本地端口（如有，如 `:5173`，多端口显示主端口 `+N`）· 已运行时长（如 `12m` / `1h 05m`，`.monospacedDigit()`）；
  - **悬停提示（`.help`）**：展示完整命令行、子进程数量及工作目录路径；
  - **空态**：无本对话活跃后台进程时，显示轻量单行文案 `当前对话无活跃后台进程`（不占多余高度）。
- **快捷动作**：
  - 若探测到监听本地 HTTP/TCP 端口（如 `:5173`、`:3000`），在停止按钮左侧提供轻量 `IconButton("safari", label: "在浏览器打开 localhost:5173")` 一键访问；
  - 右侧提供明确的 **「停止」** 动作按钮。

#### 4) 手动停止与强制终止机制（一键必停、防误杀）

1. **终止前双重安全校验**
   - 重新向内核读取目标子树每个节点的 `uid` 与 `startTime`：确认 `uid == getuid()`、启动时间戳与快照一致（防止极短时间内 PID 被操作系统复用到其他无关进程）、且不包含 Sololab 或 ACP 主连接进程。
2. **单次点击完整终止闭环（优雅优先 + 自动强制兜底）**
   - **Step 1（立即优雅终止）**：点击「停止」按钮后，行状态切为 `正在停止…`；对整棵进程子树发送 `SIGTERM`（若根节点自成独立进程组且组内均为同归属后代，优先 `kill(-pgid, SIGTERM)`，并对未在同组的后代 PID 逐一发送 `SIGTERM`），让 `pnpm` / `vite` / `next` 正常释放端口和锁文件。
   - **Step 2（`1.5s` 优雅观察 + 点击直达强制）**：每 `100ms` 检查子树是否全部退出：
     - 若在 `1.5s` 内全部退出，立即从列表与账本移除，刷新顶栏绿点状态；
     - 在 `1.5s` 等待期间，按钮文案切换为 `强制停止`，用户若不想等待可**再次点击立刻发送 `SIGKILL`**；
   - **Step 3（超时自动强制结束）**：超过 `1.5s` 仍有顽固残留进程未退出时，**自动向剩余活节点发送 `SIGKILL`（含 `-pgid` 进程组强杀）**，确保用户点击停止后一定能彻底释放端口与进程。
   - **Step 4（异常回显）**：若极少数情况遭遇 `EPERM` 等权限错误导致无法终止，结束加载态并在该行下方以 `DS.Color.statusDanger` 简短提示原因。
3. **停止所有（可选多进程收口）**
   - 仅当本对话同时存在 `≥ 2` 个活跃后台进程时，在板块 3 标题右侧出现紧凑 `全部停止` 按钮，逐一执行上述安全终止闭环。

#### 5) 刷新策略（零常驻 CPU 损耗）

- **Popover 打开期间**：打开瞬间立即执行一次全量探测（Git + 进程），随后每 `2s` 仅刷新后台进程存活与端口状态；Popover 关闭后立即取消定时任务。
- **后台轻触发（维护顶栏绿点）**：仅当某轮对话包含 `.tool(kind: .execute)` 执行且轮次结束时，延迟 `500ms` 执行一次一次性快照登记与状态刷新；空闲浏览历史会话时不启动任何轮询定时器。

---

## 三、技术架构与模块规划

### 3.1 模块数据流

```mermaid
flowchart LR
    WB["Workbench 顶栏摘要按钮<br/>(禁用 / 可点 / 激活 / 活跃进程绿点)"] --> Popover["SessionSummaryPopoverView"]
    Popover --> Store["SessionSummaryController<br/>(@Observable @MainActor)"]
    Store --> Meta["Conversation + WorkbenchStore<br/>(Agent / 模型 / ContextUsage / TurnUsage)"]
    Store --> Git["GitWorkspaceInspector<br/>(.git / git status --porcelain=v2)"]
    Store --> Proc["SessionProcessMonitor<br/>(Darwin libproc + sysctl + SessionProcessLedger)"]
    Proc -.->|"Phase 2 精确根 PID"| Core["RustCoreEngineClient / sololab-core"]
    Proc -->|"SIGTERM → 1.5s / 点击 → SIGKILL"| OS["本对话进程子树"]
```

### 3.2 拟新增与修改文件清单

| 路径 | 变更类型 | 职责 |
| --- | --- | --- |
| `DESIGN.md` | 修改 | 新增 `summary-popover-width: 368`、`summary-popover-max-height: 480` 尺寸令牌，运行 `swift scripts/ds-theme.swift` 重新生成 `DesignTokens.generated.swift` |
| `app/Sources/Features/SessionSummary/SessionSummaryModels.swift` | 新增 | `SessionSummarySnapshot`、`GitWorkspaceInfo`、`SessionUsageSummary`、`ManagedBackgroundProcess`、`ProcessStopState` 与纯函数聚合（Token/上下文/命令词法提取） |
| `app/Sources/Features/SessionSummary/GitWorkspaceInspector.swift` | 新增 | 异步只读 Git 分支、Detached HEAD、worktree 与工作区改动探测 |
| `app/Sources/Features/SessionSummary/SessionProcessMonitor.swift` | 新增 | Darwin `libproc` / `sysctl` 进程表、工作目录与监听端口读取、`SessionProcessLedger` 严格单对话归属、父子进程树折叠及安全 `SIGTERM → SIGKILL` 强制停止 |
| `app/Sources/Features/SessionSummary/SessionSummaryController.swift` | 新增 | 协调 Popover 打开/关闭期间的 `2s` 轮询、工具轮次结束的一次性登记、会话切换刷新与顶栏活跃进程绿点状态 |
| `app/Sources/Features/SessionSummary/SessionSummaryPopoverView.swift` | 新增 | 3 板块 Popover UI，严格使用 `DS.*` 令牌与 `AgentBadge`、`ContextPill`、`IconButton`、`ActionButton` |
| `app/Sources/Window/Workbench.swift` | 修改 | 替换顶栏「摘要」占位按钮为四态完整按钮、挂载 `.popover` 与快捷键响应 |
| `app/Sources/Store/ShortcutRegistry.swift` | 修改 | 新增 `ShortcutAction.toggleSessionSummary`（默认 `⌥I`） |
| `core/crates/sololab-acp/src/transport.rs` & `core/crates/sololab-core/src/lib.rs` | 修改（Phase 2） | 暴露活跃会话 ACP 进程 `pid` 查询接口，增强运行期直接子进程树精确识别 |
| `app/Tests/SololabTests/SessionSummaryTests.swift` | 新增 | 单元测试：空会话禁用判定、Token/上下文聚合与缺失降级、Git 解析、进程树父子折叠、严格单对话归属过滤与 PID 复用防误杀校验 |

### 3.3 设计系统与无障碍合规（对齐 `DESIGN.md`）

- **零硬编码与自动深浅色适配**：不使用 `colorScheme == .dark` 分支，所有色值、字号、圆角、间距、尺寸与动效均来自 `DS.*` 令牌；
- **组件契约遵守**：
  - `AgentBadge` 仅用于板块 2 的 Agent 身份；
  - `ContextPill` 仅用于板块 1 的 Git 分支芯片（`arrow.triangle.branch`）；
  - `IconButton` 用于顶栏刷新、复制路径、在访达显示、打开本地端口；
  - 进程停止按钮使用紧凑 `ActionButton("停止", systemImage: "stop.fill", variant: .destructive, size: .compact)`（或行内明确破坏性样式），不向任何可复用组件直接挂载 `.padding` / `.frame` / `.background` 等视觉覆盖修饰符；
- **无障碍**：全部图标按钮补齐中文 `accessibilityLabel`，上下文进度条提供 `accessibilityValue("\(percent)%")`，遵循 `accessibilityReduceMotion` 降级动效。

---

## 四、分阶段实施与验收清单

### 实施阶段

1. **Phase 1（Swift 全量功能闭环）**
   - 更新 `DESIGN.md` 令牌并生成 `DesignTokens.generated.swift`；
   - 实现 `SessionSummaryModels`、`GitWorkspaceInspector`、`SessionProcessMonitor`（含 `SessionProcessLedger` 轮次前后差集捕获、命令匹配、端口探测与 `SIGTERM → SIGKILL` 强制停止）、`SessionSummaryController` 与 `SessionSummaryPopoverView`；
   - 接入 `Workbench.swift` 与 `ShortcutRegistry.swift`，补齐 `SessionSummaryTests.swift`。
2. **Phase 2（Rust 侧运行期精确根 PID 增强）**
   - 在 `sololab-acp` / `sololab-core` 暴露运行中会话的 `acp_pid`，经 UniFFI 透传至 `SessionProcessMonitor`，使运行中轮次的直接子进程树实现 100% 精确父子链识别，重新执行 `./scripts/build-core.sh`。

### 验收清单

- [ ] **顶栏按钮四态准确**：新建空会话时「摘要」按钮置灰禁用且快捷键无效；发出首条消息或切到历史会话后自动启用；点击展开 Popover 时按钮呈高亮激活态；按 `Esc`、点外部或切回空会话自动收起。
- [ ] **工作区与 Git 分支识别准确**：绑定项目目录的会话正确显示项目名、路径缩写与当前 Git 分支（含 Detached HEAD、worktree 与未提交改动数）；非 Git 目录和无项目独立对话优雅降级；点击「在访达中显示」与「复制路径」正常。
- [ ] **会话元信息与用量准确**：正确显示 Agent、模型、推理等级、访问模式与会话状态；上下文占用百分比与输入框 `ContextUsageRingView` 数值和色阶完全一致，未上报时显示 `暂未上报`；Token 总计与细分和设置页用量格式一致，缺失字段显示 `—`。
- [ ] **后台进程严格隔离**：在外部终端或另一条对话中启动 `pnpm dev` 时，当前对话摘要列表中**不会出现**该进程；仅当本对话命令启动 `pnpm dev` 后，列表中以单条折叠项展示命令、PID、监听端口（如 `:5173`）与运行时长，并同步点亮顶栏绿点微提示。
- [ ] **一键强制停止有效且安全**：点击「停止」后可彻底终止 `pnpm` → `sh` → `vite/node` 整棵进程子树并释放监听端口；对忽略 `SIGTERM` 的顽固进程在 `1.5s` 后（或二次点击立刻）通过 `SIGKILL` 强制结束；ACP 会话自身与 Sololab 进程不受影响。
- [ ] **规范门禁通过**：执行 `swift scripts/ds-validate.swift && swift build --package-path app` 与 `swift test --package-path app` 全部零错误通过。
