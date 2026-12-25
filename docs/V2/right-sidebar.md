# V2 · 右侧栏内容、交互与验收

> 2026-12-25 已完成三个阶段。按 `⌥⌘I` 或点击主窗口右上角的侧栏按钮展开。首次使用默认打开「变更 → 本会话改动」。[验收记录与复测命令](#74-验收记录与复测命令)见文末。

**定位**：激活主窗口顶栏右上角的「切换右侧栏」入口（[`Workbench.swift`](../../app/Sources/Window/Workbench.swift)），为 Sololab 提供一套持续伴随编码过程的原生工作区检视栏（Inspector）。在不打断中间 `720pt` 阅读中轴、不违背视觉减法铁律的前提下，集中承载**代码变更审阅**、**项目文件树**与**计划及会话大纲**三大核心能力，解决长对话中翻找多轮改动困难、引用工作区文件繁琐以及跨轮次定位低效的痛点。

---

## 与 ACP 约束及顶栏「摘要」的职责边界

### 1. 严格遵守 ACP 连接规则

本方案严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)：

- **零隐藏推理、零非 ACP CLI 调用**：右侧栏不发起任何 AI 模型请求，不向活跃或后台 CLI 注入任何隐藏 Prompt，也不绕过 ACP 调用任何 CLI 命令或读取 CLI 私有历史与凭据。
- **纯本地工作区只读探测 + 已接收 ACP 快照聚合**：
  - 「本会话改动」「ACP 任务计划」「子 Agent 动态」与「对话轮次大纲」100% 派生自当前 [`Conversation`](../../app/Sources/Store/Conversation.swift) 已收到的标准 ACP 事件快照与本地 SQLite 缓存记录；
  - 「Git 未提交」与「项目文件树」仅对当前会话绑定的本地工作目录执行**只读**文件系统枚举与只读 Git 查询（`git status` / `git diff` / `git check-ignore`），绝不执行 `git add`、`git checkout/restore`、`git commit` 等任何写操作，避免与正在运行的 Agent 产生并发文件改写或 `.git/index.lock` 锁冲突。

### 2. 与顶栏「摘要」Popover 的正交互补与轻联动

右侧栏与紧邻的顶栏「摘要」按钮（[会话摘要按钮与浮层方案](../V1/session-summary.md)）职责正交、互不堆叠重复仪表盘：

| 维度 | 顶栏「摘要」Popover（`⌥I`） | 右侧栏 Inspector（`⌥⌘I`） |
| --- | --- | --- |
| **交互姿态** | 瞬时锚定浮层（即看即关，完全不占主窗口布局宽度） | 持续伴随面板（默认收起，按需常驻并列或窄窗浮动抽屉） |
| **核心内容** | 项目路径与分支胶囊、Agent/模型/权限元信息、上下文水位与本会话 Token 费用、**本对话活跃后台进程识别与一键强制停止** | **变更**（本会话改动 + Git 未提交审阅）、**文件**（懒加载目录树 + 预览 + 智能引用）、**大纲**（任务计划 + 子 Agent + 轮次跳转） |
| **跨入口轻联动** | 点击板块一分支胶囊右侧的 `· N 改动` 提示时，自动收起摘要 Popover、展开右侧栏并切换至 **`变更 → Git 未提交`** 视图 | 不重复堆放 Token 账单、上下文圆环或进程终止列表，专注代码资产审阅与会话结构导航 |

---

## 一、容器形态、快捷键与窄窗自适应状态机

### 1.1 顶栏触发按钮与快捷键

替换 [`Workbench.swift`](../../app/Sources/Window/Workbench.swift) 右上角 `ToolbarItem(placement: .primaryAction)` 中的右侧栏占位回调，遵循 macOS 27 原生 Toolbar Liquid Glass 样式：

| 状态 | 触发条件 | 视觉反馈 | 交互行为 |
| --- | --- | --- | --- |
| **常规收起态** | `isRightSidebarPresented == false` | 系统图标 `sidebar.right`（`DS.Color.contentPrimary`），Tooltip：`显示右侧栏  ⌥⌘I` | 单击或按快捷键以 `DS.Motion.panel` 弹簧展开右侧栏 |
| **展开激活态** | `isRightSidebarPresented == true` | 图标高亮（`DS.Color.accent` 承载激活反馈），Tooltip：`隐藏右侧栏  ⌥⌘I` | 再次单击或按快捷键平滑收起；窄窗抽屉态下额外支持按 `Esc` 或点击画布遮罩外侧收起 |

- **快捷键注册**：在 [`ShortcutRegistry.swift`](../../app/Sources/Store/ShortcutRegistry.swift) 新增 `ShortcutAction.toggleRightSidebar`（默认 `⌥⌘I`，与左侧栏 `⌃⌘S`、会话摘要 `⌥I` 构成统一侧栏/检视快捷键族），支持在「设置 → 快捷键」中自定义并实时同步按钮 Tooltip。

### 1.2 全局状态记忆与宽度约束

- **全局持久化（[`AppSettings.swift`](../../app/Sources/Store/AppSettings.swift)）**：
  - 全局记忆右侧栏**展开/收起开关**（首次安装默认收起）、**拖拽宽度**（理想默认宽度 `280pt`，可拖拽范围 `240pt – 420pt`）与**上次选中的标签页**（首次默认 `变更`）。
  - **跨会话平滑刷新**：在左侧栏切换 `current.id` 时，右侧栏保持当前开关状态与所选标签页不变，仅平滑切换并刷新数据源，杜绝随会话切换反复弹开或收合的视觉闪烁。

### 1.3 三档窗口几何自适应状态机（兼容 `480×460` 分屏）

为同时守护 `720pt` 核心阅读中轴与 macOS 原生 `480×460` 最小分屏窗口体验，右侧栏根据窗口实时宽度自动在三种布局姿态间切换：

```mermaid
stateDiagram-v2
    [*] --> 宽屏三栏并列: 窗口宽度 ≥ 1040pt
    [*] --> 中宽左右栏互斥: 760pt ≤ 窗口宽度 < 1040pt
    [*] --> 窄窗浮动覆盖抽屉: 480pt ≤ 窗口宽度 < 760pt

    宽屏三栏并列 --> 中宽左右栏互斥: 缩窄窗口 < 1040pt（自动收起左栏，保留右栏）
    中宽左右栏互斥 --> 宽屏三栏并列: 拉宽窗口 ≥ 1040pt（恢复自动收起的左栏）
    中宽左右栏互斥 --> 窄窗浮动覆盖抽屉: 缩窄窗口 < 760pt（右栏浮于画布右侧之上）
    窄窗浮动覆盖抽屉 --> 中宽左右栏互斥: 拉宽窗口 ≥ 760pt（退回内嵌并列）
```

1. **宽屏三栏并列态（`windowWidth >= 1040pt`）**
   - 左侧栏（`240pt`）+ 中间对话画布（可用宽度 `≥ 520pt`，随窗口放大延展至 `720pt` 阅读中轴 + 呼吸留白）+ 右侧栏（`240–420pt`）并列排布，拖拽右侧栏左边缘分隔条（`resize-handle-width: 6pt`）可连续调节宽度。
2. **中宽左右栏互斥态（`760pt <= windowWidth < 1040pt`）**
   - 打开右侧栏时自动折叠左侧栏。窗口从 `800pt` 起为阅读区保留至少 `560pt`。在 `760–799pt` 之间，优先保持内嵌断点和右栏 `240pt` 的最小宽度，阅读区可用宽度为 `520–559pt`，使用紧凑排版。拉宽后自动恢复用户偏好。
   - 若用户在此宽度下手动点击展开左侧栏（或按 `⌃⌘S`），则遵循「最近手动展开优先」原则自动收起右侧栏，反之亦然。
3. **窄窗浮动覆盖抽屉态（`480pt <= windowWidth < 760pt`）**
   - 左侧栏保持自动折叠（既有 `sidebar-auto-collapse-width: 680pt` 逻辑）；
   - 右侧栏不再挤压主画布排版宽度，自动转为贴靠窗口右侧内边缘的浮动抽屉（采用 `DS.Glass.floating` / `DS.Color.surfaceRaised` 与 `DS.Shadow.popover`，宽度限制为 `min(rightSidebarWidth, windowWidth - 64pt)`），支持点击左侧对话区空白处或按 `Esc` 快速收起，确保 `480×460` 极限分屏下对话阅读与底部悬浮 `Composer` 始终完整可用。

---

## 二、顶部三标签导航与无目录降级策略

### 2.1 固定三标签结构（`变更 · 文件 · 大纲`）

右侧栏顶部采用高 `bar-top (44pt)` 的单行紧凑分段切换条（Segmented Tabs），严格遵守 [设计系统铁律](../V1/design-system-and-ux.md)（不与主窗口顶栏形成笨重双层框线，下方采用柔和滚动渐隐过渡）：

```text
╭──────────────────────────────────────────╮
│  [ 变更 3 ]    [ 文件 ]    [ 大纲 ● ]    │  ← 顶部紧凑三段式标签（仅在有数据时显示克制微标）
├──────────────────────────────────────────┤
│  （二级控制条：按当前 Tab 需最小化呈现） │  ← 变更页为「本会话 / Git 未提交」；文件页为 SearchField
│  ──────────────────────────────────────  │
│  主列表滚动区（复用 SidebarRow 紧凑行）  │
│  ...                                     │
├──────────────────────────────────────────┤
│  栏内紧凑预览区（选中文件时按需展开）    │  ← 顶部附带「宽幅查看」「外部打开」「@ 引用」快捷动作
╰──────────────────────────────────────────╯
```

- **顺序与默认页**：固定为 **`变更` → `文件` → `大纲`**。首次开启默认选中 `变更`，后续全局记忆用户的 Tab 选择。
- **克制的动态微提示**：
  - **`变更`**：仅当当前所选范围（`本会话改动` 或 `Git 未提交`）存在变更文件时，在标签文字右侧以 `DS.Typography.caption` + `.monospacedDigit()` 展示中性次级色数字（如 `变更 3`），无改动时不显示 `0`，严禁使用高饱和红底数字气泡；
  - **`文件`**：始终保持干净纯文字，不展示文件总数噪音；
  - **`大纲`**：仅当会话存在 `inProgress` 状态的任务计划步骤或正在运行的子 Agent 时，附加 `6pt` `DS.Color.accent` 静态/呼吸微圆点。

### 2.2 独立对话、非 Git 目录与失效目录降级矩阵

右侧栏在所有会话状态下**均保持可展开**，不因未绑定本地目录而禁用整栏，各数据源独立优雅降级：

| 会话工作目录状态 | `变更 → 本会话改动` | `变更 → Git 未提交` | `文件`（项目目录树） | `大纲`（计划 / 子 Agent / 轮次） |
| --- | --- | --- | --- | --- |
| **正常 Git 工作区** | 正常聚合 `ToolItem.diffs` | 正常展示工作树未提交变更 | 正常懒加载目录树 + `.gitignore` 过滤 | 正常展示 |
| **普通非 Git 本地目录** | 正常聚合 `ToolItem.diffs` | 展示安静空态：`当前目录未初始化 Git 仓库` | 正常懒加载目录树（应用内置常见产物默认过滤集） | 正常展示 |
| **独立对话（未绑定工作目录）** | 正常聚合 `ToolItem.diffs`（若有） | 展示安静空态 + `ActionButton("绑定项目目录")` 快捷入口 | 展示安静空态：`未绑定工作目录` + `ActionButton("绑定项目目录")` | 正常展示 |
| **原项目目录不可访问（`directoryMissing`）** | 正常只读展示历史 `ToolItem.diffs` | 展示警告提示：`原项目目录不可访问` + `ActionButton("重新定位目录")` | 展示警告提示：`原项目目录不可访问` + `ActionButton("重新定位目录")` | 正常只读展示历史大纲 |

---

## 三、三大核心板块详细交互与数据契约

### 3.1 板块一：代码变更审阅（`变更`）

#### 1) 顶部范围切换：`本会话改动` vs `Git 未提交`

栏顶下方提供轻量二选一范围切换条（右侧配 `IconButton("arrow.clockwise", label: "刷新变更")` 仅在 `Git 未提交` 下按需显露）：

- **`本会话改动`（默认）**：聚焦当前对话在 `Conversation.blocks` 中通过编辑工具产生的变更，即使工作区有数十个历史未提交文件，也能一眼看清「这轮 Agent 到底改了哪几个文件」。
- **`Git 未提交`**：扫描当前工作区相对 `HEAD` 的全部未提交改动（Staged + Unstaged + Untracked），完整覆盖 Agent 通过 Shell 脚本/代码生成器写入的文件及用户在外部 IDE 的同步修改。当用户从顶栏「摘要」Popover 点击 `· N 改动` 胶囊时，自动跳转并激活此范围。

#### 2) `本会话改动` 的多轮聚合算法（严禁伪造首尾净 Diff）

不同 CLI 在 ACP `tool_call_update` 中上报的 [`FileDiff`](../../core/crates/sololab-core/src/lib.rs) 粒度存在差异（例如 Antigravity 与 Codex 通常上报整文件前后文本，而 Pi 的 `edit` 工具可能仅上报被替换的局部代码片段，或 `oldText == nil`）。聚合层按规范化路径归并同一会话内的多次编辑时，严格区分以下两类情形：

1. **链式全量快照合成（Net Diff）**
   - 条件：同一路径下的编辑序列 $D_1, D_2, \dots, D_k$ 全部具备非 `nil` 的 `oldText`，且满足链式衔接不变量 $\forall i \in [1, k-1],\ D_i.\text{newText} == D_{i+1}.\text{oldText}$；
   - 行为：自动合成为单条净变更 `FileDiff(path, oldText: D_1.oldText, newText: D_k.newText)`，用 [`UnifiedDiffBuilder.lineStats`](../../app/Sources/Store/Conversation.swift) 计算净 `+added −removed`（若 $D_1.\text{oldText} == D_k.\text{newText}$，标记为 `已还原` 并置底弱化）；同时保留「按轮次查看（共 $k$ 次编辑）」展开切换。
2. **局部片段或断链快照诚实分段（Per-Step Hunks）**
   - 条件：序列中任一编辑 `oldText == nil`，或 $D_i.\text{newText} \neq D_{i+1}.\text{oldText}$；
   - 行为：**严禁**将 $D_1.\text{oldText}$ 与 $D_k.\text{newText}$ 直接做 LCS 对比（否则会把不同位置的局部片段拼成虚假删除与新增）；文件行右侧显示编辑次数（如 `2 处改动`），展开后按时间顺序分段渲染「第 $m$ 轮编辑」各自的 `UnifiedDiffBuilder` 片段，每段均可一键滚动定位至对话流对应工具行。

#### 3) `Git 未提交` 的只读探测契约

扩展 [`GitWorkspaceInspector.swift`](../../app/Sources/Features/SessionSummary/GitWorkspaceInspector.swift)，分离「轻量文件列表探测」与「按需单文件 Diff 读取」：

- **列表快照**：后台并发执行 `/usr/bin/git -C <dir> status --porcelain=v2 -z` 与 `git diff --numstat HEAD --`（超时上限 `1.5s`，随会话切换或面板关闭立即 `Task.cancel`），解析每个变更文件的相对路径、状态码（`M` 修改 / `A` 新增 / `D` 删除 / `R` 重命名 / `?` 未跟踪 / `U` 冲突）与增删行数；若某路径同时出现在 `本会话改动` 集合中，在文件名旁附带低对比度的 `本对话` 标记或微点以便交叉印证。
- **按需单文件 Diff**：仅当用户点击选中某个文件时，才异步读取该文件的 Diff 内容：
  - 已跟踪文件：执行只读 `git diff HEAD -- <relativePath>`（兼容 Staged + Unstaged 对 `HEAD` 的净差异；若 `HEAD` 尚不存在如空仓首次提交前，回退 `git diff --cached` / 工作树对比）；
  - 未跟踪新文件（`?`）：校验非二进制且文件体积 `≤ 1 MB` 后直接只读加载磁盘文本作为全新增预览；二进制文件或超大文件（`> 1 MB`）显示文件类型与大小摘要，不强行载入内存做行级渲染。

#### 4) 纯只读操作边界与四项协同动作

为彻底避免与活跃 Agent 争抢工作树引发数据损坏，右侧栏**不提供任何修改磁盘或 Git 索引的写操作**。每个变更文件行（基于 [`SidebarRow`](../../app/Sources/DesignSystem/Components/SidebarRow.swift) `density: .compact`）及预览抬头提供四项协同动作：

1. **栏内紧凑预览**：单击文件行在列表下方（或行内手风琴，高度受 `right-sidebar-inline-preview-height: 220pt` 约束）展开紧凑 Unified Diff；再次单击取消选中并收起预览；
2. **定位对话轮次**（`本会话改动` 专属）：点击定位图标平滑滚动主画布至最近一次修改该文件的工具行并短暂高亮；
3. **宽幅弹窗查看**：打开模态宽幅阅读 Sheet（支持 Unified / Split 双栏对比与框选行引用，详见第四节）；
4. **外部编辑器打开 / 引用到输入框**：支持一键复制相对路径、在外部 IDE 打开对应改动起始行，或点击 `@` 按智能分流规则将路径/行号注入 `Composer`。

---

### 3.2 板块二：项目文件树（`文件`）

#### 1) 懒加载层级树与 `.gitignore` 过滤

- **按需分层枚举**：初始仅读取工作目录顶层条目（文件夹置顶、同级按本地化自然序排列）；仅当用户点击展开某个子文件夹时才异步读取该子目录内容，内存只保留已展开路径节点，轻松应对大型仓库。
- **默认降噪过滤**：
  - 始终隐藏 `.git` 目录与 `.DS_Store`；
  - Git 仓库下默认通过批量 `git check-ignore -z --stdin` 结果缓存过滤被忽略的构建产物与依赖目录（如 `node_modules`、`app/.build`、`core/target`、`dist`、`.next`）；
  - 非 Git 普通目录下应用内置常见重型产物默认隐藏集（`node_modules`、`.build`、`target`、`DerivedData`、`__pycache__`、`.venv`）；
  - 顶部搜索框右侧提供单个 `IconButton("eye" / "eye.slash", label: "显示隐藏与被忽略文件")` 开关：开启后展示点文件（`.env.example`、`.gitignore` 等默认白名单配置文件在默认模式下即直接可见）与被忽略目录，其中被忽略项使用 `DS.Color.contentTertiary` 弱化区分。

#### 2) 顶部即时路径过滤

- 栏顶放置全视图唯一一个 [`SearchField`](../../app/Sources/DesignSystem/Components/SearchField.swift)（占位文案：`过滤文件名或路径`，严格遵守 [`SearchField.meta.swift`](../../app/Sources/DesignSystem/Components/SearchField.meta.swift) `maxLabelChars: 24` 与单视图 `maxPerView: 1` 契约）。
- 当输入非空过滤词时，列表平滑切换为**扁平相对路径模糊匹配结果**（文件名匹配优先于目录路径匹配，副标题或中间截断展示相对路径）；后台索引采用可取消的异步流式遍历，单工作区文件索引设 `20,000` 条未忽略路径安全上限，超出时温和提示缩小关键字或按目录展开。清空输入即刻恢复原目录树展开状态。

#### 3) 栏内只读源码预览

- 单击普通文本/代码文件时，在右侧栏下半区（`right-sidebar-inline-preview-height: 220pt`，可拖拽分隔条微调比例或一键收起）展示带等宽行号的只读源码预览，顶部操作条同样提供「宽幅弹窗查看」「外部编辑器打开」与「`@` 引用到输入框」；
- 单击图片媒体文件时，在预览区自适应展示高清缩略图与像素尺寸/文件大小；二进制或超 `1 MB` 文本文件仅展示类型、修改时间与体积元信息，提供「在访达中显示」与「外部打开」。

#### 4) 智能注入 `Composer`（路径引用 vs 完整附件分流）

从「变更」页或「文件」页点击 `@` 引用按钮、在预览面板框选代码行引用或拖拽文件节点进入 [`Composer`](../../app/Sources/Features/Composer/Composer.swift) 时，执行智能分流：

| 目标文件 / 操作方式 | 注入 `Composer` 的具体行为 | 设计原因 |
| --- | --- | --- |
| **工作区内代码/文本文档 → 点击 `@` 按钮** | 向 `chat.draft` 当前光标处（或末尾空格后）插入工作区相对路径文本（如 `app/Sources/Window/Workbench.swift`），自动聚焦输入框 | 四大编码 CLI 均具备直接按工作区路径精准读取文件的工具，插入相对路径避免将整份大源码重复塞入 Prompt 浪费上下文或触发 Pi 附件体积拦截 |
| **Diff / 源码预览中框选连续行 → 点击「引用选区」** | 向 `chat.draft` 插入带精确行号区间的相对路径引用（如 `app/Sources/Window/Workbench.swift:206-212`） | 让 Agent 直接锁定目标函数或变更块，无需粘贴大段易过期的代码片段 |
| **图片 / PDF / 音视频媒体 → 点击 `@` 或拖拽** | 直接调用 `Conversation.attachFiles(_:)` 加入 `chat.files` 附件预览条 | 多模态视觉/媒体内容需通过 ACP 资源/图片载荷随消息显式发送 |
| **任意文件 → 右键菜单「作为完整附件添加」或直接拖入输入框** | 调用 `Conversation.attachFiles(_:)` 加入 `chat.files` 附件预览条（当 `chat.canAttachFiles == false` 时置灰并说明原因） | 保留用户显式将整个文件内容作为附件投递的控制权，与从访达拖拽文件进输入框行为一致 |

---

### 3.3 板块三：计划与会话大纲（`大纲`）

大纲页全部派生自内存 `Conversation.blocks`，采用**按需显隐的三段式垂直布局**，无数据的上方分区完全隐藏、不留空白占位框：

```text
╭──────────────────────────────────────────╮
│  任务计划                         2 / 4  │  ← 仅当存在 PlanSnapshot 时显示；点击「全文」可开宽幅 Sheet
│   ✓ 核对现有 V2 文档结构与设计令牌       │
│   ✓ 梳理三标签与窄窗状态机               │
│   ● 编写右侧栏规划文档                   │
│   ○ 更新文档中心索引                     │
├──────────────────────────────────────────┤
│  子 Agent 动态 (1 活跃)                  │  ← 仅当本会话触发过子 Agent 时显示；点击跳转对应工具行
│   ● Codebase Researcher · 正在检索引用   │
│   ✓ Test Verifier · 已完成               │
├──────────────────────────────────────────┤
│  对话轮次 (6)                            │  ← 常驻主滚动区；当前视口所在轮次呈选中高亮态
│   #1  帮我排查启动时 ACP 握手耗时…       │
│   #2  把探针改成异步并加上超时保护  +42  │
│   #3  补充单元测试覆盖断连场景      +86  │
│  ▸#4  运行全量测试看还有没有警告     ●   │  ← 当前阅读位置 / 正在运行或待审批微标
╰──────────────────────────────────────────╯
```

1. **置顶区：最新 ACP 任务计划（无 `.plan` 块时自动隐藏）**
   - 取 `Conversation.blocks` 中最新一条 `.plan(let snapshot)`（遵循 [CLI 输出与界面适配](../V1/output-and-ui.md) 最新快照覆盖语义；若 `entries` 为空且 `markdown` 为空则自动隐藏）；
   - 标题行右侧以 `.monospacedDigit()` 显示 `completedCount / entries.count`；各步骤按 `PlanEntry.status` 显示完成勾选、进行中强调点或待办圆环；
   - 若 `snapshot.markdown` 含完整 Markdown 计划正文，标题栏右侧提供紧凑动作按钮「计划全文」，点击在模态宽幅阅读 Sheet 中舒适通读整篇计划。
2. **中部区：子 Agent 动态（无子 Agent 工具块时自动隐藏）**
   - 自动提取 `Conversation.blocks` 中包含 `subagent != nil` 或 `subagentInfo != nil` 的 [`ToolItem`](../../app/Sources/Store/Conversation.swift)，按子会话 / `toolCallId` 聚合展示角色名称（`roleLabel`）、当前执行状态与最新一步摘要（`recentSteps.last` 或 `summary`）；
   - 运行中子 Agent 显示柔和呼吸状态点；单击任意子 Agent 行平滑滚动主画布定位至该子 Agent 在对话流中的工具调用位置。
3. **主滚动区：对话轮次大纲（常驻）**
   - 基于 [`TurnGrouping.split(chat.blocks)`](../../app/Sources/Store/TurnGrouping.swift) 构建轮次目录，每轮渲染一条紧凑 [`SidebarRow`](../../app/Sources/DesignSystem/Components/SidebarRow.swift)：
     - **主标题**：提取该轮用户 `.prompt` 首行清洗后的摘要文本（无文本仅含附件时展示如 `screenshot.png 等 2 个附件`）；
     - **右侧微标**：若该轮正在执行显示运行微点；若含未决 `.pendingDecision` 显示 `DS.Color.statusPermission` 待审批提示点；若含失败工具显示 `DS.Color.statusDanger` 微标；已完成且产生代码编辑的轮次展示紧凑净改动统计（如 `+42 −8` 或编辑文件数）。
   - **主画布双向联动**：
     - **点击跳转**：单击大纲中第 $k$ 轮时，通知 [`ConversationView`](../../app/Sources/Features/FocusSession/ConversationView.swift) 将 `follow` 置为 `false`（防止流式输出期间瞬间被拉回底部），并以弹簧动画平滑 `scrollTo` 第 $k$ 个 `TranscriptTurn` 顶部；
     - **随阅读高亮**：`ConversationView` 根据当前滚动视口顶部锚点所在的 `TranscriptTurn.id` 反向同步大纲选中态（空会话尚未产生任何轮次时显示极简静默提示 `发送首条消息后生成会话大纲`）。

---

## 四、模态宽幅阅读 Sheet 与安全外部跳转

### 4.1 模态宽幅阅读 Sheet（`WorkspacePreviewSheet`）

右侧栏标准宽度（`280pt`）适合快速浏览列表与局部短改动，遇到长代码行、多文件连续审阅或整篇 Markdown 计划时，点击栏内预览条的「宽幅查看」（或选中文件按空格键 `Space`）以主窗口 `.sheet` 弹出宽幅只读阅读面板（默认尺寸 `860 × 600pt`）：

1. **三种内容模式复用同一套克制外壳**
   - **Diff 审阅模式**：顶栏支持 **Unified（单栏合并） / Split（左右双栏对照）** 一键分段切换，左上角支持在当前变更列表的相邻文件间快速切换（上一文件 / 下一文件），清晰标注 `新建`、`删除`、`无前序快照` 等状态徽标；
   - **源码阅读模式**：带等宽对齐行号、轻量关键字/注释/字符串语法高亮与栏内文本查找；
   - **计划全文模式**：复用 [`MarkdownStreamView`](../../app/Sources/Features/FocusSession/MarkdownStreamView.swift)（支持 GFM 表格、代码块、告警块与 Mermaid 图表）渲染 `PlanSnapshot.markdown`。
2. **框选代码行一键引用闭环**
   - 在 Diff（新文件侧行号）或源码阅读模式下，单击单行行号或拖拽扫过连续行号（如第 `42` 至 `68` 行），选中行区间以 `DS.Color.surfaceSelected` 高亮，底部随即浮现轻巧工具条：
     - 主操作 `ActionButton("引用 path:42-68 到对话", systemImage: "at", variant: .primary, size: .compact)`：点击后向 `chat.draft` 注入相对路径与行号区间、自动关闭 Sheet 并将输入焦点交还 `Composer`；
     - 次操作 `ActionButton("在外部编辑器打开", systemImage: "arrow.up.forward.app", variant: .secondary, size: .compact)`：直达外部 IDE 第 `42` 行；
   - 按 `Esc` 或点击右上角关闭图标即刻退出 Sheet，不打断当前对话上下文。

### 4.2 外部编辑器跳行与路径安全边界

右侧栏与宽幅 Sheet 中所有「在外部编辑器打开」「在访达中显示」及文件预览读取，**强制复用并共享 [`WorkspaceFileLink.swift`](../../app/Sources/Features/FocusSession/WorkspaceFileLink.swift) 的安全校验基础设施**：

- **防软链接目录逃逸**：所有目标路径必须先经 `resolvingSymlinksInPath().standardizedFileURL` 解析真实物理路径，严格验证其以当前会话绑定的 `canonicalWorkspaceRoot + "/"` 为前缀（拒绝根目录 `/` 及跳出工作区外的软链接文件）；
- **拦截可执行包与脚本启动器**：保留 `blockedBundleExtensions`（`.app`、`.command`、`.pkg`、`.scpt`、`.workflow` 等）与 `blockedLauncherBundleIDs`（Terminal、iTerm2、Script Editor、Ghostty、Warp 等）黑名单拦截，杜绝点击工作区内的恶意脚本文件意外触发命令执行；
- **行号定位协同**：当目标带起始行号（如变更首个 hunk 起始行或用户框选起始行）且系统检测到已安装的常用代码编辑器（Cursor / VS Code / Zed / Xcode）作为默认处理程序时，优先按安全的 URL / 参数契约定位至指定行号，否则优雅回退至 `WorkspaceFileLink.openInDefaultEditor()` 系统安全打开流程。

---

## 五、低功耗按需刷新架构

遵循 Sololab「不因辅助面板拖慢主线程或增加后台待机耗电」的工程标准，右侧栏按数据源分设两层刷新策略：

```mermaid
flowchart TB
    subgraph 内存流式层["内存流式层（零磁盘轮询）"]
        Stream["Conversation.streamRevision / blocks 更新"] --> SessionDiff["SessionChangesAggregator<br/>(本会话改动净 Diff / 分段派生)"]
        Stream --> Outline["SessionOutlineBuilder<br/>(PlanSnapshot + 子 Agent + TurnGrouping)"]
    end

    subgraph 本地文件层["本地文件层（仅右侧栏展开期按需激活）"]
        OpenState{"isRightSidebarPresented<br/>&& 有效工作目录?"}
        OpenState -->|"是"| FSEvents["WorkspaceFileWatcher<br/>(FSEvents · 400ms 防抖 · 过滤 .git/objects 噪音)"]
        OpenState -->|"否（收起 / 退后台）"| TearDown["立即停止 FSEventStream<br/>取消在途 Git / 目录扫描 Task"]
        TurnEnd["轮次完成 (running: true → false)<br/>会话切换 / 应用回前台 / 手动刷新"] --> Refresh["异步重扫活跃视图<br/>(Git 未提交列表 / 已展开目录节点)"]
        FSEvents --> Refresh
    end
```

1. **内存流式层（`本会话改动` 与 `大纲`）**
   - 直接以 `(chat.id, chat.streamRevision)` 作为缓存键按需增量派生；流式正文 token 滚动但未新增/更新 `.tool`、`.plan` 或 `.prompt` 时跳过重复 Diff 合成，确保 `60/120fps` 流式输出零掉帧。
2. **本地文件层（`Git 未提交` 与 `项目文件树`）**
   - **展开期按需挂载 `FSEvents`**：仅当 `isRightSidebarPresented == true` 且当前会话绑定了有效本地目录时，启动针对该工作目录的 `FSEventStream`（事件级过滤 `.git/objects`、`.git/logs`、`.DS_Store` 等内部噪音，并以 **`400ms` 防抖窗口**合并连续文件写入风暴，如 `pnpm install` 或分支切换）；
   - **按活跃 Tab 懒刷新**：收到防抖事件后，仅立即刷新用户当前正在查看的 Tab（例如当前停留在 `文件` Tab 时仅增量重扫已展开目录节点，切回 `变更 → Git 未提交` 时再刷 `git status`）；
   - **关键生命周期对齐**：在每轮对话结束（`current.running` 由 `true` 变 `false`）、切换当前会话或应用从后台切回前台（`NSApplication.didBecomeActiveNotification`）且右侧栏处于展开态时触发一次校准刷新；
   - **收起零开销**：一旦用户收起右侧栏或应用退入后台（`didResignActiveNotification`），立即销毁 `FSEventStream` 并取消所有在途扫描任务，实现**收起期间零文件监听、零 Git 子进程唤醒**。

---

## 六、设计系统合规与 `DESIGN.md` 令牌

### 6.1 已新增 `DESIGN.md` 尺寸令牌

尺寸令牌已在 [`DESIGN.md`](../../DESIGN.md) `roles.size` 中定义。变更主题后执行 `swift scripts/ds-theme.swift` 重新生成 `DesignTokens.generated.swift`。视图代码统一使用生成的令牌。

| 令牌名（`DESIGN.md`） | 生成属性（`DS.Size.*`） | 当前值 | 用途说明 |
| --- | --- | --- | --- |
| `right-sidebar-width` | `rightSidebarWidth` | `280` | 右侧栏首次展开的默认理想宽度 |
| `right-sidebar-min-width` | `rightSidebarMinWidth` | `240` | 右侧栏拖拽缩小的最小宽度 |
| `right-sidebar-max-width` | `rightSidebarMaxWidth` | `420` | 右侧栏拖拽拉宽的最大宽度 |
| `right-sidebar-overlay-threshold` | `rightSidebarOverlayThreshold` | `760` | 窗口宽度低于该阈值时右侧栏自动转为浮动覆盖抽屉 |
| `dual-sidebar-min-width` | `dualSidebarMinWidth` | `1040` | 允许左右两侧栏同时并列展开的最小窗口宽度 |
| `right-sidebar-inline-preview-height` | `rightSidebarInlinePreviewHeight` | `220` | 栏内底部紧凑 Diff / 源码预览区的默认高度 |
| `workspace-preview-sheet-width` | `workspacePreviewSheetWidth` | `860` | 模态宽幅代码/Diff/计划阅读 Sheet 默认宽度 |
| `workspace-preview-sheet-height` | `workspacePreviewSheetHeight` | `600` | 模态宽幅代码/Diff/计划阅读 Sheet 默认高度 |
| `inspector-reading-min-width` | `inspectorReadingMinWidth` | `520` | 三栏布局下对话画布的最小宽度 |
| `right-sidebar-overlay-inset` | `rightSidebarOverlayInset` | `64` | 浮动抽屉左侧至少保留的画布宽度 |
| `right-sidebar-preview-min-height` | `rightSidebarPreviewMinHeight` | `112` | 栏内预览的最小高度 |
| `right-sidebar-indicator` | `rightSidebarIndicator` | `6` | 任务、子 Agent 与轮次状态点的直径 |
| `workspace-preview-line-height` | `workspacePreviewLineHeight` | `20` | 代码和差异阅读器的行高 |
| `workspace-preview-gutter-width` | `workspacePreviewGutterWidth` | `56` | 可点选与拖选的行号栏宽度 |
| `workspace-preview-find-width` | `workspacePreviewFindWidth` | `240` | 源码查找框宽度 |

### 6.2 组件复用契约与视觉铁律检查表

严格遵守 [`AGENTS.md`](../../AGENTS.md) 与 `app/Sources/DesignSystem/Components/*.meta.swift` 静态校验规则：

- **`SidebarRow`**：统一承载变更文件行、目录树节点（直接使用内置 `indentation: Int` 与 `density: .compact`）及对话轮次大纲行，不在 `SidebarRow` 实例外直接附加 `.padding`、`.frame`、`.background`、`.foregroundStyle` 等被禁修饰符；
- **`SearchField`**：仅在「文件」标签页顶部放置 1 个实例，满足 `maxPerView: 1` 与占位文案 `≤ 24` 字符约束；
- **`IconButton`**：用于栏内刷新、切换隐藏文件可见性、行尾 `@` 引用、定位对话工具行、打开宽幅查看与外部编辑器，全部补齐中文 `label`（同步生成无障碍标签与 Tooltip）；
- **`ActionButton`**：用于无目录/目录失效空状态下的「绑定项目目录」「重新定位目录」以及宽幅阅读 Sheet 中「引用选区到对话」等需明确动词文案的操作；
- **消灭套娃边框与暗黑分支**：栏内分组依靠 `DS.Space.*` 留白与无描边 `DS.Color.surfaceSunken` 微底色区分，不嵌套多重 `1px` 圆角框；所有颜色均取自 `DS.Color.*` AppKit 动态语义色，零 `colorScheme == .dark` 判断；全部动态计数统一使用 `.monospacedDigit()`；动画统一走 `DS.Motion.resolved(..., reduceMotion: reduced)`。

---

## 七、模块拆分、分阶段交付与验收

### 7.1 主要实现文件

| 文件 | 职责 |
| --- | --- |
| [`DESIGN.md`](../../DESIGN.md) | 设计令牌定义和使用规则，生成 Swift 令牌和离线规范 |
| [`AppSettings.swift`](../../app/Sources/Store/AppSettings.swift) | 保存开关、宽度、标签页和显示隐藏项的偏好 |
| [`ShortcutRegistry.swift`](../../app/Sources/Store/ShortcutRegistry.swift) | 注册可改绑的 `⌥⌘I` |
| [`Workbench.swift`](../../app/Sources/Window/Workbench.swift) | 接入顶栏按钮、快捷键、侧栏和抽屉 |
| [`RightSidebarLayout.swift`](../../app/Sources/Features/RightSidebar/RightSidebarLayout.swift) | 计算三档布局、有效宽度与左栏的临时收起和恢复 |
| [`RightSidebarController.swift`](../../app/Sources/Features/RightSidebar/RightSidebarController.swift) | 协调预览、摘要跳转、会话切换及前后台任务 |
| [`RightSidebarView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarView.swift) | 承载标签栏、快捷键、宽幅面板和生命周期事件 |
| [`SessionChangesAggregator.swift`](../../app/Sources/Features/RightSidebar/SessionChangesAggregator.swift) | 按文件聚合连续快照，保留分段编辑和工具锚点 |
| [`SessionOutlineBuilder.swift`](../../app/Sources/Features/RightSidebar/SessionOutlineBuilder.swift) | 派生计划、子 Agent 和轮次，缓存会话快照 |
| [`TranscriptNavigation.swift`](../../app/Sources/Features/RightSidebar/TranscriptNavigation.swift) | 在会话与大纲间传递定位请求、工具高亮和可见轮次 |
| [`ConversationView.swift`](../../app/Sources/Features/FocusSession/ConversationView.swift) | 处理定位、暂停跟随并回传视口位置 |
| [`RightSidebarChangesTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarChangesTabView.swift) | 切换会话与 Git 范围、选择文件，提供目录绑定与重新定位操作 |
| [`RightSidebarOutlineTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarOutlineTabView.swift) | 显示计划、子 Agent、轮次状态及当前阅读位置 |
| [`RightSidebarFilesTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarFilesTabView.swift) | 承载文件树、检索、隐藏项开关与拖放 |
| [`WorkspaceFileTreeModel.swift`](../../app/Sources/Features/RightSidebar/WorkspaceFileTreeModel.swift) | 维护已展开目录缓存、可见行和检索任务 |
| [`WorkspaceDirectoryReader.swift`](../../app/Sources/Features/RightSidebar/WorkspaceDirectoryReader.swift) | 按层枚举、批量过滤忽略项，按需检索最多 20,000 个文件 |
| [`WorkspaceFileWatcher.swift`](../../app/Sources/Features/RightSidebar/WorkspaceFileWatcher.swift) | 过滤 FSEvents 噪音并合并 400ms 内的连续写入 |
| [`GitReadProcess.swift`](../../app/Sources/Features/SessionSummary/GitReadProcess.swift) | 执行可取消、有超时的只读 Git 查询，并隔离进程管道 |
| [`GitWorkspaceInspector.swift`](../../app/Sources/Features/SessionSummary/GitWorkspaceInspector.swift) | 识别仓库和分支，解析摘要改动数 |
| [`GitWorkspaceChanges.swift`](../../app/Sources/Features/SessionSummary/GitWorkspaceChanges.swift) | 解析 `status` 和 `numstat` 明细，按需读取单文件差异 |
| [`SessionSummaryPopoverView.swift`](../../app/Sources/Features/SessionSummary/SessionSummaryPopoverView.swift) | 从摘要改动数跳到「变更 → Git 未提交」 |
| [`WorkspaceFileLink.swift`](../../app/Sources/Features/FocusSession/WorkspaceFileLink.swift) | 校验工作区、链接与目标程序，构造指定行的编辑器链接 |
| [`WorkspaceReference.swift`](../../app/Sources/Features/RightSidebar/WorkspaceReference.swift) | 分流路径、行号与附件引用，校准局部片段在磁盘文件中的起始行 |
| [`WorkspacePreview.swift`](../../app/Sources/Features/RightSidebar/WorkspacePreview.swift) | 限量加载文本、图片缩略图与文件元信息 |
| [`RightSidebarPreviewView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarPreviewView.swift) | 承载紧凑预览、原生分隔条拖动和文件操作 |
| [`WorkspaceReaderModel.swift`](../../app/Sources/Features/RightSidebar/WorkspaceReaderModel.swift) | 对齐双栏差异、构造选区、源码着色和查找匹配 |
| [`WorkspaceCodeReader.swift`](../../app/Sources/Features/RightSidebar/WorkspaceCodeReader.swift) | 按视口绘制代码和差异，处理行号点击及拖选 |
| [`WorkspacePreviewSheet.swift`](../../app/Sources/Features/RightSidebar/WorkspacePreviewSheet.swift) | 承载宽幅预览、相邻文件切换、计划全文和选区引用 |

### 7.2 分阶段实施路线

1. **Phase 1：容器骨架、窄窗自适应状态机、「大纲」与「本会话改动」闭环**
   - 更新 `DESIGN.md` 令牌并运行 `swift scripts/ds-theme.swift`；
   - 完成 `Workbench` 顶栏按钮、`⌥⌘I` 快捷键、全局状态持久化及宽屏并列 / 中宽互斥 / `480×460` 窄窗覆盖抽屉三档几何状态机；
   - 交付 `大纲` Tab（ACP 任务计划置顶、子 Agent 动态、对话轮次双向滚动跳转）与 `变更 → 本会话改动`（链式净 Diff / 局部片段分段 + 栏内紧凑 Unified Diff 预览 + 跳转对话工具行）。
2. **Phase 2：「Git 未提交」联动、「文件」懒加载树、按需 FSEvents 与智能引用**
   - 扩展 `GitWorkspaceInspector` 交付 `变更 → Git 未提交` 审阅，并打通顶栏「摘要」Popover 点击 `· N 改动` 跳转右侧栏的轻联动；
   - 交付 `文件` Tab（懒加载目录树、`.gitignore` 过滤与隐藏文件开关、顶部 `SearchField` 路径模糊检索、栏内只读源码/缩略图预览）；
   - 接入右侧栏展开期 `400ms` 防抖 `FSEvents` 监听（收起即销毁）与 `@` 智能分流注入 `Composer`。
3. **Phase 3：模态宽幅阅读 Sheet、Split 双栏对比与选行引用打磨**
   - 交付 `WorkspacePreviewSheet`（Unified / Split 双栏 Diff 切换、源码语法着色、完整 Markdown 计划阅读）；
   - 完成点击/拖拽框选连续行号一键带 `path:start-end` 引用回 `Composer`，以及复用 `WorkspaceFileLink` 安全门禁跳往外部编辑器对应行号。

### 7.3 验收标准清单

- [x] **开关、持久化与窄窗自适应**　实测顶栏点击、`⌥⌘I`、改绑快捷键和 Tooltip、`Esc`、遮罩点击、左右互斥及自动恢复。重新读取隔离的偏好存储后，开关、宽度、Tab 和隐藏项偏好一致。离屏工作台覆盖 `1040 / 1039 / 840 / 800 / 760 / 759 / 660pt` 和 `480×460pt` 的最小内容区，输入框保持在画布内。
- [x] **会话差异与 Git 只读**　仅当所有前序文本存在且连续相接时合成净改动。缺失或断链时保留逐次编辑和工具锚点。用临时仓库验证已暂存、未暂存、未跟踪和首个提交前的改动，另用 NUL 分隔的样本验证重命名、删除、冲突与特殊文件名。只读查询前后索引字节和修改时间相同，无残留 `index.lock`。
- [x] **摘要联动**　点击摘要中分支旁的改动数字后，摘要关闭，侧栏切到「变更 → Git 未提交」。测试仓库的计数与列表均为 3 个文件。
- [x] **目录树与路径安全**　验证按层加载、自然顺序、忽略规则、隐藏项开关、检索取消、目录移走与重新绑定。工作区外的软链接、磁盘根目录和被禁止的包或脚本均被拒绝。单层 20,001 文件的用例分批返回结果，在 20,000 条处截断。
- [x] **预览与引用**　验证源码和图片预览、二进制和超限文件元信息、Unified / Split 对齐与行号拖选、带空格的文件拖放、草稿光标处引用及媒体和显式附件分流。对断链或无前序快照的片段，仅在请求引用或跳行时查找当前文件中的唯一匹配。无法唯一定位会提示用户，仍可引用文件路径。
- [x] **大纲双向导航**　验证空计划隐藏、最新任务与子 Agent 状态、待审批和失败微标、跳转历史提问、展开并高亮工具行、流式输出期间暂停跟随、手动滚动以及切回大纲时同步当前位置。
- [x] **生命周期与低功耗**　实测 FSEvents 合并写入风暴、应用退到后台停止、回到前台校准及关闭后不再读取。使用 macOS 进程接口采样测试进程在临时仓库内的 Git 子进程，并直接检查 FSEventStream 状态。关闭时已有的查询退出，随后写入文件并采样 2.2 秒，未观察到新的 Git 子进程。

### 7.4 验收记录与复测命令

2026-12-25 在 macOS 27.3 上完成主题同步检查、设计系统校验和 Debug、Release 构建。三轮 Debug 常规回归、两轮大目录与长文件回归，以及一轮 Release 回归均通过 40 个套件、213 项测试。Release 构建仍有一条[既有录音接口的弃用警告](../../app/Sources/Features/VoiceInput/AudioCaptureEngine.swift#L227)。

本地使用 macOS 原生离屏窗口、隔离偏好存储、ACP 快照与临时仓库。用窗口事件检查交互，用系统进程接口与监听器状态核验资源释放。外部编辑器验证覆盖路径门禁、目标程序及跳行 URL 构造，未启动用户的 IDE 或真实 Agent 会话。

| 核验范围 | 回归用例 |
| --- | --- |
| 窗口、快捷键、拖动和摘要 | [InspectorWindowTests](../../app/Tests/SololabTests/InspectorWindowTests.swift) |
| 持久化、断点、快照、流式缓存 | [RightSidebarTests](../../app/Tests/SololabTests/RightSidebarTests.swift) |
| 工具定位和阅读位置 | [InspectorNavigationTests](../../app/Tests/SololabTests/InspectorNavigationTests.swift) |
| Git、目录树和文件监听 | [GitWorkspaceChangesTests](../../app/Tests/SololabTests/GitWorkspaceChangesTests.swift) · [WorkspaceTreeTests](../../app/Tests/SololabTests/WorkspaceTreeTests.swift) · [RightSidebarLifecycleTests](../../app/Tests/SololabTests/RightSidebarLifecycleTests.swift) |
| 代码阅读、拖选、附件和路径安全 | [WorkspaceReaderTests](../../app/Tests/SololabTests/WorkspaceReaderTests.swift) · [WorkspaceReferenceTests](../../app/Tests/SololabTests/WorkspaceReferenceTests.swift) |

从仓库根目录执行日常校验和构建。

```sh
swift scripts/ds-theme.swift --check
swift scripts/ds-validate.swift && swift build --package-path app
swift test --package-path app
swift build --package-path app -c release
swift test --package-path app -c release
```

启用大目录与长文件样例，额外检查索引上限和源码、单栏、双栏的初次布局。两项环境变量仅影响测试样例的规模。

```sh
SOLOLAB_TEST_LARGE_TREE=1 SOLOLAB_TEST_READER_ROWS=20000 swift test --package-path app
```

单独测量长文件初次布局时，先按上方命令构建测试目标，再运行下方用例，避免其他窗口测试占用主线程。本机一次 Debug 实测中，20,000 行源码、单栏差异和双栏差异的首次布局分别约为 51、61 和 89 毫秒。计时包含离屏窗口挂载与等待行号栏出现，用于同机复测，不设跨设备耗时阈值。

```sh
SOLOLAB_TEST_READER_ROWS=20000 swift test --package-path app --skip-build --filter longDiffRetainsFullHeightForBothGutters
```
