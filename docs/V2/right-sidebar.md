# V2 · 右侧多标签固定工作台与浏览器式起始页方案

> **状态（2026-12-25 已完成代码重构与回归验收）**：经 `/emil-prototype` 多轮交互原型对照验证，已淘汰第一版「`280pt` 窄侧栏 + 栏底 `220pt` 小预览框 + 模态 `.sheet` 遮挡弹窗」，将**整个右侧栏重构为「内嵌固定停靠的多标签工作台面板（`RightWorkbenchPanel`）」**，落地**「浏览器式起始页（New Tab Launchpad）+ 多标签主舞台 + 内嵌可折叠工作区目录树」**一体化架构，并通过 40 个套件、214 项自动化回归测试。

**定位**：激活主窗口顶栏右上角的「切换右侧栏」入口（[`Workbench.swift`](../../app/Sources/Window/Workbench.swift)，默认快捷键 `⌥⌘I`），在左侧「对话阅读画布 + 悬浮 `Composer`」旁停靠一整块全高、固定的多标签编码工作台。开发者可在同一排标签栏中自由并列打开**工作区文件（Markdown 富文本 / 源码）**、**代码变更对比**与**计划及会话大纲**，右侧内嵌可按需折叠的项目目录树，实现边对话、边跨文件审阅与选行 `@` 引用的沉浸协同体验。

---

## 原型探索决策记录（Prototype Decision Record）

> 源自 `proto/right-sidebar` 交互原型实测结论，记录最终采纳参数与明确淘汰的方向，避免后续迭代回退或重复讨论。

### 1. 最终采纳方向：`整体多标签固定面板` + `浏览器式起始页`

- **单一顶层分栏心智**：主窗口 `detail` 区域仅划分为 **`[左：对话区]` ｜ `[右：多标签固定工作台面板]`** 两大常驻区域，由 `⌥⌘I`（或顶栏右上角 `sidebar.right` 按钮）整体控制右侧面板的展开与收起，不再拆分为「中间独立预览栏 + 最右独立侧栏」两套开关。
- **固定内嵌停靠，零浮动遮罩抽屉**：右侧面板展开期间**始终作为内嵌固定分栏停靠**；关闭全部已打开标签（`×` 或 `⌘W`）**绝不自动收起面板**，而是平稳退回面板内的「浏览器式起始页」，杜绝对话区因开关文件反复跳动。
- **浏览器式起始页统一 `+` 与空面板体验**：点击标签栏 **`+`** 直接新建并激活一个 `新标签页` Tab，与「关空全部标签」共用同一套全幅起始引导页（内置文件即时检索框、`± 变更对比` 卡片、`☰ 会话大纲` 卡片与常用/最近改动文件列表）；点选任一条目即原地将当前 `新标签页` 替换为目标标签，零额外下拉浮层干扰。
- **面板内部「主舞台 + 内嵌可折叠目录树」**：右侧面板内部顶置多标签栏，下方由左侧宽幅 `ActiveTabStage`（承载文件预览、变更对比、会话大纲或起始页）与右侧 `EmbeddedWorkspaceTree`（默认宽 `248pt`，可独立折叠与拖拽调宽）组成。
- **校准尺寸基准**：常规窗口参考宽 `1380pt`，并列态左侧对话区默认宽 `404pt`（最小 `280pt`，无硬性上限，右侧面板可一路缩窄至 `260pt` 紧凑侧栏，双击分隔条一键还原默认宽度），面板内嵌目录树默认宽 `248pt`（可拖拽范围 `168–480pt`，当右侧面板整体被拖窄至 `< 434pt` 时内嵌目录树自动无感让位收起、拉宽后自动恢复），`< 1440pt` 打开右侧面板时自动收起最左侧「历史会话栏」。

### 2. 明确淘汰的方向及原因（Rejected Options）

| 已淘汰方向 | 淘汰原因 |
| --- | --- |
| **v1 基线（栏底 `220pt` 小预览框 + 模态 `.sheet`）** | 栏底预览腰斩目录树高度且 `280×220pt` 视野极其局促；点击宽幅查看弹出模态 `.sheet` 会锁死并遮挡背后的对话与输入框，无法边看代码边追问。 |
| **中预览栏 + 右侧栏双容器分离（关空标签自动收起预览栏）** | 把工作区浏览拆成两套并列容器与两套显隐逻辑，关闭最后一个文件时中间舞台突然塌缩，导致左侧对话区宽度频繁跳变。 |
| **无标签栏单文档画布（仅靠 `← / →` 历史前进后退）** | 无法一眼平铺展示已打开的多份文件与功能页，跨 3 个以上文件及变更页来回比对时缺乏空间锚点。 |
| **对话优先浮动覆盖抽屉（Slide-Over 半遮挡层）** | 浮动层遮挡主画布留白且引入「浮动态 vs 固定并列态」双重状态负担，违背固定编码工作台的确定性。 |
| **点击 `+` 弹出小型下拉菜单（Popover 新建菜单）** | 下拉浮层视野狭窄，且导致「点 `+` 新建」与「关空标签后的空面板」分裂为两套不同交互，不如浏览器式起始页开阔统一。 |

---

## 与 ACP 约束及顶栏「摘要」的职责边界

### 1. 严格遵守 ACP 连接规则

本方案严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)：

- **零隐藏推理、零非 ACP CLI 调用**：右侧面板不发起任何 AI 模型请求，不向活跃或后台 CLI 注入任何隐藏 Prompt，也不绕过 ACP 调用普通 CLI 命令或读取 CLI 私有历史与凭据。
- **纯本地工作区只读探测 + 已接收 ACP 快照聚合**：
  - 「本会话改动」「ACP 任务计划」「子 Agent 动态」与「对话轮次大纲」100% 派生自当前 [`Conversation`](../../app/Sources/Store/Conversation.swift) 已收到的标准 ACP 事件快照与本地 SQLite 缓存记录；
  - 「工作区文件树」与「Git 状态 / 未提交变更」仅对当前会话绑定的本地工作目录执行**只读**文件系统枚举与只读 Git 查询（`git status` / `git diff` / `git check-ignore`），绝不执行 `git add`、`git checkout/restore`、`git commit` 等任何写操作，避免与活跃 Agent 争抢工作树或触发 `.git/index.lock` 锁冲突。

### 2. 与顶栏「摘要」Popover 的正交互补与轻联动

| 维度 | 顶栏「摘要」Popover（`⌥I`） | 右侧多标签固定工作台（`⌥⌘I`） |
| --- | --- | --- |
| **交互姿态** | 瞬时锚定浮层（即看即关，不占主窗口布局宽度） | 持续伴随固定分栏（默认收起，按 `⌥⌘I` 内嵌停靠展开，不随标签关空自动消失） |
| **核心内容** | 项目路径与分支胶囊、Agent/模型/权限元信息、上下文水位与 Token 费用、**本对话活跃后台进程识别与一键强制停止** | **浏览器式起始页**、**文件预览标签**（Markdown 富文本 / 源码）、**变更对比标签**（会话净改动 / Git 未提交）、**会话大纲标签** + **内嵌可折叠工作区目录树** |
| **跨入口轻联动** | 点击分支胶囊右侧的 `· N 改动` 时，自动收起摘要 Popover、展开右侧固定面板，并打开/激活 **`± 变更对比`（定位至 `Git 未提交`）** 标签页 | 不重复堆放 Token 账单、上下文圆环或进程终止列表，专注文件阅读、代码变更审阅与会话结构导航 |

---

## 一、容器拓扑、全局记忆与四档纯内嵌窗口自适应

### 1.1 整体面板解剖结构

当右侧工作台处于展开态且窗口位于常规桌面宽度（`< 1440pt`）时，最左侧「历史会话栏」自动收起让位，形成左右清晰分舱的固定工作台：

```text
╭─────────────────────────────┬─────────────────────────────────────────────────────────────────╮
│ ● ● ● [◧] [📝] 会话标题 [📄][◨] │ [M↓ CHANGELOG.md ×] [± 变更对比 4 ×] [Sw Workbench.swift ×] [+] [⤢] │
├─────────────────────────────┼───────────────────────────────────────────┬─────────────────────┤
│                             │ Sololab-Swift › M↓ CHANGELOG.md           │ 工作区        👁  ↻ │
│      对话阅读画布            │                     [预览|原始文本] @ ↻ ☵ │ [🔍 筛选文件…     ] │
│  （自适应阅读宽度 + 留白）   ├───────────────────────────────────────────┤ 📂 Sololab-Swift    │
│                             │                                           │   📁 .github        │
│      qianyu，您好！         │   SoloLab 更新日志                         │   📁 app            │
│      今天想构建什么？        │                                           │   📁 core           │
│                             │   0.2.3 (2026-12-24)                      │   📁 docs           │
│                             │   新增                                    │   📁 scripts        │
│  ╭───────────────────────╮  │   • 刘海栏的额度进度条常驻显示周期…        │   ◆ .gitignore      │
│  │ 随时提问，@ 可提及…    │  │                                           │   M↓ AGENTS.md      │
│  │ + Gemini Carbon   [↑] │  │   改进                                    │ ▓ M↓ CHANGELOG.md   │
│  ╰───────────────────────╯  │   • 右侧剩余额度与左侧 Token 统计对齐…     │   M↓ DESIGN.md    ● │
│                             │                                           │   {} ds-baseline…   │
╰─────────────────────────────┴───────────────────────────────────────────┴─────────────────────╯
   ↑ 左侧：对话区（含专属 52pt 顶栏） ↑ 右侧整体：全高多标签固定工作台面板（分隔线直通窗口最顶边 y=0）
     ├─ 顶栏右端固定「摘要 + 右侧栏开关」├─ 顶栏（52pt 贴齐窗口顶边）：多标签栏 + [+] + 最大化/还原
     └─ 默认宽 404pt，可拖拽调宽       ├─ 左主区：当前激活标签舞台（关光标签保留浏览器式起始页）
                                       └─ 右子栏：内嵌可折叠工作区目录树（点 [☵] 随时收合，默认 248pt）
```

- **全高直通分屏顶栏架构（彻底消灭双层顶栏）**：
  - 主窗口采用 `.windowStyle(.hiddenTitleBar)` + `.ignoresSafeArea(.container, edges: .top)`，主分屏分隔条从窗口最顶边（`y = 0`）一贯到底；
  - **左侧对话舱专属 `52pt` 顶栏**：保留原生红绿灯与 `NavigationSplitView` 侧栏折叠圆钮安全间距（`collapsed-sidebar-title-inset: 136pt`，全屏态 `56pt`），左侧放新建独立聊天与当前会话标题/项目名，**右侧紧贴主分屏线放置「会话摘要」与「显示/隐藏右侧栏（`⌥⌘I`）」**；收起右侧面板时它们自然位于窗口右上角，展开右侧面板时随对话舱平滑退至分屏线左侧；
  - **右侧工作台 `52pt` 顶栏直贴窗口上沿**：`RightWorkbenchPanel` 的多标签条直接占据窗口右半部最顶层 `52pt` 高度（无需在上方留出空白系统工具栏），两侧顶栏空白区均接入原生 `NSWindow.performDrag` 与双击缩放手势。
- **面板最大化快捷专注态**：
  - 右侧面板标签栏最右端提供 `IconButton`（「最大化右侧工作台 / 还原分栏」）：开启后临时隐藏左侧对话分栏，让右侧多标签舞台（如 Split 双栏大 Diff 或长篇 Markdown 设计文档）独占全窗口宽度；再次点击或按 `⌥⌘I` 立即还原左右分栏。

### 1.2 全局持久化与跨会话隔离策略

- **全局偏好记忆（[`AppSettings.swift`](../../app/Sources/Store/AppSettings.swift)）**：
  - `isRightSidebarPresented: Bool`：右侧多标签工作台整体开关（首次安装默认 `false` 收起）；
  - `conversationSplitWidth: Double`：右侧工作台展开时左侧对话分栏宽度（默认 `404pt`，最小 `280pt`，移除人为上限，仅保留右侧面板最小 `260pt` 边界）；
  - `embeddedTreeWidth: Double`：面板内嵌工作区目录树宽度（默认 `248pt`，可拖拽范围 `168pt – 480pt`）；
  - `isEmbeddedTreePresented: Bool`：内嵌工作区目录树显隐偏好（首次默认 `true` 展开）；
  - `showHiddenWorkspaceFiles: Bool`：显示隐藏点文件与 `.gitignore` 忽略项开关（默认 `false`）。
- **跨会话平滑切换契约**：
  - 在左侧栏切换 `current.id` 时，右侧面板保持当前展开/收起状态与分栏比例不变；
  - **同工作目录会话切换**：保留所有已打开的文件预览标签；若已打开 `± 变更对比` 或 `☰ 会话大纲` 标签，自动无感刷新为新会话的改动与大纲快照；
  - **跨工作目录（或切往未绑定目录独立对话）**：自动清空属于旧工作目录的文件预览标签（防止跨项目文件误引用），保留功能标签或平滑回落至新会话对应的**浏览器式起始页**。

### 1.3 四档纯内嵌窗口几何自适应状态机（零浮动遮罩抽屉，兼容 `480×460`）

为彻底兑现「展开期间始终内嵌固定停靠、不使用浮动遮罩抽屉」的交互原则，同时严守 macOS `480×460` 最小分屏窗口可用性，布局引擎（[`RightSidebarLayout.swift`](../../app/Sources/Features/RightSidebar/RightSidebarLayout.swift)）在右侧面板展开时按窗口宽度执行四档纯内嵌分级折叠：

```mermaid
stateDiagram-v2
    [*] --> 超宽全展态: windowWidth ≥ 1440pt
    [*] --> 常规黄金工作台: 960pt ≤ windowWidth < 1440pt
    [*] --> 紧凑双栏并列态: 720pt ≤ windowWidth < 960pt
    [*] --> 极窄单舱最大化态: 480pt ≤ windowWidth < 720pt

    超宽全展态 --> 常规黄金工作台: 缩窄 < 1440pt（自动收起最左历史会话栏）
    常规黄金工作台 --> 超宽全展态: 拉宽 ≥ 1440pt 或收起右侧面板（恢复左历史会话栏偏好）
    常规黄金工作台 --> 紧凑双栏并列态: 缩窄 < 960pt（自动折叠面板内嵌目录树，保留对话+标签舞台）
    紧凑双栏并列态 --> 极窄单舱最大化态: 缩窄 < 600pt（右侧面板自动内嵌最大化，一键切回对话）
```

1. **超宽屏全展态（`windowWidth >= 1440pt`）**
   - `左历史会话栏 (240pt)` + `对话区 (≥ 280pt)` + `右侧工作台［标签主舞台 (≥ 260pt) + 内嵌目录树 (248pt)］` 同时内嵌并存；用户仍可随时按 `⌃⌘S` 手动收起左历史会话栏，或自由拖拽主分隔条将右侧工作台缩窄至 `260pt`。
2. **常规桌面黄金工作台态（`960pt <= windowWidth < 1440pt`）**
   - 打开右侧面板时**自动临时收起最左侧「历史会话栏」**（待按 `⌥⌘I` 关闭右侧面板或窗口拉宽至 `≥ 1440pt` 时自动恢复用户原本的左栏偏好），呈现 **`[对话区 (≥ 280pt)] + [标签主舞台 (≥ 260pt)] + [内嵌目录树 (168–480pt)]`** 的自由伸缩编码工作台；
   - 当用户向右拖拽主分屏线使右侧面板实际宽度 `< 434pt`（`260 + 168 + 6`）时，面板内部的 `内嵌目录树` 自动无感折叠让位（不覆盖用户的目录树开启偏好），让右侧面板可顺滑缩至 `260pt`；拉宽回 `≥ 434pt` 或点击次级栏目录树按钮即自动展开恢复。
3. **紧凑双栏并列态（`600pt <= windowWidth < 960pt`）**
   - 左历史会话栏与面板内部的 `内嵌目录树` 默认自动收起，主窗口保持干净的 **`[左：对话区 (≥ 280pt)] + [右：多标签主舞台 (≥ 260pt)]`** 左右固定分栏；若用户在 `≥ 800pt` 窗口主动将右侧面板拉宽至 `≥ 514pt` 或点击次级栏目录树开关，仍可按需唤出内嵌目录树。
4. **极窄单舱内嵌最大化态（`480pt <= windowWidth < 600pt`，兼容 `480×460` 分屏）**
   - 窗口总宽不足以左右并排容纳对话区与代码阅读器；此时若右侧面板处于开启态，自动进入**内嵌最大化态**（占满 `detail` 区域，无半透明黑底遮罩、无浮动抽屉），标签栏显著展示「切回对话（`⌥⌘I`）」动作按钮，确保 `480×460` 极限窗口下阅读代码与返回对话输入均完整顺畅、零溢出裁切。

---

## 二、多标签体系与「浏览器式起始页」核心交互

### 2.1 标签页类型与生命周期契约（`RightWorkbenchTab`）

同一排标签栏（`Tab Strip`）统一调度以下四类标签实体：

| 标签类型 | 图标与标题样式 | 实例规则 | 核心职责 |
| --- | --- | --- | --- |
| **浏览器式起始页（`.newTab`）** | `+ 新标签页`（正体） | 点 `+` 新建（若当前已激活空白 `.newTab` 则直接聚焦其搜索框，不重复堆叠空白页） | 聚合文件即时检索、`± 变更对比` 入口卡、`☰ 会话大纲` 入口卡与常用/最近改动文件列表；**选定目标后原地替换为目标标签** |
| **工作区文件标签（`.file(path)`）** | `[语义文件图标] 文件名`（重名时附父目录区分；**未固定临时预览为斜体 `.italic()`，常驻为正体**） | 单工作区路径唯一（已开则直接激活）；全局最多同时存在 **1 个**斜体临时预览文件标签 | 承载 Markdown 富文本预览/原始文本、源码高亮阅读与页内查找、单文件就地变更对比、图片与元信息查看 |
| **变更对比标签（`.changes`）** | `± 变更对比` + 改动文件数微标（正体常驻） | 全局单实例（已开则直接激活并切至目标范围） | 宽幅审阅 `本会话改动` 与 `Git 未提交` 文件集合，支持 `Unified / Split` 双栏对照、多轮编辑分段检视与定位对话工具行 |
| **会话大纲标签（`.outline`）** | `☰ 会话大纲` + 进行中微点或计划进度（正体常驻） | 全局单实例（已开则直接激活） | 宽幅展示最新 ACP 任务计划（含完整 Markdown 计划正文）、子 Agent 实时动态与对话轮次双向滚动定位 |

#### 临时预览（斜体）与常驻固定（正体）流转规则

1. **单击快速扫读不攒垃圾标签**：在内嵌目录树**单击**文件行时，若该文件尚未打开且当前并非停留在 `.newTab`，则原地复用当前唯一的斜体临时预览 `.file` 标签加载新文件（若当前正停留在 `.newTab`，则直接将该 `.newTab` 原地替换为常驻文件标签）。
2. **四种动作晋升为常驻标签**：① 在内嵌目录树**双击**文件行；② **双击**标签栏上的斜体标签标题；③ 右键标签选择「固定标签页」；④ 在该文件内执行了**行号框选 `@` 引用**或 **`⌘F` 页内查找**。
3. **标签关闭与空面板守恒**：
   - 支持点击标签右侧 `×`、快捷键 `⌘W`（当焦点位于右侧工作台内时，或通过标签右键菜单「关闭」「关闭其他标签页」「全部关闭」）关闭标签；
   - 关闭当前激活标签后自动就近激活右侧或左侧相邻标签；
   - **当最后一个标签被关闭时，`RightWorkbenchPanel` 保持固定展开，主舞台立即呈现「浏览器式起始页」**。

---

### 2.2 浏览器式起始页（`NewTabLaunchpad`）设计

当用户首次展开右侧工作台、点击标签栏 `+` 按钮或关闭全部标签时，主舞台渲染清爽无压迫感的起始页（最大内容版心 `560pt` 居中）：

```text
╭──────────────────────────────────────────────────────────╮
│  打开功能或文件标签                                      │
│  在同一排标签栏并列打开代码文档、变更对比或会话大纲      │
│                                                          │
│  [ 🔍 输入文件名或路径快速打开标签…                   ]  │
│                                                          │
│  ╭────────────────────────╮  ╭────────────────────────╮  │
│  │ ± 变更对比      4 文件 │  │ ☰ 会话大纲    计划 2/4 │  │
│  │ 审阅本会话净改动与 Git │  │ 查看 ACP 任务计划、子  │  │
│  │ 未提交 Unified / Split │  │ Agent 与轮次快速跳转   │  │
│  ╰────────────────────────╯  ╰────────────────────────╯  │
│                                                          │
│  最近改动与常用文件                                      │
│   Sw  app/Sources/Window/Workbench.swift       +42  −26  │
│   M↓  CHANGELOG.md                             +18   −4  │
│   M↓  DESIGN.md                                +14   −8  │
│   M↓  AGENTS.md                                          │
╰──────────────────────────────────────────────────────────╯
```

1. **即时文件快速检索框（`SearchField`）**：
   - 点击 `+` 新建标签页时自动聚焦该检索框；
   - 输入非空关键字时，下方列表实时切换为工作区模糊匹配文件结果（复用 `WorkspaceDirectoryReader` `20,000` 条索引上限与取消机制），按回车或单击任一结果即原地打开该文件标签。
2. **双功能入口卡（无框 `DS.Color.surfaceSunken` 圆角卡）**：
   - **`± 变更对比` 卡**：实时展示当前会话改动数或 Git 未提交文件数摘要，单击原地打开/跳转至 `.changes` 标签页；
   - **`☰ 会话大纲` 卡**：实时展示任务计划完成进度（如 `计划 2/4`）或对话轮次数（如 `6 轮对话`），单击原地打开/跳转至 `.outline` 标签页。
3. **最近改动与顶层常用文件区**：
   - 优先列出当前会话产生过编辑（`session.changes`）与 Git 未提交改动（`git.files`）的文件（附 `+added −removed` 统计），不足时补充工作区根目录常用文档（如 `README.md`、`CHANGELOG.md`、`DESIGN.md`、`AGENTS.md`）；
   - 若当前会话为**未绑定目录的独立对话**或**原目录失效**，此区域优雅替换为安静引导提示与 `ActionButton("绑定项目目录")` / `ActionButton("重新定位目录")`（此时仍可正常点击上方 `☰ 会话大纲` 或查看历史会话内 `ToolItem.diffs`）。

---

### 2.3 文件预览标签页（Markdown 富文本 / 源码 / 就地 Diff / 选行引用）

每个文件预览标签顶部设高 `38pt` 的次级工具条：左侧为**层级面包屑**（如 `Sololab-Swift › docs › V2 › M↓ right-sidebar.md`，空间不足时自动折叠中间目录，悬停显示全路径），右侧为**上下文感知模式切换器**与极简动作簇（`@` 引用到对话、在外部编辑器打开、刷新文件、章节目录 TOC、折叠/展开内嵌目录树）：

1. **Markdown 文档（`.md` / `.markdown` / `.mdx`）**
   - 次级栏右侧提供 **`[预览 | 原始文本]`**（若该文档存在未提交改动，扩展为 **`[预览 | 原始文本 | 变更对比]`**），**默认选中 `预览`**：
     - **`预览` 模式**：复用 [`MarkdownStreamView`](../../app/Sources/Features/FocusSession/MarkdownStreamView.swift)（注入 `.environment(\.markdownWorkspaceRoot, controller.root)`），完整渲染多级标题、列表、语法高亮代码块、GFM 表格、Alerts 告警块与 Mermaid 图表；正文中指向当前工作区内其他文件的安全相对链接点击后直接在右侧面板新开/切换对应文件标签；次级栏附带**章节目录（TOC）**弹出按钮，一键平滑滚动至任意 `H1–H3` 标题；
     - **`原始文本` 模式**：切换至 [`WorkspaceSourceReader`](../../app/Sources/Features/RightSidebar/WorkspaceCodeReader.swift)，提供等宽对齐行号、`⌘F` 页内查找与行号框选引用。
2. **代码与配置源文件（`.swift` / `.rs` / `.ts` / `.json` / `.toml` / `.yaml` 等）**
   - 默认以 `WorkspaceSourceReader` 打开（基于 `WorkspaceWindowedRows` 视口窗口化渲染，20,000 行大文件保持满帧滚动，支持关键字/字符串/注释/数字语义着色与 `⌘F` 页内查找）；
   - 若该文件在当前会话或 Git 工作树中存在改动，次级栏自动显露 **`[原始文本 | 变更对比]`**，无需另开变更页即可就地切 `Unified / Split` 核对差异。
3. **图片媒体与二进制 / 超 `1 MB` 大文件**
   - 图片（`.png` / `.jpg` / `.webp` / `.svg` 等）经 ImageIO 方向校准缩略加载，自适应居中展示并显示像素尺寸与体积（遵循 `emil-surfaces` 规范加 `1px` 低透明度内轮廓边）；
   - 二进制或超 `1 MB` 文件仅展示文件类型、大小与修改时间摘要，提供「在访达中显示」与「在外部应用中打开」。
4. **并列态连续行号框选 `@` 引用闭环（不关闭当前标签）**
   - 在 `原始文本` 或 `变更对比`（新文件侧行号）中单击单行行号或通过 AppKit `WorkspaceGutterTracker` 拖拽连续行号（如 `24–38` 行），底部浮现轻巧操作条：
     - 主操作 `ActionButton("引用选区到对话", systemImage: "at", variant: .primary, size: .compact)`：点击后直接向左侧并列可见的 `Composer` 光标处注入 `app/Sources/Window/Workbench.swift:24-38` 并聚焦输入框，**保持当前预览标签不关闭**，支持边读边连续引用多段代码；
     - 次操作 `ActionButton("在外部编辑器打开", systemImage: "arrow.up.forward.app", variant: .secondary, size: .compact)`：复用 [`WorkspaceFileLink.swift`](../../app/Sources/Features/FocusSession/WorkspaceFileLink.swift) 安全校验（防软链接逃逸、拦截 `.app`/`.command`/终端启动器黑名单）直达外部 IDE 指定起始行。

---

### 2.4 功能标签页一：`± 变更对比`（宽幅代码审阅）

将原第一版挤在 `280pt` 窄列表里的变更板块升级为完整的宽幅标签页：

1. **次级控制条**：
   - 左侧切换 **`本会话改动`（默认）** 与 **`Git 未提交`**，旁附刷新按钮；
   - 右侧切换 **`Unified | Split`** 单双栏对比排版、定位对话工具行按钮，以及「打开完整源文件标签」快捷按钮。
2. **数据严谨性与文件切换**：
   - **`本会话改动` 多轮聚合规则**：严格区分**链式全量快照合成（Net Diff）**（全部含非空 `oldText` 且 $D_i.\text{newText} == D_{i+1}.\text{oldText}$ 时合成为净 Diff，支持一键切换「按轮次查看（共 $k$ 次编辑）」；若首尾相同标为 `已还原` 弱化）与**局部片段/断链诚实分段（Per-Step Hunks）**（严禁首尾强行对比伪造 Diff，按编辑轮次分段展示并各自配对话定位锚点）；
   - **`Git 未提交` 只读探测**：后台并发执行带 `1.5s` 超时与管道隔离的只读 `git status --porcelain=v2 -z` 与 `git diff --numstat HEAD --`，按需读取选中文件的 `git diff HEAD -- <path>`（未跟踪小文本文件按全新增渲染）；
   - 次级栏下方提供紧凑的**变更文件横向胶囊条**（或自适应左侧紧凑文件列 + 右侧宽幅 `WorkspaceDiffReader`），点击切换不同改动文件，并在下方直接以全宽渲染 Unified 或左右独立横滚的 Split 双栏对比，同样支持新文件侧行号拖选 `@` 引用回左侧 `Composer`。

---

### 2.5 功能标签页二：`☰ 会话大纲`（计划全文 + 子 Agent + 轮次导航）

全部派生自内存 `Conversation.blocks`，在宽幅舞台（最大阅读版心 `680pt`）内从容排布按需显隐的三大分区：

1. **最新 ACP 任务计划区（无有效 `.plan` 块时自动隐藏）**：
   - 展示最新 `PlanSnapshot` 的完成进度（`completedCount / entries.count`）与各步骤状态图标；
   - 若 `snapshot.markdown` 含有完整计划正文，直接在卡片下方可展开使用 `MarkdownStreamView` 舒适通读全文（无需再弹模态 Sheet）。
2. **子 Agent 动态区（无子 Agent 调用时自动隐藏）**：
   - 聚合含 `subagent` / `subagentInfo` 的工具块，展示子 Agent 角色、运行中柔和呼吸点与最新步骤摘要；单击任意子 Agent 行平滑滚动左侧对话画布并高亮对应工具行。
3. **对话轮次目录区（常驻）**：
   - 基于 [`TurnGrouping.split(chat.blocks)`](../../app/Sources/Store/TurnGrouping.swift) 构建轮次列表，展示轮次序号 `#k`、用户提问首行摘要及右侧状态微标（运行中、待审批 `DS.Color.statusPermission`、工具失败 `DS.Color.statusDanger` 或该轮代码改动统计）；
   - **双向联动**：单击第 $k$ 轮通知左侧 [`ConversationView`](../../app/Sources/Features/FocusSession/ConversationView.swift) 暂停流式自动滚底并平滑滚动至该轮顶部；左侧手动滚动阅读时实时反向高亮大纲中的当前可见轮次（若此时面板处于最大化态，点击跳转轮次时自动退出最大化还原左右分栏，以便立即看到定位后的对话位置）。

---

## 三、面板内嵌可折叠工作区目录树（`EmbeddedWorkspaceTree`）

位于 `RightWorkbenchPanel` 下半部右侧，可通过任意标签次级栏最右端的分栏目录图标一键折叠或展开，左边缘配 `6pt` `InspectorResizeHandle` 连续调节宽度：

1. **标题行与即时筛选框**：
   - 顶部紧凑标题行：左侧 `工作区` 标签，右侧放置 `eye` / `eye.slash`（切换显示隐藏点文件与 `.gitignore` 忽略项）与 `arrow.clockwise`（手动刷新目录树与 Git 状态）；
   - 下方放置 `SearchField("筛选文件…", text: $tree.query)`：输入非空词时平滑切换为扁平相对路径模糊匹配结果（上限 `20,000` 条未忽略文件，支持异步流式返回与即时取消）；清空即恢复原目录展开态。
2. **默认展开项目根目录与分层懒加载**：
   - 顶层展示当前工作区根文件夹节点（如 `📂 Sololab-Swift`，默认展开），其下按「文件夹置顶、同级自然序」按需分层枚举，内存仅保留已展开目录分支；
   - 默认隐藏 `.git`、`.DS_Store` 及被 `.gitignore` 忽略的构建产物（非 Git 目录套用内置常见产物隐藏集），但默认直接展示 `.gitignore`、`.env.example`、`.editorconfig` 等白名单开发配置文件。
3. **语义化文件类型图标体系（`WorkspaceFileIcon`）**：
   - 基于扩展名与特殊文件名渲染高辨识度、低饱和语义微标（全部颜色取自 `DS.Color.*` 动态令牌）：
     - Markdown（`.md` / `.mdx`）：蓝色 `M↓` 微标（`DS.Color.folderBlue`）；
     - 配置与数据（`.json` / `.yaml` / `.yml` / `.toml`）：琥珀橙 `{}` 微标（`DS.Color.folderOrange`）；
     - Git 配置（`.gitignore` / `.gitattributes` / `.gitmodules`）：红色菱形/分支微标（`DS.Color.folderRed`）；
     - 代码源文件（`.swift` / `.rs` / `.ts` / `.js` / `.py` / `.sh`）：对应语言/代码符号微标；
     - 图片与媒体：媒体图标（`DS.Color.folderPurple`）；
     - 文件夹：折叠 `folder` / 展开 `folder.fill`（被忽略项整行降为 `DS.Color.contentTertiary`）。
4. **文件树内联只读 Git 状态微点**：
   - 共享后台只读 `GitWorkspaceInspector` 状态字典，在存在未提交变更的文件行尾静默展示 `6pt` 状态微点：
     - 新增 / 未跟踪（`A` / `?`）：`DS.Color.statusSuccess`；
     - 已修改 / 重命名（`M` / `R`）：`DS.Color.statusWarning`；
     - 冲突 / 删除（`U` / `D`）：`DS.Color.statusDanger`；
     - 当某个**处于折叠状态**的父目录内部包含未提交变更文件时，在该目录行尾显示低对比度汇总微点。
5. **交互手势与智能注入 `Composer`**：
   - **单击文件行**：以斜体临时预览标签在左侧主舞台打开（若当前处于 `.newTab` 起始页则原地替换为常驻文件标签）；
   - **双击文件行**：打开并直接固定为常驻文件标签；
   - **点击行尾 `@`、右键菜单或拖入左侧 `Composer`**：工作区代码/文本文件插入相对路径文本；图片/PDF/音视频或右键显式选择「作为完整附件添加」则调用 `Conversation.attachFiles(_:)` 加入附件预览条。

---

## 四、低功耗按需刷新生命周期

```mermaid
flowchart TB
    subgraph 内存流式层["内存流式层（零磁盘轮询）"]
        Stream["Conversation.streamRevision / blocks 更新"] --> SessionDiff["SessionChangesAggregator<br/>(本会话改动净 Diff / 分段派生)"]
        Stream --> Outline["SessionOutlineBuilder<br/>(PlanSnapshot + 子 Agent + TurnGrouping)"]
    end

    subgraph 本地文件层["本地文件层（仅右侧工作台展开期按需激活）"]
        OpenState{"isRightSidebarPresented<br/>&& 应用处于前台 && 有效工作目录?"}
        OpenState -->|"是"| FSEvents["WorkspaceFileWatcher<br/>(FSEvents · 400ms 防抖 · 过滤 .git/objects 噪音)"]
        OpenState -->|"否（收起 / 退后台）"| TearDown["立即停止 FSEventStream<br/>取消在途 Git / 目录扫描 Task"]
        TurnEnd["轮次完成 (running: true → false)<br/>会话切换 / 应用回前台 / 手动刷新"] --> Refresh["增量刷新内嵌目录树 + Git 状态字典 + 已打开文件标签"]
        FSEvents --> Refresh
    end
```

1. **内存流式层**：直接以 `(chat.id, chat.streamRevision)` 增量缓存，正文纯文本流式吐字期间跳过重复 Diff 合成，确保流式渲染满帧零卡顿。
2. **本地文件层**：
   - 仅当 `isRightSidebarPresented == true`、应用处于前台且当前会话绑定有效本地目录时启动 `400ms` 防抖 `FSEvents`；
   - 收到变更目录事件后，增量刷新已展开的目录树分支、后台只读 Git 状态字典，并对当前已打开且受影响的文件标签执行无感热刷新（若文件内容未变则保持原滚动位置与行选区不重置）；
   - 一旦按 `⌥⌘I` 收起右侧工作台或应用退入后台（`didResignActiveNotification`），立即销毁 `FSEventStream` 并取消所有在途 Git 子进程，实现**收起与后台期间零监听、零子进程唤醒**。

---

## 五、设计系统合规与 `DESIGN.md` 令牌调整

### 5.1 `DESIGN.md` 尺寸令牌修订清单

清理第一版栏底 `220pt` 预览框与模态 `.sheet` 专属令牌，替换为右侧多标签固定工作台令牌（修改 `DESIGN.md` 后运行 `swift scripts/ds-theme.swift` 重新生成）：

| 状态 | 令牌名（`DESIGN.md`） | 生成属性（`DS.Size.*`） | 目标值 | 用途说明 |
| --- | --- | --- | --- | --- |
| **移除** | `right-sidebar-inline-preview-height` | `rightSidebarInlinePreviewHeight` | — | 已废弃的栏底 220pt 迷你预览框高度 |
| **移除** | `right-sidebar-preview-min-height` | `rightSidebarPreviewMinHeight` | — | 已废弃的栏底迷你预览框最小高度 |
| **移除** | `workspace-preview-sheet-width` | `workspacePreviewSheetWidth` | — | 已废弃的模态宽幅 `.sheet` 宽度 |
| **移除** | `workspace-preview-sheet-height` | `workspacePreviewSheetHeight` | — | 已废弃的模态宽幅 `.sheet` 高度 |
| **移除** | `right-sidebar-overlay-threshold` / `right-sidebar-overlay-inset` | `rightSidebarOverlayThreshold` / `rightSidebarOverlayInset` | — | 已废弃的浮动遮罩抽屉断点与留白 |
| **新增** | `four-column-min-width` | `fourColumnMinWidth` | `1440` | 允许左历史会话栏 + 对话区 + 右侧工作台（含目录树）全展的最小窗口宽度 |
| **新增** | `embedded-tree-auto-collapse-width` | `embeddedTreeAutoCollapseWidth` | `960` | 窗口低于该宽度时默认自动折叠右侧工作台内部的内嵌目录树 |
| **新增** | `right-panel-maximize-threshold` | `rightPanelMaximizeThreshold` | `600` | 窗口低于该宽度（如 `480×460` 分屏）且右侧面板开启时自动进入内嵌最大化态 |
| **新增** | `conversation-split-default-width` | `conversationSplitDefaultWidth` | `404` | 右侧工作台展开时，左侧对话分栏的默认理想宽度（双击主分隔条恢复） |
| **新增** | `conversation-split-min-width` | `conversationSplitMinWidth` | `280` | 右侧工作台展开时，左侧对话分栏（含悬浮 Composer）的最小拖拽宽度（无硬上限） |
| **新增** | `right-panel-min-width` | `rightPanelMinWidth` | `260` | 右侧多标签工作台（及主舞台）内嵌并列时的最小紧凑宽度 |
| **新增** | `embedded-tree-width` | `embeddedTreeWidth` | `248` | 工作台内嵌目录树默认宽度（双击目录树分隔条恢复） |
| **新增** | `embedded-tree-min-width` | `embeddedTreeMinWidth` | `168` | 工作台内嵌目录树最小拖拽宽度 |
| **新增** | `embedded-tree-max-width` | `embeddedTreeMaxWidth` | `480` | 工作台内嵌目录树最大拖拽宽度 |
| **新增** | `launchpad-compact-threshold` | `launchpadCompactThreshold` | `380` | 起始页在此舞台宽度以下自动将双功能卡片切换为纵向堆叠排版 |
| **新增** | `workbench-tabbar-height` | `workbenchTabbarHeight` | `52` | 左右分屏顶栏（对话舱顶栏与工作台多标签顶栏）统一高度，对齐原生红绿灯与侧栏圆钮中轴 |
| **新增** | `workbench-subheader-height` | `workbenchSubheaderHeight` | `38` | 标签页次级面包屑与模式切换栏高度 |
| **新增** | `collapsed-sidebar-title-inset` | `collapsedSidebarTitleInset` | `136` | 左历史会话栏折叠时避让原生红绿灯与侧栏切换圆钮的左侧安全留白 |
| **新增** | `fullscreen-collapsed-title-inset` | `fullscreenCollapsedTitleInset` | `56` | 全屏模式下左历史会话栏折叠时避让侧栏切换圆钮的左侧安全留白 |
| **新增** | `file-icon-width` | `fileIconWidth` | `20` | 语义化文件类型微图标（如 `M↓`、`{}`）单行等宽容器宽度 |
| **新增** | `launchpad-max-width` | `launchpadMaxWidth` | `560` | 浏览器式起始页居中内容区最大宽度 |
| **保留** | `right-sidebar-indicator` / `workspace-preview-line-height` / `workspace-preview-gutter-width` / `workspace-preview-find-width` | 同既有定义 | 同既有值 | 状态微圆点直径（`6pt`）及虚拟化代码/Diff 阅读器行高、行号栏与页内查找框宽度 |

### 5.2 组件复用契约与静态门禁检查表

严格遵守 [`AGENTS.md`](../../AGENTS.md) 与 `app/Sources/DesignSystem/Components/*.meta.swift` 静态校验规则：

- **`SidebarRow`**：统一承载内嵌目录树的项目根节点与各级文件/目录行（`density: .compact` + `indentation`）、起始页最近改动文件行及大纲轮次行；绝不在 `SidebarRow` 实例外直接附加 `.padding`、`.frame`、`.background`、`.foregroundStyle` 等被禁修饰符；
- **`SearchField`**：`EmbeddedWorkspaceTreeView`（`筛选文件…`）、`NewTabLaunchpadView`（`搜索工作区文件…`）与 `WorkspaceSourceReader`（`查找文件内容`）分属各自独立的 `View` 结构体，每视图严格仅含 1 个 `SearchField`，满足 `maxPerView: 1` 与占位文案 `≤ 24` 字符约束；
- **`IconButton` & `ActionButton`**：所有标签栏、次级栏与目录树纯图标操作均使用带中文无障碍 `label` 的 `IconButton`；空目录绑定与选行引用工具条使用 `ActionButton`（每视图 `.primary` 最多 1 个，标题 `≤ 20` 字符）；
- **零暗黑硬分支与零套娃边框**：全部色彩走 `DS.Color.*` AppKit 动态语义令牌，零 `colorScheme == .dark` 判断；所有行号、计数、增删统计统一加 `.monospacedDigit()`；动画统一走 `DS.Motion.resolved(..., reduceMotion: reduced)`。

---

## 六、代码复用盘点、模块拆分与分阶段实施路线

### 6.1 既有代码资产复用与重构边界

| 处置策略 | 涉及文件 | 具体说明 |
| --- | --- | --- |
| **原样保留复用** | [`WorkspaceDirectoryReader.swift`](../../app/Sources/Features/RightSidebar/WorkspaceDirectoryReader.swift)、[`WorkspaceFileWatcher.swift`](../../app/Sources/Features/RightSidebar/WorkspaceFileWatcher.swift)、[`SessionChangesAggregator.swift`](../../app/Sources/Features/RightSidebar/SessionChangesAggregator.swift)、[`SessionOutlineBuilder.swift`](../../app/Sources/Features/RightSidebar/SessionOutlineBuilder.swift)、[`TranscriptNavigation.swift`](../../app/Sources/Features/RightSidebar/TranscriptNavigation.swift)、[`GitReadProcess.swift`](../../app/Sources/Features/SessionSummary/GitReadProcess.swift)、[`GitWorkspaceInspector.swift`](../../app/Sources/Features/SessionSummary/GitWorkspaceInspector.swift)、[`GitWorkspaceChanges.swift`](../../app/Sources/Features/SessionSummary/GitWorkspaceChanges.swift)、[`WorkspaceFileLink.swift`](../../app/Sources/Features/FocusSession/WorkspaceFileLink.swift)、[`WorkspaceReference.swift`](../../app/Sources/Features/RightSidebar/WorkspaceReference.swift)、[`WorkspacePreview.swift`](../../app/Sources/Features/RightSidebar/WorkspacePreview.swift)、[`WorkspaceReaderModel.swift`](../../app/Sources/Features/RightSidebar/WorkspaceReaderModel.swift)、[`WorkspaceCodeReader.swift`](../../app/Sources/Features/RightSidebar/WorkspaceCodeReader.swift) | 第一版已通过并发、路径逃逸安全、20,000 文件大目录与 20,000 行长文件虚拟滚动压测的数据层与代码/Diff 阅读器内核，100% 保留复用 |
| **新增模块** | `app/Sources/Features/RightSidebar/RightWorkbenchTab.swift` | 定义四类标签模型（`.newTab`、`.file`、`.changes`、`.outline`）、斜体临时预览与双击常驻流转、起始页原地替换逻辑与跨会话清理规则 |
| **新增模块** | `app/Sources/Features/RightSidebar/NewTabLaunchpadView.swift` | 浏览器式起始页：即时文件检索框、`± 变更对比` / `☰ 会话大纲` 入口卡片、最近改动与常用文件列表及无目录绑定引导 |
| **新增模块** | `app/Sources/Features/RightSidebar/WorkspaceFilePreviewTabView.swift` | 文件标签页主体：层级面包屑、`[预览 \| 原始文本 \| 变更对比]` 切换、复用 `MarkdownStreamView` 富文本预览与章节 TOC 目录弹出、源码/就地 Diff 与底部连续选行引用条 |
| **新增模块** | `app/Sources/Features/RightSidebar/WorkspaceFileIcon.swift` | 语义化文件类型微图标（`M↓`、`{}`、Git、Swift/Rust 等）与内联只读 Git 状态微点（含折叠父目录改动汇总计算） |
| **重构改造** | [`DESIGN.md`](../../DESIGN.md)、[`AppSettings.swift`](../../app/Sources/Store/AppSettings.swift) | 更新分栏与工作台尺寸令牌；新增 `conversationSplitWidth`、`embeddedTreeWidth` 与 `isEmbeddedTreePresented` 持久化 |
| **重构改造** | [`RightSidebarLayout.swift`](../../app/Sources/Features/RightSidebar/RightSidebarLayout.swift)、[`Workbench.swift`](../../app/Sources/Window/Workbench.swift) | 移除旧浮动抽屉与遮罩层；升级为四档纯内嵌窗口自适应状态机（`< 1440pt` 自动收左会话栏、`< 960pt` 自动收内嵌目录树、`< 720pt` 自动内嵌最大化）；编排 `左对话区 + 分隔条 + RightWorkbenchPanel` |
| **重构改造** | [`RightSidebarController.swift`](../../app/Sources/Features/RightSidebar/RightSidebarController.swift)、[`RightSidebarView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarView.swift) | 升级为多标签栈控制器与 `RightWorkbenchPanel` 外壳（顶部多标签条 + `+` 按钮 + 面板最大化/收起 + 下方 `ActiveTabStage` 与 `EmbeddedWorkspaceTree` 分栏）；接入顶栏摘要 `· N 改动` 直达 `± 变更对比` 标签 |
| **重构改造** | [`RightSidebarFilesTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarFilesTabView.swift)、[`RightSidebarChangesTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarChangesTabView.swift)、[`RightSidebarOutlineTabView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarOutlineTabView.swift) | `Files` 升级为默认展开根目录、带语义图标与 Git 状态点、支持单击临时预览/双击固定的内嵌目录树；`Changes` 与 `Outline` 升级为宽幅功能标签页视图 |
| **拆解 / 移除** | [`RightSidebarPreviewView.swift`](../../app/Sources/Features/RightSidebar/RightSidebarPreviewView.swift)、[`WorkspacePreviewSheet.swift`](../../app/Sources/Features/RightSidebar/WorkspacePreviewSheet.swift) | 移除旧栏底 `220pt` 小预览框与模态 `.sheet` 外壳；将其中通用的 `InspectorResizeHandle`、`InspectorFileMenu`、`InspectorReferenceButton`、`InspectorMediaView` 提炼至 `InspectorControls.swift` |

### 6.2 分阶段实施与中文提交计划

按 [`AGENTS.md`](../../AGENTS.md) 规范，每完成一个阶段均执行 `swift scripts/ds-validate.swift && swift build --package-path app` 与单元测试校验，并用中文独立 Commit：

1. **阶段一：令牌同步、多标签状态机、四档纯内嵌分栏骨架与浏览器式起始页**
   - 更新 `DESIGN.md` 并运行 `swift scripts/ds-theme.swift` 重新生成令牌；
   - 实现 `RightWorkbenchTab` 多标签调度栈、`NewTabLaunchpadView`（点 `+` 新建与关空标签共用的浏览器式起始页）与升级版 `RightSidebarLayout` 四档纯内嵌自适应状态机；
   - 重构 `Workbench.swift` 与 `RightSidebarView.swift` 为「左对话区 + 右多标签固定工作台面板（含右侧内嵌可折叠目录树）」，拆解移除旧底部 `220pt` 预览框、浮动遮罩抽屉与模态 `.sheet`。
2. **阶段二：文件标签多模式阅读（Markdown 富文本预览 / 源码 / 就地 Diff）与宽幅功能标签页**
   - 完成 `WorkspaceFilePreviewTabView`（层级面包屑、`.md` 默认 `MarkdownStreamView` 渲染 + `[预览 | 原始文本 | 变更对比]` 互切 + 章节 TOC 跳转、并列连续行号框选 `@` 引用注入左侧 `Composer`）；
   - 将 `± 变更对比`（`本会话改动 / Git 未提交` + `Unified / Split` 全宽对照 + 顶栏摘要 `· N 改动` 跳转联动）与 `☰ 会话大纲`（内联展开完整 Markdown 计划、子 Agent 与轮次双向导航）升级为宽幅功能标签页。
3. **阶段三：内嵌目录树精修（根目录节点、语义图标、内联 Git 状态点）与全量回归验收**
   - 为内嵌工作区目录树补齐默认展开的项目根目录节点、`WorkspaceFileIcon` 语义文件类型图标体系、内联只读 Git 状态微点（含折叠目录改动汇总提示）及单击斜体临时预览 / 双击固定手势；
   - 迁移更新 `InspectorWindowTests`、`RightSidebarTests` 等自动化测试套件，覆盖 `1440 / 1200 / 900 / 480×460pt` 四档窗口与前后台零残留进程回归，跑通 Debug / Release 全量测试。

### 6.3 验收标准清单

- [x] **整体固定停靠与四档纯内嵌自适应**：按 `⌥⌘I` 或点击顶栏按钮整体展开/收起右侧工作台面板，全程无任何浮动半透明遮罩抽屉；`< 1440pt` 展开时自动收起最左历史会话栏（收起右侧面板或拉宽后自动恢复）；`< 960pt` 自动折叠面板内部目录树保留「左对话 + 右标签舞台」；`< 720pt`（含 `480×460`）自动进入内嵌最大化态并可一键切回对话，所有控件零溢出裁切。
- [x] **浏览器式起始页与多标签流转**：点击标签栏 `+` 新建 `新标签页`；关闭全部标签后右侧固定面板不消失，原地展示浏览器式起始页；在起始页搜索框或功能卡点选任意文件、`± 变更对比` 或 `☰ 会话大纲` 时，原地替换 `新标签页` 不留空白废标签；目录树单击复用唯一斜体临时文件标签，双击固定为正体常驻标签。
- [x] **Markdown 富文本与源码/Diff 无缝互切**：打开 `CHANGELOG.md`、`DESIGN.md` 等 `.md` 文件默认以富文本排版展示（支持表格、代码块、Alerts、Mermaid 与 TOC 章节目录跳转），可一键切 `原始文本`；含未提交改动的源文件可在文件标签内直接切 `变更对比`（`Unified / Split`）。
- [x] **功能标签与摘要/大纲联动**：顶栏「摘要」Popover 点击 `· N 改动` 自动关闭浮层、展开右侧面板并激活 `± 变更对比（Git 未提交）` 标签；`☰ 会话大纲` 标签支持直接阅读完整计划 Markdown、定位子 Agent 工具行及与左侧对话流双向轮次同步。
- [x] **内嵌目录树视觉与并列连续引用**：内嵌目录树支持独立折叠与拖拽调宽，顶层默认展开项目根目录，准确显示语义化文件图标与只读 Git 状态微点；在右侧标签内拖选代码行点击引用，`path:start-end` 直接注入左侧可见的 `Composer` 且不关闭当前标签；收起右侧面板或退后台后 `FSEventStream` 立即停止、零残留 Git 子进程。
