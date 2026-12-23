# V2 · Google Antigravity（反重力）深度适配计划书

**定位**：Google Antigravity（`agy`）原生内置 `agy acp` 服务，是 Sololab 开箱默认的旗舰 CLI 引擎。V2 的目标是彻底扫清 V1 中目录别名漏会话、每轮重启高延迟、模型变体字符串硬拆、多账号（尤其是 Google Workspace 与 PAYG）计费与权限误导、同工具多次审批困惑、`/grill-me` 问卷细节及富 Markdown / Artifact 呈现残缺等问题，让反重力在 Sololab 中呈现出真正成熟、细腻的原生 macOS 质感。

**协议红线**：严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)。唯一允许链路为 `SwiftUI → UniFFI → Rust Core → 本地 stdio ACP → agy acp`（基线版本 `agy` 1.6.1 / 1.6.2+；仅当交互会话显式处于「完全访问权限」模式发送消息时，按单会话独立进程启动 `agy acp --dangerously-skip-permissions`）。严禁绕过 ACP 调用普通 `agy` 命令行、直连 Google 模型服务，或读写 `~/.gemini/antigravity-cli/` 下的 `brain` 历史记录与 `settings.json` 凭据配置。

---

## 1. 现状诊断：V1 在反重力体验上的细节短板

结合当前仓库 `0.1.10` 代码审计、真机浏览器复验记录与反重力官方账号/CLI 规范，梳理出以下 8 项核心待打磨问题：

| 维度 | 现有代码与位置 | 当前痛点与隐患 | V2 目标状态 |
| --- | --- | --- | --- |
| **1. 用量扫描违规** | [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 遍历 `~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl` | 直接深入读取 CLI 内部系统生成日志，违反 `AGENTS.md` 与 ACP 连接规则，且内部日志字段 `PLANNER_RESPONSE` 随时可能随 `agy` 升级变更 | **100% 纯 ACP 用量与额度**：彻底移除 `brain` 目录扫描，仅消费 ACP `usage`、`usage_update` 与受控探测会话的 `/usage` |
| **2. 目录规范化不一致** | [`lib.rs`](../../core/crates/sololab-core/src/lib.rs) `Program::cwd` 唯独对 `Antigravity` 跳过 `canonicalize()`，而 `same_dir` 与 `WorkbenchStore` 均做规范化 | 在 macOS 软链接项目目录、`/var` 与 `/private/var` 别名或路径格式差异下，`session/load` 前的 `entries(cwd)` 校验可能误报「在原目录未找到该 CLI 会话」 | **双向路径对齐**：统一核验软链接与规范路径，列表查询与目录比对兼容原路径与 `canonicalize()` 映射，杜绝漏会话与续接失败 |
| **3. 每轮重启与默认模型串改** | [`session.rs`](../../core/crates/sololab-core/src/session.rs) 每轮结束即关闭 `agy acp`；[`RustCoreEngineClient.swift`](../../app/Sources/EngineBridge/RustCoreEngineClient.swift) 靠脆弱条件防止 `readHistory` 覆盖会话模型 | 每轮追问都要经历进程冷启动与全量回放；独立只读进程返回的进程默认模型容易与当前会话选定模型混淆 | **热连接驻留 + 权威模型记忆**：同权限模式下多轮复用连接，仅在切换 `--dangerously-skip-permissions`、变更浏览器授权或空闲超时才重连；严格固化会话级已确认模型 |
| **4. 模型家族硬编码拆分** | [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) `splitVariant` 用字符串后缀硬拆并拼接 `"Gemini 4 "`；无权模型报错后无引导 | 遇到新思考档位名（如 `Extra`）、新模型代号或第三方模型（Claude / GPT）易分组失真；Starter Quota / Trial Pro / 未开 PAYG 账号选受限模型时仅报生硬错误 | **协议优先的家族分组与优雅回退**：优先消费 `configOptions`，通用化变体聚合（覆盖 Neon / Carbon / Hydrogen / Orchestrator 及第三方模型），受限模型未确认时一键回退可用模型并保留草稿 |
| **5. 多账号与额度盲区** | [`usage.rs`](../../core/crates/sololab-core/src/usage.rs) `parse_agy_quota` 只认 `Five Hour` / `Weekly` 百分比，否则直接报错 | **Workspace PAYG** 与 **GCP Project PAYG** 纯按量计费无 5h/Weekly 桶，当前会误报「未上报可识别的周期额度」；且报错未区分个人 Google One 与企业 Workspace 管理台 | **全账号体系兼容**：兼容个人 Free/Plus/Pro/Ultra、Workspace Starter/Team Standard/Team Premium/PAYG 与 GCP/Enterprise；严禁向 Workspace 用户展示消费者 Google One `/credits` 指引 |
| **6. 权限上限与双审批困惑** | 新建会话默认注入 `dangerously-skip-permissions`；[浏览器实测](../V1/browser-automation.md)发现同一 `toolCallId` 会收到两次 `request_permission` | 若企业管理员在 Gemini Admin Console 设了权限上限（禁 Turbo），启动可能失败而无降级入口；历史 `plan` 会话需防止被静默改模式；同一工具连弹两次相同标题审批卡令用户以为点击无效 | **策略感知降级 + 分步审批透出**：企业策略拒绝跳过权限时支持一键降级标准模式；尊重历史会话原模式；同 `toolCallId` 多次审批清晰标注子步骤与队列进度 |
| **7. 斜杠命令与问卷细节** | [`SkillCatalog.swift`](../../app/Sources/Store/SkillCatalog.swift) 硬编码 `agyBuiltinCommands`，`agyEphemeralCommands` 仅含 `usage` 与 `compact` | `/status`、`/help`、`/skills`、`/mcp` 等非持久查询若执行后会破坏 `reconcile_history` 锁死输入框；`QuestionnaireView` 未突出 `(Recommended)` 推荐项且缺少键盘快选 | **全量命令校准 + `/grill-me` 级问卷打磨**：实测校准全部瞬态命令与 `input.hint`；强化 `/plan` `/grill-me` `/goal` `/boost` `/teamwork` `/learn` 交互；问卷高亮推荐项并支持全键盘作答 |
| **8. 富 Markdown 与文件链接断层** | [`MarkdownBlockParser.swift`](../../app/Sources/Features/FocusSession/MarkdownBlockParser.swift) 未支持 GFM Alerts、Mermaid、`carousel`；`file://` 链接全部不可点 | 反重力高频输出 `> [!IMPORTANT]` 告警块、Mermaid 流程图以及 `[Foo.swift](file:///abs/path#L12-L30)` 行号引用，在当前画布中退化为普通引用或死链接 | **原生级阅读画布**：语义色渲染 GFM 五类告警块、支持 Mermaid 源码/结构化预览与轮播切换，工作区内 `file://#Lxx` 安全校验后支持行号胶囊定位与外部打开 |

---

## 2. P0：ACP 合规、多账号体系适配与 `/usage` 额度升级

### 2.1 移除 `brain` 私有目录扫描

1. 在 [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 中彻底移除 `.gemini/antigravity-cli/brain` 目录遍历及 `USER_INPUT` / `PLANNER_RESPONSE` 日志解析分支，不再访问 `~/.gemini` 下任何文件。
2. 保留 `UsageDatabase` 中已归档的历史汇总记录并在用量设置页明确说明统计边界；新增会话消耗仅来自 ACP `session/prompt` 响应 `usage` 与实时 `usage_update`。
3. 在单元测试中设置模拟 `~/.gemini/antigravity-cli/brain` 陷阱目录与文件访问监控，确保用量刷新全程零读取。

### 2.2 覆盖全账号形态的 `/usage` 额度解析

反重力支持差异显著的多类账号（个人 Free / AI Plus / AI Pro 试用与付费 / AI Ultra、Google Workspace 未授权 Starter Quota / Team Standard / Team Premium / Workspace PAYG、Google Cloud Project PAYG 与 Gemini Enterprise）：

1. **探测隔离**：维持现有安全契约——仅在只读 `Catalog` 连接的临时探测会话中，当 `available_commands_update` 明确声明 `usage` 命令后，才发送 `/usage` 查询，绝不污染用户工作区会话或计入用户提问统计。
2. **解析器升级（`parse_agy_quota`）**：
   - **双窗口与单窗口池**：精确解析各模型组（如 `Gemini Models`、第三方模型组）的 `Five Hour Limit Remaining` 与 `Weekly Limit Remaining` 及重置时间文本（保留原始时区说明）；兼容 Free / Plus / Starter Quota 仅有 `Weekly` 单窗口的情形。
   - **纯按量计费（Workspace PAYG / GCP PAYG）与 AI Credits 溢出状态**：识别 `/usage` 返回的 Pay-As-You-Go / AI Credits 状态段落，扩展 `QuotaPool`（或账户计费模式枚举）向 Swift 返回「按量计费（无 5 小时/每周固定配额桶）」状态与可读摘要，使顶栏 `QuotaPanel` 与刘海浮层优雅呈现按量状态，彻底消除对 PAYG 账号误报「未上报可识别的周期额度」。

### 2.3 账号感知的排障引导（严守企业 Workspace 边界）

在 `session.rs` 的 `error_text` 与 Swift 错误提示条中建立分类诊断规则：
- **未登录 / 令牌过期**：引导用户在终端运行 `agy` 完成登录（支持个人/Workspace Google 登录、企业 SSO Workforce Identity Federation 或 GCP 项目绑定），完成后点击「重新检测」即可恢复。
- **Workspace 服务未开启或无可用计划**：提示「当前 Google Workspace 账号尚未分配 Antigravity 权限或计划，请联系组织管理员在 Gemini Admin Console（`gemini.admin.google.com`）中启用」。
- **额度耗尽 / 预付积分不足 / 第三方模型未授权**：
  - 若错误信息指向组织预付积分或支出上限（如 *Out of prepaid AI credits*、*Spending limit reached*、*Pay-as-you-go usage not enabled*），明确提示联系 Workspace 管理员在 `gemini.admin.google.com` 配置组织 PAYG 积分或限额；
  - **绝对禁止**向 Workspace / 企业账号输出消费者 Google One 购买链接（`one.google.com/ai/credits`）或推荐仅限个人账号的 `/credits` 命令。

---

## 3. P0：连接驻留、目录规范化与权限进程平滑切换

### 3.1 修复工作目录规范化偏差

1. 在 [`lib.rs`](../../core/crates/sololab-core/src/lib.rs) 与 [`session.rs`](../../core/crates/sololab-core/src/session.rs) 中统一规范 `Antigravity` 的工作目录处理：
   - 实测 `agy acp` 在软链接项目目录（如 `~/work/app -> /Volumes/Code/app`）与临时目录（`/tmp -> /private/tmp`）下 `session/new` 记录的 `cwd` 与 `session/list` 返回的 `cwd` 是否保留符号链接或已解析为物理路径。
   - `session/load` 前置校验及侧栏项目文件夹归属匹配同时支持「原始标准化绝对路径」与「`canonicalize()` 物理路径」双向等价判定（复用 `history::same_dir`），确保软链接项目既能正常归组到侧栏文件夹，也能 100% 按原 `sessionId` 续接。

### 3.2 热连接驻留与进程级权限标志切换

1. **同模式连续追问零冷启动**：
   - 当会话在同一权限等级下连续对话时，不再于每轮 `end_turn` 后关闭 `agy acp` 进程，直接复用当前 `Link` 与已确认的 `SessionCatalog`，大幅压缩第二轮起的首字响应时间。
   - 空闲超时（无在途任务满 90 秒、切离当前会话满 30 秒或应用退至后台）时优雅关闭 `Link`，确保用户在终端运行 `agy` 续接同一会话时状态同步顺畅。
2. **跨权限边界与浏览器授权的无缝重连**：
   - `default`、`accept-edits`、`auto`、`plan` 四种标准模式之间切换时，直接在当前驻留连接上发送 `session/set_config_option`（或 `session/set_mode`），无需重启进程；
   - 仅当用户在上述标准模式与 `dangerously-skip-permissions`（完全访问权限，需变更进程启动参数）之间切换，或新授予/撤销了该会话的 Chrome DevTools MCP 时，引擎自动关闭旧进程，以新参数重启 `agy acp` 并通过 `session/load` 原 `sessionId` 无缝衔接，对话历史与草稿零闪烁。
3. **设置页实时握手诊断与路径热更新**：
   - 在设置页通过后台只读握手验证 `agy acp` 可用性、读取 `agentInfo` 版本与登录就绪态；修改自定义 `agy` 路径后即时重建连接并刷新模型目录，无需重启应用。

---

## 4. P1：模型家族（Neon / Carbon / Hydrogen / Orchestrator）与权限深度打磨

### 4.1 模型目录解析与菜单体验升级

反重力核心模型体系包含 **Gemini 4 Neon**（旗舰推理，支持 `Low / Medium / High / Extra(XHigh)` 思考档位）、**Gemini 4 Carbon**、**Gemini 4 Hydrogen**（全套餐可用）、**Orchestrator**（规划器 + 执行器双模型编排，如 Neon/Carbon 搭配执行模型）以及符合套餐资格的第三方模型：

1. **协议驱动 + 稳健家族聚合**：
   - 当 `agy acp` 通过 `configOptions` 分离提供 `model` 与 `thought_level` 时，在 `probe_session_catalog` 探测阶段按模型补齐精确思考档位列表（消除 `Conversation.swift` 中「跨模型思考档位未知即清空」的盲区）。
   - 当 `agy acp` 以扁平变体列表（如 `Gemini Neon (High)`、`Orchestrator (Neon)`）下发模型时，升级 [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) 的 `splitVariant`：支持 `Minimal / Low / Medium / High / XHigh / Extra / Max` 全量后缀识别，并对 `Orchestrator (...)` 保留服务端返回的真实代号描述（不再硬编码写死 `"Gemini 4 "` 字符串前缀，防止模型代际演进后显示错位）。
2. **会话模型权威持久化（防只读回放串改）**：
   - 一旦某会话在 `session/new` 或 `session/set_config_option` 中获得了 ACP 确认的 `modelId` 与 `thoughtLevel`，即写入 `ChatRecord` 作为该会话权威配置；后台只读 `readHistory` 进程的默认模型不得覆盖已有权威记录。
   - 对仅存旧显示名 `chat.model` 而缺 `modelId` 的历史记录，若名称精确或忽略变体空格匹配唯一项则自动迁移补齐 `modelId`；若原模型已下线或无权访问，在输入框上方以紧凑提示条引导一键切换至当前默认模型，不吞掉已输入的草稿。
3. **无权访问模型的即时反馈与回退**：
   - 当用户在免费/试用/Starter Quota 或未开 PAYG 的 Workspace 账号下选择了受限模型（如 Paid Pro 专属的 Neon 或第三方 Claude 模型），`session/set_config_option` 未确认切换时：不仅阻止在错误模型上盲发消息、完整保留草稿，还在模型选择器旁给出明确套餐/权限原因，并提供「改用 CLI 默认模型（如 Hydrogen）重试」快捷操作。

### 4.2 权限模式记忆、企业策略兼容与同工具分步审批

1. **新建默认 vs 既有会话模式尊重**：
   - 空白新建会话沿用用户偏好的默认模式（未设置时在支持列表下默认选择「完全访问权限」，并允许发送前随时在 `AccessModePicker` 切换为「默认权限」「自动允许编辑」「自动审批」或「规划模式」）；
   - 从侧栏打开终端已有的 `agy` 历史会话时，**严格保持原会话自身的 `modeId`**（例如用户在终端开启了 `plan` 规划模式，在 Sololab 续接时依然保持「规划模式」，绝不静默篡改为完全访问权限）。
   - 在设置页「Agent 与 ACP → Antigravity」卡片中新增「新建会话默认访问权限」选择器，让追求安全审批或受企业合规约束的开发者可自主将默认值改为「默认权限」或「自动审批」。
2. **企业权限上限（Preset Ceiling）自动兜底**：
   - 若组织管理员在 Gemini Admin Console 限制了最高权限预设（例如最高仅允许 `Request Review` 或 `Auto`，禁止 `--dangerously-skip-permissions`），当带该标志启动 `agy acp` 被拒绝或退出时，Rust 内核捕获错误后向 UI 返回结构化提示「当前组织策略不允许跳过权限确认」，并提供一键切换至标准权限模式继续发送。
3. **同一 `toolCallId` 多次审批请求的可视化区分**：
   - 针对实测中 `agy acp` 在同一 `toolCallId` 下连续发送多条独立 JSON-RPC `session/request_permission` 的场景：Rust 内核保持按请求 `id` 严格排队、绝不按 `toolCallId` 去重；
   -同时在 `Decision` 结构中附带队列待决计数（如 `pending_count`）并提取本次子请求的具体操作摘要（命令文本、目标 URL 或文件路径），在 [`PermissionCardView`](../../app/Sources/Features/FocusSession/PermissionCardView.swift) 抬头清晰展示（如 `权限确认 · 当前有 2 项待确认`），点击第一项后平滑过渡到第二项，消除「点了没反应」的错觉。

---

## 5. P1：斜杠命令、工作流技能与 `/grill-me` 问卷交互升级

### 5.1 斜杠命令全量对账与桌面端专有命令边界

1. **瞬态命令全量实测校准**：
   - 逐一实测 `agy acp` 暴露的内置命令（`/usage`、`/compact`、`/status`、`/help`、`/skills`、`/mcp`、`/model`、`/rename`、`/clear`、`/logout` 等）在执行后是否写入 `session/load` 回放历史。
   - 将所有不产生远端持久化轮次的只读/控制命令全部纳入 `agyEphemeralCommands` 与 `reconcile_history` 的瞬态豁免规则，彻底杜绝执行一次 `/status` 或 `/mcp` 后下次同步报「CLI 回放与本地记录不一致」锁死输入框的问题。
2. **保留参数提示（`input.hint`）与内置/技能自动分类**：
   - 解析 `availableCommands` 中的参数提示并在 `SlashSkillPickerPanel` 中展示；支持显式空列表清空旧会话命令。
   - 结合命令描述特征与内置清单优化 `classifyACPItem`，对 `/plan`、`/grill-me`、`/goal`、`/boost`、`/teamwork`、`/learn` 等核心开发工作流命令提供清晰的中文功能副标题提示（当原始描述为空或过短时补充辅助说明，不篡改命令名）。
   - 对依赖独立终端或特定宿主能力（如 `/schedule`、`/swarm` 或桌面端专属浏览器命令 `/browser`）的场景，按 ACP 实际返回忠实呈现结果；若当前已经存在 Sololab 会话级 Chrome 授权入口，在输入 `/browser` 时友好提示可通过输入框地球图标按会话启用 Chrome DevTools MCP。

### 5.2 `ask_question`（`/grill-me` 需求对齐问卷）细节打磨

反重力在执行 `/grill-me`、`/plan` 或遇到需求歧义时高频调用结构化 `ask_question` 工具。当前 [`QuestionnaireView.swift`](../../app/Sources/Features/FocusSession/QuestionnaireView.swift) 已有基础骨架，V2 将细节打磨到位：

1. **推荐项高亮**：识别选项前缀 `(Recommended)` / `（推荐）`，剥离冗余括号前缀后在行尾渲染符合设计系统的语义推荐胶囊（使用 `DS.Color.agent(.agy)` / `DS.Color.surfaceSelected` 与 `DS.Typography.captionMedium`，遵循 `DESIGN.md` 不硬编码色彩）。
2. **全键盘高效作答**：问卷处于活跃输入态时支持数字键 `1–9` 快速点选选项、`⏎` 进入下一题或提交、`Esc` 收起自由输入框焦点（不与主输入框快捷键冲突）。
3. **状态一致性与回放幂等**：
   - 提交答案后立即将当前问卷置为已提交锁定态，并在收到 `tool_call_update` 或下一轮回放时精确对齐每道题的已选答案（兼容结构化 `rawOutput.answers` 与 `"A1: ...\nA2: ..."` 文本格式）；
   - 若用户在未作答时点击「停止」、直接发送新消息插话或切换会话重连，旧问卷自动转为只读「已跳过 / 已结束」状态，不残留悬空的「提交答案」主按钮。

---

## 6. P2：富 Markdown / Artifact 画布、安全代码跳转与浏览器长页防护

### 6.1 GFM 告警块、Mermaid 与轮播块（Carousel）原生渲染

反重力系统提示词鼓励输出高质量结构化 Markdown（含 GitHub Flavored Markdown Alerts、Mermaid 图表与 `carousel` 多页片段）。在 [`MarkdownBlockParser.swift`](../../app/Sources/Features/FocusSession/MarkdownBlockParser.swift) 与 [`MarkdownStreamView.swift`](../../app/Sources/Features/FocusSession/MarkdownStreamView.swift) 中补齐：

1. **GFM 五类 Alerts（`> [!NOTE]` / `[!TIP]` / `[!IMPORTANT]` / `[!WARNING]` / `[!CAUTION]`）**：
   - 识别引用块首行标记，按类型映射 SF Symbol 图标与 `DESIGN.md` 语义色（如 `NOTE/TIP` 用 `DS.Color.accent` / `DS.Color.statusSuccess`，`WARNING` 用 `DS.Color.statusWarning`，`CAUTION` 用 `DS.Color.statusDanger`，底色统一用 `DS.Color.surfaceSunken` + 左侧 `DS.Size.guideLineWidth` 引导条，绝不硬编码 RGB 或分支判断 `colorScheme == .dark`）。
2. **````carousel` 轮播块与 `<!-- slide -->` 分页**：
   - 解析四反引号 `carousel` 围栏及内部 `<!-- slide -->` 分隔符，渲染带紧凑「上一页 / 下一页 + `1 / N` 等宽页码」头部控制条的卡片容器，支持嵌套代码块与表格流式闭合。
3. **Mermaid 代码围栏优化**：
   - 对 ```` ```mermaid ```` 围栏提供语法高亮清晰可读的结构视图与一键复制 Mermaid 源码按钮（后续可按需接入本地离线纯矢量布局预览，绝不向外部第三方渲染服务发送用户代码或架构图文本）。

### 6.2 工作区内 `file://` 行号链接安全交互

反重力在回复中严格使用 `[BlockView.swift](file:///Users/.../BlockView.swift#L10-L20)` 格式引用代码文件。当前 `MarkdownStreamView` 因安全策略一刀切禁用了非 `http/https/mailto` 链接，导致所有代码引用无法交互：

1. **严格工作区边界校验**：仅当 `file://` URL 解析为绝对规范路径，且位于当前会话所属 `WorkspaceProject` 目录（或该独立会话专属目录）之内、目标为普通文件（非 `.app`、非系统目录、非可执行二进制包）时，才启用交互，其余一律降级为纯文本路径展示并允许复制。
2. **原生操作菜单**：渲染为紧凑等宽文件胶囊（例如 `BlockView.swift:10–20`），左键点击或右键菜单支持「在默认编辑器中打开」「在 Finder 中显示」与「复制相对路径与行号」，绝不直接调用 `NSWorkspace.open` 执行任意未知脚本。

### 6.3 子 Agent 过程透出与 Chrome 长页面保护

1. **子 Agent 与并行研究步骤清晰化**：优化 `TurnGrouping` 与 `ProcessGroupView` 对反重力 `invoke_subagent` / `send_message` / `manage_task` 等协作工具的图标与标题提炼（例如直接展示 `子 Agent · Codebase Researcher` 及状态），折叠摘要行直观统计子任务数。
2. **Chrome 浏览器长页面与快照脱敏加固**（针对 [浏览器方案长页面对照实测](../V1/browser-automation.md#长页面对照)）：
   - 当浏览器会话单轮连续发生高频重复 `wait_for` / 快照重试（如超过阈值仍无新进展）时，在输入框上方浏览器状态栏温和提示「页面内容较长或加载缓慢，可随时点击停止并在 Chrome 中定位到目标区域后再继续」，不擅自替用户中断正常长任务；
   - 当当前会话已开启 Chrome 授权且同时允许文件读取工具时，在授权提示中明确说明「Agent 读取本地临时快照文件的内容受其自身工具规则约束；浏览含敏感信息的网页时建议切换为询问权限模式」。

---

## 7. 分阶段交付计划与验收标准

每次 UI 修改前阅读 `DESIGN.md` 与 `app/Sources/DesignSystem/Components/*.meta.swift`，改动后必跑 `swift scripts/ds-validate.swift && swift build --package-path app`；内核与桥接改动必跑 `cargo test --manifest-path core/Cargo.toml --workspace --locked`、`./scripts/build-core.sh` 与 `python3 scripts/test-app.py`。每个功能板块独立使用中文 commit 提交。

| 阶段 | 独立提交板块 | 自动化测试与真机验收通过标准 |
| --- | --- | --- |
| **P0-1** | 移除 `brain` 日志扫描、全账号 `/usage` 解析与企业报错隔离 | 沙盒断言刷新用量零访问 `~/.gemini`；`parse_agy_quota` 覆盖个人双窗口、Starter 单窗口、Workspace Team 与 PAYG 纯按量报告；Workspace 报错零出现 Google One 链接 |
| **P0-2** | 目录软链接规范化对齐、热连接驻留与设置页探针 | 软链接项目目录可正常列出并按原 `sessionId` 续接；同模式连续 3 轮对话复用同一 `agy` PID；切换完全访问模式自动重连 `session/load` 不丢历史；改路径免重启生效 |
| **P1-1** | 模型家族选择器升级、会话权威模型记忆与无权模型回退 | Neon / Carbon / Hydrogen / Orchestrator 及思考档位准确分组；后台 `readHistory` 不覆盖会话选定模型；模拟受限模型拒绝切换时草稿保留且可一键回退默认模型 |
| **P1-2** | 默认权限偏好、企业策略降级与同工具多审批阶段提示 | 终端 `plan` 模式历史打开后保持 `plan` 模式；模拟 `--dangerously-skip-permissions` 被拒绝时可一键降级发送；同一 `toolCallId` 连续两条审批请求清晰显示待决进度并逐条回传原 `optionId` |
| **P1-3** | 斜杠命令瞬态校准、参数提示与 `/grill-me` 问卷升级 | 执行 `/usage`、`/compact`、`/status` 等命令后同步历史零对账冲突；问卷高亮 `(Recommended)`、支持数字键与回车操作，停止或插话后旧问卷立即只读锁定 |
| **P2-1** | GFM Alerts / Carousel / Mermaid 渲染与工作区安全 `file://` 定位 | 浅色与深色主题下五类 Alerts、多页 Carousel 流式闭合与工作区内 `file://#L10-L20` 交互全部通过 `DesignLab` 双主题检视与 `ds-validate.swift` 零警告；工作区外 `file://` 严格拦截 |
