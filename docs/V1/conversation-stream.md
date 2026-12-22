# V1 · 消息对话流设计

本文档定义 Focus 单会话画布中消息对话流的排版结构、状态转换、组件边界与 Rust/Swift 数据契约。视觉令牌以仓库根目录 [DESIGN.md](../../DESIGN.md) 为准，协议帧语义遵循 [output-and-ui.md](output-and-ui.md) 与 [acp-compatibility.md](acp-compatibility.md)。

整个阅读舞台保持 `DS.Color.surfaceCanvas` 不透明底色。正文、提问块、思考链、工具行和代码块均不使用 Liquid Glass，也不套 `1px` 描边盒。连续的思考与工具调用默认折叠为单行过程摘要（生成期间在摘要行实时刷新状态与步数），仅当用户手动点击时才展开内部步骤与详情。

---

## 1. 阅读中轴与纵向层级

所有对话内容对齐同一 `720pt`（`DS.Size.readingMaxWidth`）阅读栏，两侧保留 `32pt`（`DS.Space.xxxl`）画布内边距，滚动区开启 `.scrollEdgeEffectStyle(.soft, for: .all)` 以衔接顶栏与底部悬浮输入框。

| 层级组件 | 表面与圆角 | 垂直间距 | 职责 |
| --- | --- | --- | --- |
| `EmptySessionStageView` | 直铺 `surface-canvas` | 避开底部安全区居中偏上 | 空会话展示当前 Agent、工作目录及同步或恢复状态 |
| `PromptBlockView` | 跟随 macOS 主题色或自定义配色 · `radius-md (12pt)` | 距上轮尾部 `24pt (xxl)`，距下方响应 `16pt (xl)` | 靠右对齐且最大占阅读栏宽度的 `80%`，右侧配用户头像，支持 `@` 附件胶囊与悬停复制 |
| `TurnWaitingRow` | 直铺 `surface-canvas` · 呼吸态 `AgentBadge` 圆点 | `12pt (lg)` | 请求发出后、首帧内容到达前的等待反馈 |
| `ProcessGroupView` | 无框内联行 · 展开态左侧 `2pt` `border-subtle` 引导线 | 组内行距 `2pt (xxs)`，组上下 `12pt (lg)` | 聚合连续的 `Thought` 与 `Tool`；默认保持单行摘要折叠，手动点击后展开 |
| `PlanBlockView` | `surface-sunken` · `radius-md (12pt)` | 上下 `12pt (lg)` | 常驻展示 `plan` 步骤清单或 `plan_update` Markdown 计划，不并入过程折叠组 |
| `PermissionCardView` | `surface-raised` · `radius-md (12pt)` · `border-elevated` · `shadow-floating` + 左侧 `3pt` 竖条 | 上下 `16pt (xl)` | 展示待决权限请求或 Pi 扩展询问；决策后收拢为单行只读回执 |
| `MarkdownStreamView` | 正文直铺 `surface-canvas`；代码围栏用 `surface-sunken` (`radius-md`) | 段间距 `12pt (lg)`，标题前 `24pt (xxl)` | 增量渲染块级 Markdown 与带语言头、复制按钮的代码块 |
| `TurnFooterView` | 无框工具行（高 `28pt`） | 距正文底 `8pt (md)` | 悬停或聚焦时显示复制完整回复按钮；异常结束时常驻展示停止或受限原因 |

---

## 2. 过程默认折叠与手动展开机制

底层持久化维持线性 `[Block]` 顺序，不改写 [history.rs](../../core/crates/sololab-core/src/history.rs) 中的 `reconcile_history` 校对基准。Swift 视图层通过 `TurnGrouping` 在渲染时将单轮响应切分为过程组、常驻计划、审批卡与正文块。

```mermaid
stateDiagram-v2
    [*] --> WaitingFirstChunk: 提交 Prompt
    WaitingFirstChunk --> CollapsedLiveSummary: 收到 Thought 或 Tool（默认折叠）
    WaitingFirstChunk --> StreamingProse: 直接收到正文
    CollapsedLiveSummary --> PendingApproval: 收到 request_permission
    PendingApproval --> CollapsedLiveSummary: 提交决策
    CollapsedLiveSummary --> CollapsedSummary: 后续正文开始输出 或 本轮结束 (end_turn)
    CollapsedLiveSummary --> ManualExpanded: 用户点击摘要行展开
    CollapsedSummary --> ManualExpanded: 用户点击摘要行展开
    ManualExpanded --> CollapsedSummary: 再次点击收起
```

1. 过程组在所有状态下（运行中、已完成、包含失败项）一律默认折叠为单行摘要，不自动撑开列表。
2. 处于活跃前沿（后续尚未出现正文块且 `chat.running == true`）时，摘要行左侧展示微进度指示器并实时更新步数（如 `正在执行 2 步操作 · 工具 2 项` 或 `正在思考…`）；完成后切换为 `已完成 N 步操作 · ...`；包含失败工具时以 `DS.Color.statusDanger` 警示图标与 `N 步操作（X 项失败）` 高亮提示。
3. 摘要文案按组内真实事件汇总，不推算缺失耗时。例如：`已完成 4 步操作 · 读取 2 处 · 编辑 BlockView.swift (+34 −9) · 命令 1 条`；仅含思考时显示 `已思考`。
4. 仅当用户手动点击过程组摘要行时，才以 `DS.Motion.disclosure`（`0.24s, d=1.0`）展开内部步骤；组内的思考链与单条工具详情同样默认收起，按需点击展开。

---

## 3. 组件交互细节

### 3.1 空会话舞台与异常提示 (`EmptySessionStageView`)

替换当前 `ContentUnavailableView("新会话", systemImage: "text.bubble")`，按会话状态区分三种视图：

- 就绪新会话顶部放置 `AgentBadge(agent: chat.agent, model: chat.model, showsName: true)`，主标题（`DS.Typography.title`）显示项目名称或 `独立对话`，副标题（`DS.Typography.control` · `content-secondary`）显示工作目录缩写。
- 正在拉取远端回放且本地无缓存（`chat.syncing && chat.blocks.isEmpty`）时，仅展示单行小号 `ProgressView` 与 `正在通过 ACP 回放会话记录…`。
- 目录失效、`chat.origin == .interrupted` 或 `chat.syncError != nil` 时，在流尾部或输入框上方展示紧凑 `surface-sunken` 提示条，写明原因与可执行操作，不自动重发上一轮请求。

### 3.2 用户提问块 (`PromptBlockView`) 与用户头像 (`UserAvatarView`)

提问块与右侧 `28pt` 圆形用户头像整体靠右对齐，总宽度不超过阅读栏宽度的 `80%`，圆角 `DS.Radius.md (12pt)`，内边距 `12pt × 16pt`。气泡背景色在设置中支持「跟随系统」（动态读取 macOS 系统强调色并自适应浅色与深色透明度）和「自己选择」（预设色板或自由取色）。用户头像可在设置中切换内置图标预设或导入本地图片。块内多行文本保持左对齐阅读与自由拖选，悬停时右上角显示 `IconButton("doc.on.doc", label: "复制提问")`。

### 3.3 思考链 (`ThoughtRowView`) 与计划块 (`PlanBlockView`)

- 思考链仅在收到 `agent_thought_chunk` 时出现。收起态高 `28pt`（`DS.Size.controlSm`），运行中尾部附带最新一行单行预览，悬停填充 `surface-hover`。展开后左侧绘制 `2pt` 宽 `DS.Color.borderSubtle` 引导线，右侧内缩 `12pt` 展示 `DS.Typography.control`（`content-secondary`）多行可选中文本。迟到思考片段只追加到思考块，不覆盖已生成的正文。
- 计划块独立于过程折叠组。`plan` 条目按 `completed`（`checkmark.circle.fill` · `status-success`）、`in_progress`（`accent`）和 `pending`（`circle` · `content-tertiary`）显示步骤与 `已完成/总数` 等宽计数；`plan_update` 按 `planId` 原地覆盖对应清单或 Markdown 内容，空清单移除旧块。

### 3.4 工具时间线与差异/终端详情 (`ToolTimelineRowView`)

每条工具调用按 `(sessionId, toolCallId)` 定位更新，多工具并发时不按末尾行归并：

- 折叠行高 `28pt`，圆角 `DS.Radius.sm (8pt)`。状态为 `pending` 或 `in_progress` 时显示微进度指示；`completed` 按 `ToolKind` 显示对应 SF Symbol（`read` 用 `doc.text`，`edit` 用 `pencil.line`，`execute` 用 `terminal`，`search` 用 `magnifyingglass`，`mcp` 用 `puzzlepiece.extension`，其余用 `wrench`）；`failed` 使用 `exclamationmark.circle.fill`（`DS.Color.statusDanger`）并将标题提亮为 `content-primary`。
- 包含文件编辑差异时，行尾用等宽数字显示 `+新增`（`DS.Color.statusSuccess`）与 `−删除`（`DS.Color.statusDanger`）。存在详情、Diff 或终端输出时显示 `chevron.right` 并允许点击展开。
- 展开面板采用单栏统一差异视图（Unified Diff）与纯文本终端面板，嵌在 `surface-sunken`（`DS.Radius.sm`）内，所有展开详情（原始参数/文件读取、Diff、终端输出、思考正文与审批预览）统一设置高度上限 `DS.Size.toolDetailMaxHeight`（`240pt`）：短内容保持原始紧凑高度且不截获纵向滚轮，超出上限时自动启用面板内双向滚动。
  1. `DiffPreviewView` 逐文件渲染相对路径与单栏行级增删对比，保留空字符串 `""`（新建或清空）与缺失值 `nil`（无前序快照）的区别。新增行铺 `DS.Color.diffAddedBg`，删除行铺 `DS.Color.diffRemovedBg`，长行支持横向滚动与文本选择。
  2. `TerminalOutputView` 使用 `DS.Typography.code`（`12pt` 等宽，`4pt` 行距）渲染已在 Rust 层剥离 ANSI 控制序列的纯文本。只有 `terminalId` 而无输出缓冲时显示 `输出不可用`。超长输出默认折叠中间段，点击后展开全文。
  3. 无结构化 Diff 或终端输出时，才展示脱敏后的 `rawInput` / `rawOutput` 参数文本，避免重复平铺。

### 3.5 ACP 权限审批卡片 (`PermissionCardView`)

审批卡仅由 `session/request_permission` 反向请求生成，普通 `tool_call` 不生成按钮：

- 容器使用 `DS.Color.surfaceRaised`、`DS.Radius.md (12pt)`、`1pt DS.Color.borderElevated` 描边与 `.dsShadow(DS.Shadow.floating)`。左侧内嵌 `3pt`（`DS.Size.accentBarWidth`）竖条：常规权限请求使用 `DS.Color.statusWarning`；Pi 扩展 `confirm` / `select` 问答使用 `DS.Color.agent(chat.agent)`，抬头标为 `扩展询问`。
- 抬头标明工作区与操作标题（`DS.Typography.controlSemibold` · `content-primary`）。附带的命令、路径或差异预览放入内部 `surface-sunken`（`DS.Radius.sm`）凹槽，超过 6 行时提供展开开关。
- 选项按钮按原始顺序渲染完整 `name`（保留 Codex 命令前缀、网络主机名及 Grok 规则作用范围，不改写为笼统的"本会话允许"）：
  - 单张卡片最多只有 1 个 `allow_once` 选项使用 `ActionButton(..., variant: .primary)`（符合 `ActionButton.meta.swift` 的 `maxPerView: 1` 限制）；
  - 所有 `allow_always` 类持久授权选项一律使用 `.secondary`，不设默认高亮；
  - 选项数不超过 3 且单条文案不超过 14 字符时横向排布，否则切换为纵向左对齐排布，保证长文本不截断。
- 点击任一选项后立即锁定卡片防止重复提交。写回成功后收拢为单行只读 `DecisionRecordView`（记录所选文案与目标操作）；停止轮次或进程断开时收拢为 `已取消` 或 `请求已失效`。历史回放只显示终态记录。

### 3.6 块级流式 Markdown 与代码块 (`MarkdownStreamView`)

用纯 Swift 按行扫描解析器 `MarkdownBlockParser` 替代现有的 `inlineOnlyPreservingWhitespace` 单文本渲染：

- 支持块类型包括 `heading(1...4)`、`paragraph`、`codeFence(language, source, isClosed)`、有序/无序/任务列表、`blockquote`、`table` 和分割线。行内语法交由 `AttributedString` 处理粗斜体、行内代码与链接。
- 流式收到跨分片或尚未闭合的 ```` ```lang ```` 围栏时，按 `isClosed: false` 直接归入 `CodeBlockView` 渲染，闭合帧到达时原地补全，不重排上方已完成的块。历史已完成文本块按内容哈希缓存解析结果，仅对末尾活跃块增量解析。
- `CodeBlockView` 使用 `DS.Color.surfaceSunken`（`DS.Radius.md`），顶栏左侧显示语言名，右侧放置悬停或键盘聚焦时出现的复制 `IconButton`，代码区支持横向滚动与文本选择。
- 链接仅允许打开 `https://`、`http://` 和 `mailto:`。不自动加载外部图片资源，不执行 HTML，不直接跳转未经核实的本地路径。

---

## 4. 滚动跟随与底部安全区

1. `Conversation` 维护单调递增的 `streamRevision: UInt64`，每次 `takeUpdate` 内容变更时递增。`autoFollowOutput && follow` 为真时，视图跟随 `streamRevision` 滚向底部哨兵，避免仅监听 `blocks.count` 导致长段落吐字脱节，也不在高频流式帧上叠加弹簧动画。
2. 用户主动上滚（`phase == .interacting`）时立即设 `follow = false`，在输入框上方浮现 `ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary)`。在历史轮次中展开或收起过程组与 Diff 面板不触发强制滚到底部。
3. `Composer`、错误提示与 `回到最新` 按钮统一放入 `.safeAreaInset(edge: .bottom)`，输入框在 1 至 6 行间增高或增删 `@` 文件胶囊时自动推高滚动底界，不遮挡末条消息。

---

## 5. 设计系统令牌补充（`DESIGN.md`）

修改 UI 前先在 [DESIGN.md](../../DESIGN.md) 补充以下语义令牌，并执行 `swift scripts/ds-theme.swift` 重新生成 `DesignTokens.generated.swift`：

| 命名空间 | Token | Light / Dark 取值 | 用途 |
| --- | --- | --- | --- |
| `primitives.color` | `diff.addedLight` / `diff.addedDark` | `#1E9E5A1A` / `#2AC77022` | Diff 新增行背景原语 |
| `primitives.color` | `diff.removedLight` / `diff.removedDark` | `#E03E3E1A` / `#FF4F4F22` | Diff 删除行背景原语 |
| `roles.color` | `status-success` | `appkit.green` / `appkit.green` | Diff `+N` 统计、计划完成图标 |
| `roles.color` | `diff-added-bg` | `diff.addedLight` / `diff.addedDark` | 单栏 Diff 新增行底色 |
| `roles.color` | `diff-removed-bg` | `diff.removedLight` / `diff.removedDark` | 单栏 Diff 删除行底色 |
| `roles.size` | `guide-line-width` | `2` | 思考链与展开过程组的左侧垂直引导线宽度 |
| `roles.size` | `tool-detail-max-height` | `240` | 展开工具参数、文件读取、Diff 与终端输出面板的最大高度上限 |

---

## 6. Rust ACP 事件与持久化数据契约

为兼容 SQLite `chats` 表中已有 JSON 记录，[lib.rs](../../core/crates/sololab-core/src/lib.rs) 新增字段全部声明 `#[serde(default)]` 与 `#[uniffi(default = ...)]`。

```mermaid
flowchart LR
    ACP["ACP JSON-RPC 帧"] --> Turn["Rust Turn::apply<br/>(session.rs)"]
    Turn --> Output["UniFFI Output & Decision<br/>(lib.rs)"]
    Output --> DB["SQLite ChatRecord<br/>(Serde 向后兼容)"]
    Output --> Bridge["RustCoreEngineClient"]
    Bridge --> Group["TurnGrouping + MarkdownBlockParser"]
```

- `Output` 扩展定义：
  - `Prompt { text, files }`、`Text { text }`、`Code { language, source }`、`Note { text }` 保持既有序列化形态，`user_message_chunk` 与 `agent_message_chunk` 按角色、`messageId` 及相邻块类型合并。
  - 新增 `Thought { text }`：接收 `agent_thought_chunk`，连续思考片段合并；迟到思考片段插入在末尾正文之前，不覆盖或切断正在输出的正文。
  - 新增 `Plan { plan_id, markdown, entries }`：握手声明 `clientCapabilities.plan: {}`，接收 `plan` 与 `plan_update`，按 `plan_id` 原地替换快照。
  - 新增 `Media { payload }`：接收 `image`、`audio`、`resource` 与 `resource_link`，保持混排顺序，按安全 MIME 与 4 MiB Base64 上限解码缩略图、按需播放音频或展示资源卡片，不自动请求外部链接或打开未核实的本机路径。
  - 新增 `QuestionSummary { id, title, status, items }`：将 `ask_question`、`request_user_input` 等交互问答工具从折叠工具组中提至顶层常驻展示，保留题目、选项与已选答案。
  - 扩展 `Tool { id, kind, title, status, locations, diffs, terminal_output, media, raw_input_json, raw_output_json, detail }`：独立渲染 `locations` 文件定位与可折叠脱敏键值结构树（`JSONTreeSectionView`），已展示结构化结果的不再重复平铺原始输出，超长纯文本按 200 行分段加载。
  - 新增 `DecisionRecord { category, title, choice, outcome }`：覆盖 `Selected`、`Cancelled`、`Expired`（进程断连失效）与 `Failed`（管道写回失败）四种终态。
- 非正文通知与诊断处理：
  - `usage_update` 的 `context_usage` 在输入框控制栏以圆环进度图标（`ContextUsageRingView`）独立呈现（悬停或点击查看百分比与用量比值，无数据时不占位）；输入 `/` 时在输入框上方弹出键盘与鼠标可导航的技能选择面板（合并 ACP `available_commands_update` 与工作区 `SKILL.md`），不设常驻技能按钮；`session_info_update` 更新未手动改名的会话标题；`config_option_update` 仅在实时会话更新配置；子进程 `stderr` 写入 16 KiB 脱敏诊断缓冲并在异常时支持折叠查看。
  - `DesignLab`（`⇧⌘D`）内置基于 `replay_acp_frames` 的逐帧/连续/暂停/重放播放器，支持四组协议样本与实时/历史双栏并排对照。

---

## 7. 分步落地与验证清单

1. **令牌更新**：更新 [DESIGN.md](../../DESIGN.md) 并运行 `swift scripts/ds-theme.swift`。
2. **内核升级**：在 [lib.rs](../../core/crates/sololab-core/src/lib.rs)、[session.rs](../../core/crates/sololab-core/src/session.rs) 与 [history.rs](../../core/crates/sololab-core/src/history.rs) 实现新版 `Output`、`Decision` 与 ANSI 清洗，用 [cli-output.synthetic.jsonl](fixtures/cli-output.synthetic.jsonl) 四组样本补齐单测，执行 `./scripts/build-core.sh` 和 `cargo test --manifest-path core/Cargo.toml --workspace --locked`。
3. **Store 与桥接**：更新 [Conversation.swift](../../app/Sources/Store/Conversation.swift) 与 [RustCoreEngineClient.swift](../../app/Sources/EngineBridge/RustCoreEngineClient.swift)，加入 `TurnGrouping` 与 `streamRevision`。
4. **Markdown 与 Diff 视图**：在 `app/Sources/Features/FocusSession/` 新增 `MarkdownBlockParser.swift`、`MarkdownStreamView.swift`、`CodeBlockView.swift` 与 `DiffPreviewView.swift`，覆盖跨分片代码围栏与单栏行级 Diff。
5. **过程组、审批卡与主画布**：实现 `ProcessGroupView.swift`、`PermissionCardView.swift`、`EmptySessionStageView.swift` 并接入 [ConversationView.swift](../../app/Sources/Features/FocusSession/ConversationView.swift) 与 [BlockView.swift](../../app/Sources/Features/FocusSession/BlockView.swift)。
6. **Design Lab 预览与门禁校验**：在 `DesignLab`（`⇧⌘D`）新增消息对话流全状态预览（含实时流式、完成后自动收束、审批卡长短选项、Pi 扩展问答、Diff 与错误态的双主题对照），运行 `swift scripts/ds-validate.swift && swift build --package-path app` 与 `swift test --package-path app`。
