# V2 · Google Antigravity（反重力）深度适配计划书

**定位**：Google Antigravity（`agy`）原生内置 `agy acp` 服务，是 Sololab 开箱默认的旗舰 CLI 引擎。V2 的目标是聚焦个人开发者单账号高频主力场景，彻底扫清 V1 中目录别名漏会话、每轮重启高延迟、只读回放串改会话模型、模型变体字符串硬拆、同工具连续多次审批困惑、斜杠命令对账锁死、`/grill-me` 问卷细节及富 Markdown / Artifact 呈现残缺等问题，让反重力在 Sololab 中呈现出成熟、细腻的原生 macOS 质感。

**协议与范围边界**：
- **通信协议**：会话管理、消息收发、模型配置、工具审批、取消、历史发现与续接严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)，唯一交互链路为 `SwiftUI → UniFFI → Rust Core → 本地 stdio ACP → agy acp`（基线版本 `agy` 1.6.1 / 1.6.2+；仅当交互会话显式处于「完全访问权限」模式发送消息时，按单会话独立进程附加 `--dangerously-skip-permissions`）。严禁调用普通 `agy` 命令行收发消息、直连模型服务或读写 `settings.json` 凭据。
- **用量统计维持现状（跳过扫描改造）**：由于 `agy acp` 目前不在 `session/prompt` 响应或通知中返回单轮 Token 明细，无法通过其他途径获取，反重力的 Token 历史统计保留现有 [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 的本地归一化计数器只读提取逻辑，不在 V2 做移除改造；账户剩余配额继续通过 ACP 只读探测会话的 `/usage` 解析 5 小时与每周剩余比例（[`parse_agy_quota`](../../core/crates/sololab-core/src/usage.rs)）。
- **单账号前提**：仅针对本机当前已登录的单个个人账号设计体验与报错提示，不引入多账号管理或企业组织级计费/策略分支。

---

## 1. 现状诊断：V1 在反重力体验上的 6 处核心短板

结合当前仓库 `0.1.10` 代码审计与真机复验记录，梳理出以下直接影响日常主力使用的细节短板：

| 维度 | 现有代码与位置 | 当前痛点与隐患 | V2 目标状态 |
| --- | --- | --- | --- |
| **1. 目录规范化不一致** | [`lib.rs`](../../core/crates/sololab-core/src/lib.rs) `Program::cwd` 唯独对 `Antigravity` 跳过 `canonicalize()`，而 `same_dir` 与 `WorkbenchStore` 均做规范化 | 在 macOS 软链接项目目录、`/var` 与 `/private/var` 别名或路径格式差异下，`session/load` 前的 `entries(cwd)` 校验可能误报「在原目录未找到该 CLI 会话」 | **双向路径对齐**：统一核验软链接与规范物理路径，列表查询与目录比对同时兼容原路径与 `canonicalize()` 映射，杜绝漏会话与续接失败 |
| **2. 每轮重启与默认模型串改** | [`session.rs`](../../core/crates/sololab-core/src/session.rs) 每轮结束即关闭 `agy acp`；[`RustCoreEngineClient.swift`](../../app/Sources/EngineBridge/RustCoreEngineClient.swift) 靠脆弱条件防止 `readHistory` 覆盖会话模型 | 每轮追问都要经历进程冷启动与全量 `session/load` 回放；独立只读进程返回的进程默认模型容易与当前会话已选模型混淆 | **热连接驻留 + 权威模型记忆**：同权限模式下多轮复用连接，仅在切换 `--dangerously-skip-permissions`、变更浏览器授权或空闲超时才重连；严格固化会话级已确认模型 |
| **3. 模型家族硬编码拆分** | [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) `splitVariant` 用固定后缀硬拆并拼接 `"Gemini 4 "`；模型未获确认时仅报生硬错误 | 遇到新思考档位（如 `Extra`）、新模型代号或第三方模型易分组失真；跨模型思考档位感知不完整；选到当前不可用模型时缺少快捷回退 | **协议优先的家族分组与优雅回退**：优先消费 `configOptions`，通用化变体聚合（覆盖 Neon / Carbon / Hydrogen / Orchestrator 及其他模型），切换未确认时保留草稿并支持一键切回可用模型 |
| **4. 历史模式覆盖与双审批困惑** | 新建会话默认注入 `dangerously-skip-permissions`；[浏览器实测](../V1/browser-automation.md)发现同一 `toolCallId` 会连续收到两次 `request_permission` | 打开终端既有历史会话（如处于 `plan` 模式）需确保不被新建默认模式覆盖；同一工具连续弹出两张相同标题审批卡令用户以为点击无效 | **模式精确保持 + 分步审批透出**：终端既有会话严格保留原模式，设置页支持配置新建默认权限；同 `toolCallId` 多次审批清晰标注队列进度与本次子动作摘要 |
| **5. 斜杠命令对账与问卷粗糙** | [`SkillCatalog.swift`](../../app/Sources/Store/SkillCatalog.swift) 硬编码 `agyBuiltinCommands`，`agyEphemeralCommands` 仅含 `usage` 与 `compact` | `/status`、`/help`、`/skills`、`/mcp` 等非持久查询执行后可能破坏 `reconcile_history` 锁死输入框；`QuestionnaireView` 未突出 `(Recommended)` 推荐项且缺全键盘操作 | **全量命令校准 + `/grill-me` 级问卷打磨**：实测豁免全部非持久内置命令并补齐 `input.hint`；强化 `/plan` `/grill-me` `/goal` `/boost` `/teamwork` `/learn` 交互；问卷高亮推荐项并支持键盘快选 |
| **6. 富 Markdown 与文件链接断层** | [`MarkdownBlockParser.swift`](../../app/Sources/Features/FocusSession/MarkdownBlockParser.swift) 未支持 GFM Alerts、Mermaid、`carousel`；`file://` 链接全部不可点 | 反重力高频输出 `> [!IMPORTANT]` 告警块、Mermaid 流程图、`carousel` 多页对比及 `[Foo.swift](file:///abs/path#L12-L30)` 行号引用，在画布中退化为普通引用或死链接 | **原生级阅读画布**：语义色渲染 GFM 五类告警块、支持 `carousel` 轮播与 Mermaid 结构展示，工作区内 `file://#Lxx` 安全校验后支持行号胶囊定位与外部打开 |

---

## 2. P0：连接驻留、目录规范化与状态探针

### 2.1 修复工作目录规范化偏差

1. 在 [`lib.rs`](../../core/crates/sololab-core/src/lib.rs) 与 [`session.rs`](../../core/crates/sololab-core/src/session.rs) 中统一规范 `Antigravity` 的工作目录处理：
   - 实测 `agy acp` 在软链接项目目录（如 `~/work/app -> /Volumes/Code/app`）与系统别名目录（`/tmp -> /private/tmp`）下 `session/new` 记录的 `cwd` 与 `session/list` 返回的 `cwd` 规则。
   - `session/load` 前置列表校验及侧栏项目文件夹归属匹配同时覆盖「原始标准化绝对路径」与「`canonicalize()` 物理路径」双向等价判定（复用 `history::same_dir`），确保软链接项目既能准确归组到侧栏文件夹，也能 100% 按原 `sessionId` 续接。

### 2.2 热连接驻留与进程级权限标志无缝切换

1. **同模式连续追问零冷启动**：
   - 当会话在同一权限模式下连续对话时，不再于每轮 `end_turn` 后立即关闭 `agy acp` 进程，直接复用当前活跃 `Link` 与已确认的 `SessionCatalog`，消除次轮起重启进程和全量 `session/load` 回放带来的首字延迟。
   - 会话空闲超时（无在途任务满 90 秒、切离当前会话满 30 秒或 macOS 应用退至后台）时自动优雅关闭 `Link`，确保用户切回终端运行 `agy` 续接同一会话时无冲突。
   - 顶栏会话摘要浮层同步展示当前连接驻留状态，并提供一键「释放连接」入口。
2. **跨权限边界与浏览器授权的平滑重连**：
   - 在 `default`、`accept-edits`、`auto`、`plan` 四种标准模式之间切换时，直接在当前驻留连接上发送 `session/set_config_option`（或 `session/set_mode`），无需重启进程；
   - 仅当用户在标准模式与 `dangerously-skip-permissions`（完全访问权限，对应进程启动标志）之间切换，或授予/撤销了该会话的 Chrome DevTools MCP 时，引擎自动关闭旧连接，以新参数重启 `agy acp` 并通过 `session/load` 原 `sessionId` 无缝衔接，对话记录与输入框草稿零闪烁。

### 2.3 设置页实时 ACP 握手探针与路径热生效

1. 重构 [`SettingsView.swift`](../../app/Sources/Features/Settings/SettingsView.swift) 中的 Antigravity 状态检测（不再仅凭 `agy` 文件可执行即标绿「已就绪」）：
   - 后台通过只读连接执行 `initialize` 握手与认证可用性检查，明确区分「未检测到 `agy`」「ACP 握手失败」「尚未登录（引导在终端执行 `agy` 完成登录）」「已就绪（展示真实 `agy` 版本号与支持能力胶囊）」。
2. 修改或恢复自定义 `agy` 可执行文件路径后，在无在途运行的反重力会话时即时热重建 `AgentConnection` 并刷新模型与命令目录，彻底去掉「修改后需重启应用」的限制。
3. **配额与用量保持稳态**：继续通过只读 `Catalog` 临时探测会话（在 `available_commands_update` 声明 `usage` 后）查询 `/usage` 更新顶栏 5 小时与每周模型池剩余配额，确保探测回复与用户工作区会话完全隔离；本地 Token 用量报表维持现有 `UsageHistory.swift` 统计链路不变。

---

## 3. P1：模型家族（Neon / Carbon / Hydrogen / Orchestrator）与权限体验打磨

### 3.1 模型选择器升级与优雅回退

1. **协议驱动 + 稳健变体归组**：
   - 当 `agy acp` 通过 `configOptions` 分离提供 `model` 与 `thought_level` 时，在 `probe_session_catalog` 临时探测会话中逐模型采集精确思考档位列表，消除 [`Conversation.swift`](../../app/Sources/Store/Conversation.swift) 中非当前默认模型思考档位被置空的局限。
   - 当 `agy acp` 以扁平变体名（如 `Gemini Neon (High)`、`Gemini Neon (XHigh)`、`Orchestrator (Neon)`）下发列表时，升级 [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) 的 `splitVariant`：覆盖 `Minimal / Low / Medium / High / XHigh / Extra / Max` 全量后缀识别，并对 `Orchestrator (...)` 直接基于服务端返回名称聚合展示，去掉硬编码写死 `"Gemini 4 "` 前缀的字符串拼接，保证后续 `agy` 模型升级时无需改代码也能正确分组。
2. **会话权威模型记忆（防只读回放串改）**：
   - 将会话在 `session/new` 或 `session/set_config_option` 中经 ACP 确认的 `(modelId, thoughtLevel)` 持久化写入 `ChatRecord` 作为权威配置；后台独立 `readHistory` 进程的默认模型不得覆盖该会话已有选择。
   - 对仅保存了旧显示名 `chat.model` 而缺 `modelId` 的历史会话，支持名称归一化自动补齐 `modelId`；若原模型在当前版本已下线或切换未获 `set_config_option` 确认，完整保留用户草稿与附件，并在输入框上方给出清晰提示与「一键切回默认模型发送」按钮。

### 3.2 权限模式精确保持与同工具分步审批透出

1. **区分新建默认权限与历史会话原模式**：
   - 在设置页「Agent 与 ACP → Antigravity」卡片增加「新建会话默认访问权限」选项（默认「完全访问权限」，用户可按习惯改为「默认权限」「自动允许编辑」或「自动审批」）；
   - 从侧栏加载终端已有的 `agy` 会话时，**严格尊重并保持原会话自身的 `modeId`**（例如终端里开启的 `plan` 规划模式会话，在 Sololab 打开续接时保持「规划模式」，不被新建默认权限静默覆盖）。
2. **同一 `toolCallId` 多次审批请求的可视化区分**：
   - 针对实测中 `agy acp` 在同一 `toolCallId`（如浏览器 `new_page` 或复合操作）上连续发出多条独立 JSON-RPC `session/request_permission` 的行为：Rust 内核保持按 JSON-RPC `id` 严格排队逐条回传原 `optionId`（不固化 Allow/Deny 数量，也不按 `toolCallId` 错误去重）；
   - 在 `Decision` 数据结构中补充当前排队待决总数与该次请求的具体参数摘要，在 [`PermissionCardView`](../../app/Sources/Features/FocusSession/PermissionCardView.swift) 抬头清晰标出进度（如 `权限确认 · 第 1/2 项`）及子操作目标，消除用户连续看到两张相似卡片时「以为点击没生效」的困惑。

---

## 4. P1：斜杠命令对账、内置工作流与 `/grill-me` 问卷交互升级

### 4.1 斜杠命令全量实测对账与参数提示

1. **消除非持久命令引发的对账锁死**：
   - 逐一实测 `agy acp` 暴露的全部内置斜杠命令（`/usage`、`/compact`、`/status`、`/help`、`/skills`、`/mcp`、`/model`、`/rename`、`/clear`、`/logout` 等）在执行后是否落入 `session/load` 历史回放。
   - 将所有不写入远端持久历史的查询/控制命令完整纳入 `agyEphemeralCommands`（走 `EphemeralCommandOutputPanel` 瞬态结果面板）与 [`history.rs`](../../core/crates/sololab-core/src/history.rs) `reconcile_history` 的豁免集合，彻底杜绝执行一次状态查询后下次同步报「CLI 回放与本地记录不一致」锁死输入框的问题。
2. **补齐参数提示（`input.hint`）与显式空列表更新**：
   - 扩展 `SlashCommandItem` 解析 ACP `availableCommands` 的参数占位提示，在 `/` 命令面板与选中后的输入框提示中直接展示；修复 `RustCoreEngineClient` 仅非空数组才刷新的限制，支持显式清空旧会话命令。
   - 为 `/plan`（先规划后改代码）、`/grill-me`（逐题追问澄清边界）、`/goal`（长程自主推进至目标完成）、`/boost`（多视角深度推理）、`/teamwork`（多 Agent 协同）、`/learn`（提炼当前会话经验为持久规则/技能）补齐简明的中文用法说明；当用户输入 `/browser` 时，在按 ACP 原样转交的同时温和提示可通过输入框地球图标开启 Sololab 会话级 Chrome DevTools MCP。

### 4.2 `ask_question`（`/grill-me` 需求访谈问卷）细节打磨

反重力在执行 `/grill-me`、`/plan` 或澄清复杂需求时高频使用结构化 `ask_question` 工具。在现有 [`QuestionnaireView.swift`](../../app/Sources/Features/FocusSession/QuestionnaireView.swift) 基础上完成精细化打磨：

1. **推荐答案视觉突出**：自动识别选项文本中的 `(Recommended)` / `（推荐）` 前缀或后缀，剥离原始括号文本后在选项行右侧渲染符合设计系统的「推荐」语义徽标（使用 `DS.Color.agent(.agy)` 与 `DS.Color.surfaceSelected`，严格遵循 `DESIGN.md` 不硬编码色彩）。
2. **全键盘流畅作答**：当问卷卡片处于活跃未答态且主输入框为空或焦点在问卷内时，支持数字键 `1–9` 快捷选中对应选项、`← / →` 翻题、`⏎` 下一题或直接提交答案、`Esc` 退出「其他」自由输入框焦点。
3. **实时与回放终态严格一致**：
   - 点击「提交答案」后立即锁定问卷防止重复发送，并与 `tool_call_update` 及 `session/load` 回放返回的答案（兼容结构化 `rawOutput.answers` 与 `"A1: ...\nA2: ..."` 文本）精确对齐；
   - 当用户在未提交问卷时点击「停止」、直接发送新消息插话或会话断连时，立即将旧问卷收束为只读「已跳过」状态，不残留悬空的可点击主按钮。

---

## 5. P2：富 Markdown / Artifact 阅读画布、安全代码跳转与浏览器长页防护

### 5.1 GFM 告警块、Carousel 轮播块与 Mermaid 呈现

反重力在架构分析、方案评审与总结中大量使用 GitHub Flavored Markdown 扩展语法。在 [`MarkdownBlockParser.swift`](../../app/Sources/Features/FocusSession/MarkdownBlockParser.swift) 与 [`MarkdownStreamView.swift`](../../app/Sources/Features/FocusSession/MarkdownStreamView.swift) 中原生补齐：

1. **GFM 五类 Alerts（`> [!NOTE]` / `[!TIP]` / `[!IMPORTANT]` / `[!WARNING]` / `[!CAUTION]`）**：
   - 解析引用块首行标识，映射对应 SF Symbol 图标与 `DESIGN.md` 语义令牌（底色使用 `DS.Color.surfaceSunken`、`DS.Radius.md`，左侧配 `DS.Size.guideLineWidth` 语义色竖条，`WARNING` 对应 `DS.Color.statusWarning`、`CAUTION` 对应 `DS.Color.statusDanger`、`NOTE/IMPORTANT` 对应 `DS.Color.accent`、`TIP` 对应 `DS.Color.statusSuccess`，不硬编码任何颜色值，也不写 `colorScheme == .dark` 分支）。
2. **````carousel` 多页轮播块（`<!-- slide -->`）**：
   - 解析四反引号 `carousel` 容器与 `<!-- slide -->` 分页注释，提供带「上一页 / 下一页」`IconButton` 与 `1 / N` 等宽页码的卡片头部，支持内部嵌套代码块、表格与流式未闭合增量更新。
3. **Mermaid 图表围栏优化**：
   - 对 ```` ```mermaid ```` 代码块提供清晰的图表类型识别头、一键复制源码按钮与结构化可读排版（后续如需图形渲染仅允许接入纯本地离线布局，绝不将源码发往外部网络服务）。

### 5.2 工作区内 `file://` 行号链接安全定位

反重力输出中所有代码引用均采用 `[BlockView.swift](file:///Users/.../BlockView.swift#L10-L20)` 格式。当前 `MarkdownStreamView` 因一刀切禁用非 `http/https/mailto` 协议导致代码链接全部无法点击：

1. **严格工作区沙盒校验**：仅当 `file://` 链接解析出的规范绝对路径位于当前会话绑定的 `WorkspaceProject` 目录（或独立会话专属目录）内部，且目标为普通源码/文档文件（排除 `.app`、系统目录及可执行包）时，才启用点击交互；工作区外路径一律只作纯文本显示与复制。
2. **原生代码定位体验**：将链接渲染为紧凑单行文件行号胶囊（如 `BlockView.swift:10–20`），点击或呼出上下文菜单支持「在默认编辑器中打开」「在 Finder 中显示」与「复制相对路径及行号」。

### 5.3 子 Agent 步骤透出与 Chrome 长页面保护

1. **子 Agent 过程摘要提炼**：优化 `ProcessGroupView` 对反重力 `invoke_subagent`、`send_message`、`manage_task` 等多 Agent 协作工具的识别，直接在步骤行展示子 Agent 的 `Role` 名称（如 `子 Agent · Codebase Researcher`）与运行状态，折叠摘要直观汇总子任务进度。
2. **Chrome 浏览器超长页面循环提醒**（针对 [浏览器方案长页面对照实测](../V1/browser-automation.md#长页面对照)）：
   - 当浏览器授权会话在单轮内针对长页面连续触发异常高频的重复 `wait_for` / 快照重试时，在输入框上方浏览器状态栏给出温和提醒（「当前网页内容较长，若长时间未定位到目标，可停止后在 Chrome 中滚至目标区域再继续」），不武断强杀正常长任务；同时提示浏览敏感网页时建议切换为询问审批模式以覆盖对本地临时快照文件的独立 `Read` 调用。

---

## 6. 分阶段交付计划与验收标准

每次修改 UI 前先核对 `DESIGN.md` 与 `app/Sources/DesignSystem/Components/*.meta.swift`，编辑后必跑 `swift scripts/ds-validate.swift && swift build --package-path app`；内核与 UniFFI 桥接变更必跑 `cargo test --manifest-path core/Cargo.toml --workspace --locked`、`./scripts/build-core.sh` 与 `python3 scripts/test-app.py`。每个独立板块完成后以中文提交 commit。

| 阶段 | 独立提交板块 | 自动化测试与真机验收通过标准 |
| --- | --- | --- |
| **P0-1** | 目录软链接规范化对齐、热连接驻留与设置页实时探针 | 软链接项目目录可正常列出并按原 `sessionId` 续接；同权限模式连续 3 轮追问复用同一 `agy` PID，空闲超时或退后台后自动优雅回收；切换完全访问模式自动重启进程并 `session/load` 无缝衔接；改路径免重启生效 |
| **P1-1** | 模型家族选择器升级、会话权威模型记忆与切换回退 | Neon / Carbon / Hydrogen / Orchestrator 及思考档位准确归组无硬编码拼接错误；后台 `readHistory` 不覆盖当前会话选定模型；模型切换未确认时草稿完整保留且可一键回退默认模型 |
| **P1-2** | 新建默认权限配置、历史模式保持与同工具多审批进度 | 打开终端 `plan` 模式历史会话保持 `plan` 模式不篡改；同一 `toolCallId` 连续两条审批请求清晰显示待决进度（`1/2` → `2/2`）并逐条精确回传原 `optionId` |
| **P1-3** | 斜杠命令瞬态对账校准、参数提示与 `/grill-me` 问卷升级 | 执行 `/usage`、`/compact`、`/status`、`/mcp` 等命令后同步历史零对账冲突；问卷高亮 `(Recommended)` 推荐项、支持数字键与回车快捷作答，停止或插话后旧问卷立即只读锁定 |
| **P2-1** | GFM Alerts / Carousel / Mermaid 渲染与工作区安全 `file://` 定位 | 浅色与深色主题下五类 Alerts、多页 Carousel 流式闭合与工作区内 `file://#L10-L20` 交互全部通过 `DesignLab` 双主题检视与 `ds-validate.swift` 零警告；工作区外 `file://` 严格拦截 |
