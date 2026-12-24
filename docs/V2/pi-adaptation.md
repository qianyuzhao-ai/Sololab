# V2 · Pi 深度适配计划书

> 2026-12-24 已完成 P0-1 至 P2-1。第 1–7 节保留原始方案，第 8–16 节记录实现、实测结果与当前适配器的限制。安装和操作步骤见 [应用说明](../../app/README.md#使用-pi)。

**定位**：Pi 拥有高度可定制的多模型接入、提示词模板、Skills 与 TypeScript 扩展（Packages / Hooks / Custom Tools）生态，但其 ACP 桥接层 `svkozak/pi-acp`（基线版本 `pi` 1.10.0+、`pi-acp` 0.0.36+）以终端 RPC 模式驱动，存在较多面向终端/Zed 的默认行为。V2 的目标是在承接初版适配结论的基础上，彻底解决双重冷启动高延迟、TUI 启动横幅刷屏、文本附件硬报错、API 登录超长模型列表与全量预探测卡顿、粗暴杀进程插话、斜杠命令分类失准及扩展会话漂移等细节问题，让 Pi 在 Sololab 原生 GUI 下既保留完整的扩展生产力，又具备干净利落的桌面级体验。

**协议与范围边界**：
- **通信协议**：会话管理、消息收发、模型配置、扩展问答、取消、对话历史发现与续接严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)，唯一交互链路为 `SwiftUI → UniFFI → Rust Core → 本地 stdio ACP → pi-acp`（由 `pi-acp` 内部管理 `pi --mode rpc` 并扫描映射终端会话列表）。Sololab 正式代码、安装/调试脚本与自动化测试均**禁止**直接启动 `pi` 普通 CLI 或 RPC 模式、直接调用 Pi TypeScript SDK / 模型接口，或修改 `~/.pi/agent/settings.json`、读取凭据与 `~/.pi/pi-acp/session-map.json`。
- **本地历史记录扫描保留（维持现状）**：保留现有 [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 对 `PI_CODING_AGENT_DIR` / `PI_CODING_AGENT_SESSION_DIR`（`~/.pi/agent/sessions`）的只读目录扫描与历史记录同步逻辑（与 Codex、反重力保持一致，确保终端创建的本地历史用量与活动记录完整同步并按自然日去重合并），不在 V2 做移除改造；Sololab 内的会话列表与对话回放继续走 ACP `session/list` / `session/load`，实时单轮消耗（热驻留 `/session` 差值与 `usage_update.cost` 差值）与上下文水位（`usage_update`）继续走 ACP 原生链路。

---

## 1. 现状诊断：V1 与初版接入中的 8 处粗糙细节

结合当前仓库 `0.1.10` 代码、`scripts/install-pi-acp.sh` 及 `pi-acp` 0.0.36 实现核查，以下细节直接影响日常主力使用体验：

| 维度 | 现有代码与位置 | 当前痛点与隐患 | V2 目标状态 |
| --- | --- | --- | --- |
| **1. 双重冷启动与统计串行开销** | [`session.rs`](../../core/crates/sololab-core/src/session.rs) 每轮结束关闭 `pi-acp`，且每轮前后各发一次 `/session`；`pi` 新建会话默认联网查 npm 更新 | 用户每发 1 条消息，底层实际经历「Node + Pi 进程重启 + 扩展重载 + ~1s 版本检查 + 3 次串行 prompt 往返」，体感明显拖沓 | **极速热驻留架构**：受管启动器注入 `PI_SKIP_VERSION_CHECK=1` 省去联网阻塞；热连接驻留复用上轮 `/session` 基线，连续追问零冷启动、统计开销减半 |
| **2. TUI 启动通告刷屏** | `pi-acp` 会话启动时将版本、已加载 context/skills/prompts/extensions 及更新提示作为 `agent_message_chunk` 推入对话 | 首屏混入大段终端风格环境清单，既显得像粗糙命令行套壳，又可能因 `session/load` 回放差异触发 `reconcile_history` 对账冲突 | **启动环境信息收敛**：不改用户 `~/.pi` 配置，在引擎/视图层将首轮前启动通告收纳为轻量「已加载环境摘要」胶囊，并与历史对账解耦 |
| **3. 文本附件硬报错** | `pi-acp` 默认关闭 `embeddedContext`；`session.rs` `validate_prompt` 遇到文本附件直接报错阻断 | 用户拖入 `.swift` / `.md` 等常见代码文本直接提示「不支持内嵌文本附件，请移除后重试」，而 `pi-acp` 实际支持环境变量开启或明文降级 | **受管开启 + 可控降级双保险**：受管 `pi-acp` 验证开启 `PI_ACP_ENABLE_EMBEDDED_CONTEXT=true`；未声明能力的自定义入口在发送前提供正文转换预览确认 |
| **4. 插话强杀 `pi` 进程** | [`RustCoreEngineClient.swift`](../../app/Sources/EngineBridge/RustCoreEngineClient.swift) `interject` 直接 `session/cancel` | 打断正在跑长任务的扩展或工具链，浪费已执行进度 | **接入原生 `_session/steering`**：握手识别 `_meta.steering.supported`，在当前工具结束后经 Pi `steer` 无损注入新指令 |
| **5. 命令分类与参数提示缺失** | [`SkillCatalog.swift`](../../app/Sources/Store/SkillCatalog.swift) 将非 `skill:` 命令全归为 `.command`；`piEphemeralCommands` 误含 `mcp`、漏 `queue`；未读 `input.hint` | 内置命令、提示词模板与扩展命令混杂；显式空命令列表无法清空旧缓存；命令带参用法（如 `/name <name>`、`/compact [instructions]`）无提示 | **精细命令目录**：保留 `input.hint`、支持显式空列表清空、校准瞬态命令集、明确区分 Pi 已加载 `skill:*` 与本地候选技能 |
| **6. 自动重试与迟到思考流** | `pi-acp` 在上游 API 波动自动重试时会流式推送每次尝试的报错原因，成功后再继续吐字；部分模型迟到推理受 `PI_ACP_THINK_HOLD_MS` 控制 | 若将中间重试提示误当终态错误或与正文混排，会造成界面状态跳变；扩展 `notify` 消息与普通回复缺少边界 | **韧性流式状态机**：直到 `session/prompt` 最终返回才判定轮次成败，优雅展示重试恢复过程；保持迟到 `agent_thought_chunk` 插入正文之前 |
| **7. 扩展切会话与 TUI 边界** | `pi-acp` 明示扩展调用 `ctx.fork` / `ctx.switchSession` / `ctx.navigateTree` 后重载会回到原会话；`ctx.ui.custom` / `input` / `editor` 被自动取消 | 扩展切会话后继续发送会导致本地缓存与原 ID 回放严重错位锁死；用户点无参 `/review` 触发 TUI 选择器时静默取消不明所以 | **漂移防护与诚实引导**：检测会话分支切换风险并引导刷新侧栏新会话；对 TUI 受限交互明确给出「改用带参数命令」的可执行提示 |
| **8. API 多模型列表爆炸与 O(N) 探测卡顿** | [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) 对 `.pi` 全量平铺进 `NSMenu` 且每行嵌套思考子菜单；[`session.rs`](../../core/crates/sololab-core/src/session.rs) `probe_session_catalog` 逐模型串行发 `set_config_option` | API Key 登录常返回数十至上百个 `<provider>/<model>`（含日期快照与行业衍生版），原生菜单撑满全屏不可搜、满屏重复 `openai/` 前缀，且后台逐个切模型预探测极易触发 15s 超时 | **可搜索 Popover 面板 + 按需探测**：跳过大目录 O(N) 预探测；提供搜索框、Provider 筛选、星标收藏与最近 5 个置顶、快照/变体折叠、底部独立思考强度及按钮去前缀展示 |

---

## 2. P0：本地历史记录同步协同与热驻留低开销用量统计

### 2.1 保留本地会话目录历史同步逻辑

1. **维持现有历史扫描不变**：保留 [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 对 `PI_CODING_AGENT_DIR` / `PI_CODING_AGENT_SESSION_DIR`（`~/.pi/agent/sessions`）的本地会话历史只读扫描、归一化计数提取及与本机 ACP 轮次记录按自然日去重汇总的既有能力，确保用户在终端或跨客户端创建的 Pi 历史记录能够持续完整同步。
2. **对话列表与原 ID 续接继续走 `pi-acp`**：侧栏对话历史发现与消息回放通过 `pi-acp` 的 `session/list`（由 `pi-acp` 内部扫描 Pi 会话目录返回标准会话条目）与 `session/load` 对账同步，保持连接语义与本地统计一致。

### 2.2 热驻留下的 `/session` Token 差值与 `usage_update` 协同

1. **前置条件严格校验**：仅当握手 `agentInfo.name == "pi-acp"`（已验证兼容版本，如 `0.0.36` 及后续通过契约测试的版本）、`can_load == true` 且当前会话 `available_commands_update` 明确包含 `session` 命令时，才启用 `/session` Token 差值采集。
2. **削减一半统计往返开销**：
   - 首次建立连接（`session/new` 或 `session/load`）后采集一次初始 `PiTokens` 基线保存在 `Link` 内；
   - 在热连接驻留期间，每一轮 `end_turn` 后采集的 `after` 计数在算出本轮增量（`input = Δin + Δcache_read + Δcache_write`，`cachedRead = Δcache_read`，`output = Δout`，`total = Δtotal`）的同时，直接滚动更新为下一轮的 `before` 基线——**连续追问期间无需在用户发消息前再阻塞等待一次前置 `/session` 查询**；
   - 统计请求与对话严格隔离：绝不写入 `TurnView.blocks`、SQLite 聊天记录、会话标题或未读摘要；若遇到 `/compact`、会话分支切换或超时导致计数缺失/回退，本轮 Token 记为 `None`（界面显示 `—`，绝不填 `0`），且查询失败绝不自动重发用户提问。
3. **上下文水位与美元费用解耦**：
   - `usage_update` 上报的 `(used, size)` 独立驱动输入框 `ContextUsageRingView`（注意刚执行 `/compact` 后 Pi 可能暂缓上报新计数，保留上一确认值或等待下轮模型响应刷新，不闪零）；
   - `usage_update.cost` 为 Pi 累计会话美元费用（为 `0` 时 `pi-acp` 会省略该字段），继续通过 [`UsageCost::since`](../../core/crates/sololab-core/src/usage.rs) 在具备明确基线时计算单轮增量费用；Pi 无账户周期配额接口，`QuotaPanel` 明确隐藏周期条并在提示中说明「Pi 按所选上游模型 API 计费，不提供账户周期配额」。

---

## 3. P0：极速启动、热连接驻留、原 ID 续接与启动信息收纳

### 3.1 受管启动器提速与双层健康度探针

1. **消除每次新建会话的联网版本检查阻塞**：
   - `pi` 默认在每次 `session/new` 时联网检查 npm 新版本（最高阻塞约 1 秒），且在开启静默启动时仍可能输出新版本提示干扰对话流。
   - 更新 [`scripts/install-pi-acp.sh`](../../scripts/install-pi-acp.sh)（或在 Rust 派生 `pi-acp` 子进程环境变量中）默认设置 `PI_SKIP_VERSION_CHECK=1`。该变量仅作用于 Sololab 启动的 ACP 子进程，**完全不修改用户全局 `~/.pi/agent/settings.json`**。
2. **设置页双层诊断与终端认证引导**：
   - 在设置页「Agent 与 ACP → Pi」卡片中分别校验 `pi-acp` 适配器与底层 `pi` 可执行文件是否就绪：
     - 缺 `pi`：提示先在终端安装并配置模型服务商（`npm install -g @earendil-works/pi-coding-agent`）；
     - 缺 `pi-acp`（或误选了 `pi` 本体）：提示运行 `./scripts/install-pi-acp.sh` 安装项目验证过的受管适配器；
     - 握手成功但未配置可用模型/认证：识别 ACP `authMethods`（Terminal Auth）或认证错误，提供一键复制 `pi-acp --terminal-login`（或在终端运行 `pi` 完成 API Key / 登录配置）的清晰指引；
     - 已就绪：展示 `pi-acp` 版本与协商能力（列表、续接、图片、内嵌上下文、运行中插话）。
   - 修改自定义 `pi-acp` 路径后支持免重启热重建 `AgentConnection`。

### 3.2 热连接驻留、优雅释放与原会话续接

1. **活跃会话热驻留**：
   - 一轮对话完成后保留当前会话专属的 `pi-acp` 连接（避免重复冷启动 Node、`pi --mode rpc` 及重新加载全部 TypeScript 扩展）；
   - 当会话空闲超时（无在途任务满 90 秒、切离当前会话满 30 秒或应用退至后台）或关闭会话时，若协议支持则先发送 `session/close` 再优雅回收子进程组，确保终端随时可通过 `pi /resume` 接管同一会话。
2. **严格按原 ID 发现与续接**：
   - 通过 `session/list`（携带项目规范化 `cwd` 并跟随 `nextCursor` 分页，遇重复游标中止并标记不完整）列出既有会话，按 `(Provider::Pi, sessionId)` 去重；
   - 打开既有会话时先渲染本地 SQLite 快照，再以原 `cwd` 与原 `sessionId` 调用 `session/load` 暂存回放并对账合并；加载失败或原目录缺失时降级为本地只读预览并 100% 保留未发送草稿，**严禁退化为隐式新建会话或改连最近一次会话**。

### 3.3 TUI “Startup Info” 启动环境信息的原生收纳

`pi-acp` 在未配置 `quietStartup: true` 的环境中，会在会话建立初期推送包含 Pi 版本、已加载 Context 文件、Skills、Prompt Templates 和 Extensions 列表的启动文本块：

1. **不篡改用户配置**：Sololab 绝不私自读写 `~/.pi/agent/settings.json` 去开启 `quietStartup`。
2. **首轮前通告隔离与折叠展示**：
   - 在 Rust `Turn` / 会话初始化阶段，对于**首条用户提问发出之前**由 `pi-acp` 主动推送的启动环境信息块，将其归入会话级只读环境元数据（或在时间线顶部渲染为默认收起的单行「Pi 会话环境 · 已加载技能与扩展详情」摘要条，点击可展开查看完整加载清单，正因如此用户反而能直观核对当前项目信任加载了哪些扩展与技能）；
   - 在 [`history.rs`](../../core/crates/sololab-core/src/history.rs) `reconcile_history` 中，由于对账锚点从第一条 `Output::Prompt` 开始切分轮次（`collect_turns`），确保首轮前的环境摘要块不会破坏后续 `session/load` 历史对账，也不会被误当成上一轮 AI 回复的正文预览。

---

## 4. P1：附件能力进阶、模型思考配置、流式韧性与无损插话

### 4.1 内嵌文本附件开启与优雅降级

1. **受管环境开启 `embeddedContext`**：
   - `pi-acp` 0.0.36 原生支持通过环境变量 `PI_ACP_ENABLE_EMBEDDED_CONTEXT=true` 在 `initialize` 握手中正式声明 `promptCapabilities.embeddedContext: true` 并接收标准 `resource` 块。
   - 在 `scripts/install-pi-acp.sh` 生成的受管启动器中启用该开关，并在真机验收中核对携带代码/Markdown 附件发送后的 `session/load` 回放与 `reconcile_history` 匹配逻辑（确保附件回放形态与本地 `Output::Prompt` 严格对齐，不触发误报锁死）。
2. **未声明能力时的发送前可控转换**：
   - 若用户指定了外部未开启 `embeddedContext` 的自定义 `pi-acp`（握手 `resources == false`），在 [`Composer.swift`](../../app/Sources/Features/Composer/Composer.swift) 发送前检测到文本文件附件时，不再等到 Rust 层冷冰冰报错，而是弹出紧凑确认提示：「当前 Pi 适配器未开启内嵌资源块，是否将 `foo.swift` 等文件转为可预览的内联文本片段发送？」用户确认并查看范围后再发送，取消则原样保留草稿；
   - 对图片按 `promptCapabilities.image` 发送；对不支持的音频或超大二进制文件明确点名文件名并保留草稿，绝不静默丢弃。

### 4.2 API 多模型可搜索面板、按需思考强度探测与流式重试打磨

Pi 通过多服务商 API Key（如 OpenAI、DeepSeek、Anthropic、OpenRouter 或自定义扩展网关）登录时，`pi-acp` 会将全部可用模型以 `modelId = "<provider>/<id>"`、`name = "<provider>/<Name>"`（或 `"<id> (<provider>)"`）平铺在 `configOptions[id="model"].options` 中，总量常达数十至数百项。必须从**内核探测复杂度**与**桌面选择器交互**两端同时治理：

1. **消除启动时 O(N) 逐模型预探测风暴（按需懒加载思考档位）**：
   - 现有 [`session.rs`](../../core/crates/sololab-core/src/session.rs) `probe_session_catalog` 会在临时会话中对 `catalog.models` 的每一项串行发送 `session/set_config_option`，而 `pi-acp` 每次切换模型都会重新向 `pi` 查询 `get_state` + `get_available_models` + `get_available_thinking_levels`。当模型达到数十至上百个时，串行切换不仅耗时数秒，更会直接触发 15 秒超时（`读取模型列表超时`）。
   - **改造规则**：当 `provider == Provider::Pi`（或任意 Agent 返回的 `catalog.models.len() > 8`）时，`probe_session_catalog` **跳过启动时逐模型 `set_config_option` 循环**，仅采集初始 `session/new` 返回的完整 `models` 列表与当前激活模型的 `thought_levels`。
   - **按需刷新与缓存**：当用户在面板或会话中切换至尚未缓存 `ModelEffort` 的模型时，通过当前活跃热驻留连接（或轻量单次 `session/set_config_option`）即时获取该模型的 `thought_levels` 并写入内存 `agentCatalogs` 缓存（复杂度从 `O(N)` 降至 `O(1)`）；若原选思考档位不在新模型支持列表内，自动回退至新模型的 `current` 默认档位，设置失败则恢复上次确认值并提示原因。
   - **旧版 `modes` 过滤与档位名清洗**：继续保持 `session.rs` 对 Pi 旧版 `modes` 与 `current_mode_update` 的过滤（避免 `Composer` 误将思考档位渲染为权限审批选择器）；对 `pi-acp` 下发的 `"Thinking: medium"` 显示名自动剥离冗余 `"Thinking: "` 前缀，回传时严格保留原始 `value`。

2. **可搜索模型与思考强度 Popover 面板（替代超长扁平 `NSMenu`）**：
   - 将 [`ModelEffortPicker`](../../app/Sources/Features/AgentRegistry/AgentPicker.swift)（以及 [`SettingsView.swift`](../../app/Sources/Features/Settings/SettingsView.swift) 中的「默认模型」选择器）升级为遵循 `DESIGN.md` 令牌的可搜索 **Popover 面板**（在 `DESIGN.md` 补充语义化面板尺寸令牌并经 `swift scripts/ds-theme.swift` 生成，严禁硬编码宽高与间距）：
     - **顶部即时搜索与全键盘导航**：顶部复用单实例 [`SearchField`](../../app/Sources/DesignSystem/Components/SearchField.swift)（遵守 `maxPerView: 1`、`maxLabelChars: 24`，占位符 `"搜索模型或服务商…"`），弹出自动聚焦；支持按模型显示名、原始 `modelId` 与 `provider` 大小写不敏感子串/分词过滤，支持 `↑` / `↓` 移动高亮、`⏎` 选中、`Esc` 清空搜索词或关闭浮层。
     - **Provider 命名空间解析与筛选条**：自动从 `<provider>/<id>` 与 `<provider>/<Name>` 提取 `provider`（如 `openai`、`deepseek`、`anthropic`、`openrouter` 等）。当存在多个服务商或已收藏项时，搜索框下方提供紧凑横向胶囊筛选条（`全部`、`★ 收藏`、各 `<provider>`）；在具体服务商分组内自动剥离模型名前缀 `<provider>/`，消除满屏重复前缀的视觉噪音。
     - **「★ 星标收藏」与「最近使用（最多 5 个）」置顶**：
       - 每行模型右侧提供星标收藏开关（悬停显示、已收藏常驻高亮），按 `(agent, modelId)` 持久化在 `AppSettings` 中，固定置顶于「收藏」分区；
       - 自动按选用时间倒序维护当前 Agent **最近使用的最多 5 个模型**（自动剔除当前目录中已失效的 ID，并与已展示的收藏项去重），让日常 95% 的主力模型切换无需滚动与输入即可一键直达。
     - **日期快照与衍生变体默认折叠降噪**：
       - 在未输入搜索词的浏览态下，对同一基础模型族识别日期快照后缀（如 `(2024-08-06)`、`(2024-11-20)`、`-20250514` 等日期模式）与垂直/实验衍生后缀（如 `Healthcare`、`Daybreak *`、`Preview` 等同前缀次级变体），默认仅平铺主干型号，将次级变体收纳进同组「展开 N 个快照与变体」折叠行；
       - **搜索自动穿透折叠**：一旦用户输入任何搜索词，立即跨全部主干与已折叠快照/变体进行全量匹配并直接平铺结果，确保任意特定版本快照均可秒级定位。
     - **底部独立「思考强度」控制区（解耦行内二级子菜单）**：
       - 移除过去每行模型右侧嵌套 `>` 子菜单的繁琐悬停路径，点击列表中的模型行即直接切换模型；
       - 面板底部固定独立的 `surface-sunken` 配置栏，集中展示当前选中模型的可用思考强度档位（如 `off` / `minimal` / `low` / `medium` / `high` / `xhigh`，无推理档位的模型显示「该模型无思考强度选项」，按需探测返回前显示平滑加载态；若 Agent 同时具备 `speeds` 档位亦在此区并列管理）。
     - **输入框底部按钮隐藏 `provider/` 前缀**：
       - `Composer` 底部的 `ModelEffortPicker` 按钮文案默认剥离 `<provider>/` 前缀，仅紧凑展示纯模型名称与思考强度（如将 `openai/GPT-5.4 medium` 显示为 `GPT-5.4 medium`）；
       - 悬停 `.help(...)` Tooltip 与无障碍标签保留完整 `<provider>/<model>` 标识与思考档位（如 `模型与思考强度：openai/GPT-5.4 · medium`），兼顾工具栏简洁度与多服务商溯源准确性。

3. **上游自动重试与迟到思考片段处理**：
   - `pi-acp` 在上游模型限流或瞬时故障自动重试时，会在 `session/prompt` 结束前流式发出重试提示并可能自动恢复：内核必须以 `session/prompt` 的最终 JSON-RPC 响应为准结束整轮，不因中途提示提前中断观察循环；
   - 保持迟到 `agent_thought_chunk`（受 `PI_ACP_THINK_HOLD_MS` 缓冲后仍可能晚于首段正文到达）归入末尾正文前的 `Output::Thought`，绝不切碎或覆盖正在流式渲染的 Markdown 正文。

### 4.3 运行中无损插话（`_session/steering`）

1. 在 `Link::handshake_inner` 中读取 `init["_meta"]["steering"]["supported"] == true`。
2. 当 Pi 会话正在执行工具或生成回复时，用户点击「插话」优先发送 `_session/steering`（设置 `_meta.steering.idleBehavior: "promptRequired"` 防止在轮次刚结束瞬间产生竞态重复新轮）：
   - 返回 `outcome: "injected"` 时，将插话内容追加至当前轮流中，由 `pi` 在当前工具结束后平滑接纳；
   - 返回 `promptRequired` 时无缝转为常规下一轮 `session/prompt`；
   - 用户点击红色「停止」按钮时，仍走标准 `session/cancel` 中止当前轮并保留排队队列。

---

## 5. P1：Pi 扩展（Extensions / Packages / Skills）深度适配与边界透明化

遵循核心原则：**让 Pi 进程自行加载并执行用户信任的扩展与钩子，Sololab 不运行 TypeScript、不代管包安装，只把 ACP 透出的每一分能力做到极致清晰。**

### 5.1 斜杠命令、提示词模板与 Skills 目录治理

1. **修复空列表更新与保留参数提示**：
   - 允许显式空的 `available_commands_update` 清空当前会话过期命令，切换会话绝不串用上一会话的扩展命令清单；
   - 解析 `input.hint` 并在 `/` 面板与输入框占位提示中展示参数格式（如 `/compact [instructions...]`、`/autocompact on|off|toggle`、`/name <name>`）。
2. **校准瞬态命令与技能来源标识**：
   - 修正 [`SkillCatalog.swift`](../../app/Sources/Store/SkillCatalog.swift) 中的 `piEphemeralCommands`：移除不属于 `pi-acp` 内置瞬态命令的 `"mcp"`（避免用户安装 MCP 扩展命令产生交互时被误判），核验 `/session`、`/compact`、`/autocompact`、`/export`、`/name`、`/queue`、`/steering`、`/follow-up`、`/changelog` 在 `session/load` 下的真实回放行为并同步至 `reconcile_history`；
   - 将 `skill:<name>` 归入「技能」分区（并注明由 Pi 当前项目信任加载）；对工作区 `.agents/skills` 本地扫描出但未出现在 `availableCommands` 中的条目（可能因用户在 Pi 中关闭了 `enableSkillCommands` 或项目尚未获信任），不混装成已激活的 `/skill:` 命令，避免点击后报错找不到命令；
   - 对 `/model`、`/thinking`、`/clear` 等 `pi-acp` 明示未实现、需改用客户端 UI 控件的命令，若用户输入则温和提示直接使用输入框下方的「模型选择器」或侧边栏「新建会话」。

### 5.2 扩展交互问答（`confirm` / `select`）与 TUI 限制引导

1. **首次使用与审批边界持续透明**：
   - 保留空会话提示：「Pi 的工具审批由扩展控制。未配置审批扩展时，工具可能直接执行。」绝不把事后 `tool_call` 或文件 Diff 伪造成执行前拦截点。
2. **精确回传 `ExtensionQuestion`**：
   - 收到 `session/request_permission` 时，按连接代次、`sessionId` 与原始 JSON-RPC `id`（严格保留数值或字符串原始类型）绑定待办；
   - 当结构化输入表明为扩展 `confirm` 或 `select` 时，渲染为 `ExtensionQuestion` 样式卡片（左侧使用 `DS.Color.agent(.pi)` 竖条，抬头标为 `扩展询问`），完整保留题目、说明文本与原始选项顺序；
   - 即使多个选项 `kind` 全为 `allow_once` 或选项文本相近，点击任一项必须精确回传其对应的原始 `optionId`（`outcome: "selected"`）；点击明确拒绝选项仍发 `selected`，仅点击停止或关闭会话才发 `outcome: "cancelled"`。
3. **不支持的 TUI 控件（`input` / `editor` / `custom`）友好降级**：
   - `pi-acp` 0.0.36 不支持自由文本弹窗 `ctx.ui.input` / `editor` 及终端专属交互组件 `ctx.ui.custom`（会在 RPC 层自动取消并在聊天流输出提示）。
   - Sololab 除清晰展示适配器原提示外，针对检测到 `input/editor` 请求的卡片明确标注「当前 Pi ACP 适配器暂不支持自由输入弹窗，建议取消后通过带参数的斜杠命令直接传入参数（例如 `/review uncommitted`）」，绝不阻塞后续轮次或造成永久等待。

### 5.3 结构化文件 Diff、1-Based 行号定位与会话漂移防护

1. **文件编辑快照 Diff 与安全行号定位**：
   - `pi-acp` 会在 `edit` 执行前对目标文件做快照，完成时输出结构化 `oldText` / `newText` 并推算 1-based 行号附在 `locations`（已解析为基于会话 `cwd` 的绝对路径）。
   - Sololab `DiffPreviewView` 仅在存在可靠 `oldText/newText` 时渲染增删对比（缺前序快照时不捏造删除行）；对经校验位于工作区内的 `locations` 文件路径与行号提供一键在外部编辑器定位或 Finder 显示。
2. **扩展触发会话切换（`fork` / `switchSession` / `navigateTree`）防护**：
   - `pi-acp` 明示：当扩展内部调用 `ctx.newSession`、`ctx.fork` 或 `ctx.switchSession` 后，当前活跃连接会指向新会话，但重载原 `sessionId` 会回到旧会话；调用 `ctx.navigateTree` 切换对话树分支后，重载只显示新分支。
   - 在真机专项测试中记录此类命令前后的事件特征：一旦检测到会话标题/状态异常跳变或后续 `reconcile_history` 发现分支分叉（非截断损坏），不再简单锁死会话，而是保留本地完整记录快照、提示「检测到 Pi 扩展切换了会话分支，点击刷新侧栏以加载新分支或从原分支重新同步」，绝不靠猜测聊天文本私自篡改 `sessionId`。

---

## 6. P2：跨项目并发稳定性与浏览器 MCP 演进门槛

1. **多会话并发与请求隔离**：
   - 验证两个不同项目的 Pi 会话同时运行、同时产生 JSON-RPC 请求 ID 相同的扩展询问（如均为 `id: 7`）时，反序作答、单路取消、后台通知点击跳转、斜杠命令目录与 Token 差值统计彼此 100% 隔离不串线。
2. **Chrome DevTools MCP 动态门禁**：
   - `pi-acp` 0.0.36 虽在 `session/new` / `session/load` 参数中接收 `mcpServers`，但尚未将其转交给底层 `pi`（目前用户若在 Pi 侧自行配置了 `pi-mcp-adapter` 扩展，其工具会作为普通扩展工具流式展示，不受 Sololab 地球按钮控制）。
   - 在 `pi-acp` 上游正式转交 ACP `mcpServers` 并通过 Sololab 本地回环测试页「授权注入 → 点击读值 → 原 ID 续接 → 撤权零调用 & 进程组回收」全套真机验收前，`BrowserAccess` 对 `.pi` 保持关闭，并在设置页能力说明中诚实标注原因，绝不虚假点亮开关。

---

## 7. 分阶段交付计划与验收标准

每次提交前内核执行 `cargo test --manifest-path core/Cargo.toml --workspace --locked` 与 `./scripts/build-core.sh`；Swift UI 改动执行 `swift scripts/ds-validate.swift && swift build --package-path app` 与 `python3 scripts/test-app.py`。先通过受控合成 stdio ACP 测试，再在隔离临时项目上用真实 `pi` + `pi-acp` 端到端留档验收。

| 阶段 | 独立提交板块 | 自动化测试与真机验收通过标准 |
| --- | --- | --- |
| **P0-1** | 热驻留 `/session` 统计基线复用与本地历史同步协同 | 保留 `~/.pi/agent/sessions` 本地历史同步与按日去重；热驻留连续追问复用上轮统计基线（单轮仅 1 次后置 `/session`），统计回复零污染对话、计数回退记 `None` |
| **P0-2** | `PI_SKIP_VERSION_CHECK` 提速、热连接驻留、原 ID 续接与启动通告收纳 | 新建会话无 ~1s 版本检查卡顿；同项目两条同名不同内容历史精准续接目标 ID；首轮前 Startup Info 收敛为可展开环境摘要且不影响 `reconcile_history`；改路径热生效 |
| **P1-1** | `PI_ACP_ENABLE_EMBEDDED_CONTEXT` 开启、发送前转换确认与 `_session/steering` | 受管适配器可直接发代码文本附件且重载对账一致；未声明能力时弹窗预览转换不丢草稿；运行中插话经 `_session/steering` 注入不杀 `pi` 子进程 |
| **P1-2** | 可搜索模型 Popover 面板、按需思考探测、流式重试与斜杠命令校准 | 50+ 多 Provider 模型目录跳过启动 O(N) 预探测秒级返回，切模型按需刷新思考档位；Popover 支持搜索过滤、键盘导航、Provider 筛选、星标收藏、最近 5 个置顶、快照/衍生变体折叠与搜索穿透、底部独立思考控制、输入框隐藏 `provider/` 前缀（Tooltip 完整显示）及设置页默认模型复用；旧版 `modes` 不误显为权限；斜杠命令空列表清空、`input.hint` 与历史同步零冲突 |
| **P1-3** | 真实扩展生态验收（`hello.ts` / `permission-gate.ts` / `protected-paths.ts`）与漂移防护 | 自定义工具、确认放行、拒绝拦截（目标文件未变）、三选一精确 `optionId` 回传、`custom` 不永久卡死、扩展 `fork` 分叉后侧栏刷新与防锁死恢复全部真机验证留档 |
| **P2-1** | 多项目并发重复请求 ID 压测与后续 `pi-acp` 版本升级回归门禁 | 双路并发同 ID 询问反序回答与单路取消零串线；升级 `pi-acp` 版本后自动重跑握手与能力矩阵校验 |

## 8. P0 实施与验收记录（2026-12-24）

- **连接与统计**。Rust 只给 Sololab 派生的 Pi ACP 子进程设置 `PI_SKIP_VERSION_CHECK=1`，已有受管启动器无需重装。成功结束的可续接会话沿用 90 秒空闲、切离 30 秒、退至后台及手动释放机制。统计基线随连接销毁。合成 stdio 测试中，两轮正常提问的顺序为 `/session → 提问 1 → /session → 提问 2 → /session`。覆盖了计数回退、撤销命令、版本不匹配、无续接能力和后置统计超时。保留原有本地历史用量同步。
- **启动信息**。从 `session/new` 的 `_meta.piAcp.startupInfo` 取出原文，仅在当前会话内存中保留，在时间线顶部折叠显示。重新启动应用后，若 `session/load` 没有提供清单，不从旧回复或本地配置推测环境。
- **原 ID 续接**。合成测试覆盖目标在第二页和游标重复时中止。实机使用本机受管 `pi-acp` 0.0.36，在同一临时目录创建两条内容不同的会话，通过 ACP 的 `/name` 设为同名。两次都收到了启动元数据和有效 Token 差值。释放热连接后，通过带规范化项目目录的 `session/list` 找到两个不同 ID，分别 `session/load` 验证首条消息，最后只对测试创建的两个 ID 调用 `session/delete`。
- **能力与限制**。实机握手返回历史列表、续接、图片和运行中插话。当前安装的启动器未声明内嵌上下文。P1 仍需验证文本附件、插话和模型目录交互。浏览器 MCP 保持关闭。

手动复验命令为 `cargo test --manifest-path core/Cargo.toml --locked -p sololab-core managed_pi_roundtrip -- --ignored --nocapture`。该用例使用本机已配置的受管适配器，会发出两条简短的模型请求并消耗 API 用量，默认测试不运行它。

## 9. P1-1 实施与验收记录（2026-12-24）

- **附件**。安装脚本生成的受管入口开启 `PI_ACP_ENABLE_EMBEDDED_CONTEXT=true`。Rust 对原路径的旧受管入口也注入此变量，自定义路径遵循对端握手。未开启内嵌资源的入口先展示完整的转换正文，取消保留草稿，确认后只发送预览版本。图片保留标准图片块。纯图片消息附加可见文件名作为文字锚点，因为此版本的 `session/load` 仅回放文字。音视频、无法解码或超出内联预算的文件显示文件名并保留草稿。
- **对账**。本地提示的游标元数据仅附加 Pi 回放文本的 SHA-256 摘要，不保存第二份文件内容，不依赖重载时的文件状态。合成测试覆盖混合附件、中文路径、预览后文件变动、附件删除和回放内容不一致。
- **插话**。`injected` 只追加一次，`promptRequired` 转为下一轮。若插话结果未知，保留补充指令并暂停队列，避免重复发送。未协商插话时等待本轮结束。显式停止仍使用 `session/cancel`。合成测试覆盖早到和迟到回执、失败、转下一轮及停止保留队列。
- **真机**。`managed_pi_roundtrip` 在真实 0.0.36 入口验证了内嵌上下文、图片和插话声明。两条同名会话分别发送 Swift 和 Markdown 资源，首条运行中经 ACP 注入一次补充指令。移除源文件、释放连接后，按原 ID 加载并核对两条提示及附件摘要，补充指令只回放一次。该测试现在包含两次提问和一次插话，会使用已配置的模型额度。

## 10. P1-2 模型目录验收（2026-12-24）

- Pi 和超过 8 项的目录只在启动时读取当前模型的配置。选择未探测的模型时，用同一发现连接上的临时会话查询目标档位，保留工作会话和 CLI 默认值。空档位和未探测分开缓存。适配器拒绝或未确认选择时显示原因，正式会话配置失败也会恢复已确认的模型并保留草稿。
- 输入框和设置页共享按服务商分组的模型面板。搜索同时匹配名称、服务商和完整 ID，按上下键移动，回车选中，Esc 先清空再关闭。底部可独立切换思考强度和响应速度。收藏和最近 5 项按 Agent 分开保存。小目录的其他 Agent 保留其原生菜单。
- 60 模型、3 家服务商的合成 stdio 测试在启动时观测到 0 次模型切换，首次选择另一个模型时 1 次，重复选择时命中缓存。另测了无档位、拒绝切换、错误 ID、设置页与输入框面板尺寸、搜索穿透及收藏去重。实机受管 ACP 返回 47 项、2 家服务商、当前模型 3 档思考强度，单次目录发现约 508 毫秒。可用 `cargo test --manifest-path core/Cargo.toml --locked -p sololab-core managed_pi_catalog -- --ignored --nocapture` 复验，不提交模型提问。

## 11. P1-2 命令、重试与压缩回放验收（2026-12-24）

- 初次输入斜杠时，新对话通过所在项目的临时 ACP 会话读取命令，已有会话等待原 ID 的加载后更新。Pi 清单不进跨项目缓存，不混入本地候选技能。优先展示适配器的 `input.hint`，保留 `skill:` 前缀。使用启动元数据的 Prompts 清单和显式来源识别模板与扩展，来源缺失时标为 Pi 命令。未提供 `/model`、`/thinking`、`/clear` 时引导使用本地控件。
- 合成 stdio 测试覆盖显式空列表、按项目切换命令、迟到的命令列表、重试恢复和最终失败。重试、自动压缩与结构化扩展通知在输入框上方单独显示，保留本轮最近 12 条提示。迟到思考仍放在正文之前。
- 实机使用 Pi 1.10.0 和受管 pi-acp 0.0.36。适配器在临时 HOME 中自行启动 Pi，由 Pi 加载仅提供固定响应的离线扩展。未读取用户凭据，未调用模型服务。每次均释放连接并按原 ID 加载。`/session`、`/name`、`/steering`、`/follow-up`、`/changelog`、`/export` 和 `/autocompact off` 均未增加历史提问。`/export` 返回的 HTML 资源链接在临时命令面板展示。
- **实测差异**。本版本没有声明 `/queue`。直接通过 ACP 发送时，它会被当作普通模型输入并出现在回放中。因此仅在入口声明时允许按计划作为控制命令使用，否则保留草稿并提示使用界面排队。对账总是优先匹配已经回放的同名提问。`/mcp`、技能或含工具操作的命令不会因为斜杠前缀被静默丢弃。
- **压缩**。短会话的 `/compact` 提示内容不足。实机加入三条较长的合成输入并完成压缩后，ACP 只回放最后两条提问。只有确认压缩且剩余提问逐条唯一匹配时才补回本地前缀；截断、空回放或分叉仍会阻止覆盖。压缩当轮不显示猜测的 Token 数。
- 复验命令为 `cargo test --manifest-path core/Cargo.toml --locked -p sololab-core isolated_pi_commands -- --ignored --nocapture`。该用例提交请求前会确认隔离环境中只有离线模型，临时导出与会话在退出后一起清理。

## 12. P1-3 扩展问答验收（2026-12-24）

- 对话卡片携带跨工作进程唯一的请求令牌和原始 `optionId`，只允许当前会话的待答请求提交一次。连接按原始 JSON-RPC ID 类型答复。合成测试覆盖数字和字符串 ID、同名同类型选项、关闭后重用会话、迟到答案、拒绝与停止。拒绝发送 `selected`，停止或关闭发送 `cancelled`。
- 运行 `./scripts/test-pi-acp.sh` 会在临时目录中校验并解包 1.10.0 的 [Pi 官方发行包](https://registry.npmjs.org/@earendil-works/pi-coding-agent/-/pi-coding-agent-1.10.0.tgz) 的三个示例。也可用 `SOLOLAB_PI_EXAMPLE_ARCHIVE` 指定同一份已下载的压缩包。脚本只驱动 Rust 的 ACP 测试，Pi 自行加载临时扩展。隔离环境的模型响应和工具输入固定，工具、钩子、扩展询问、适配器及回放均实际运行。
- `hello.ts` 的自定义工具返回问候。`permission-gate.ts` 的两次询问分别允许、拒绝写入临时标记（触发词只是传给 printf 的普通字符串）。允许时文件写入成功，拒绝后原内容不变。`protected-paths.ts` 阻止对临时项目内测试文件的写入并返回警告。三选一返回第三项，确认与拒绝分别得到 true 与 false。
- 0.0.36 自动取消 `input` 和 `editor` 并输出英文原提示。界面附加带参命令示例。`custom` 在这套组合下返回 undefined，适配器未单独声明控件类型，不根据命令名推测其意图。三个交互结束后都可继续提问。
- 仅询问或通知的扩展命令不出现在 Pi 消息回放中。当命令由当前会话声明、成功结束、无模型正文和工具，且前后两份独立 ACP 统计确认同一会话、同样消息数及所有计数不变时，Sololab 在本地保留命令及答复凭据。实测重载后能同时保留问答记录并接上后续模型回复。

## 13. P1-3 文件变更与定位验收（2026-12-24）

- 真实 Pi 的 `edit` 修改临时项目中 Swift 文件的第 2 行。ACP 返回的前后快照与磁盘内容一致，位置是绝对路径和以 1 开始的行号。缺少旧快照时只呈现当前内容，不计增删。可靠的空旧快照仍可计算新增行，缺少新快照时跳过对比。
- 文件链接只接受工作区内的普通文件。点击时重新校验真实路径，再交给本机编辑器或 Finder。支持行号的编辑器使用指定应用的 URL 打开（参见 [VS Code 文件链接格式](https://code.visualstudio.com/docs/configure/command-line)）。其他编辑器按原有文件打开规则处理。
- 合成测试覆盖中文、空格、URL 特殊字符、非法行列号、远程主机、目录逃逸及展示后符号链接被替换。验证到应用选择和定位 URL 的构造，未实际唤起外部编辑器。

## 14. P1-3 扩展切换分支与回放验收（2026-12-24）

- 在临时项目中通过真实扩展分别触发 `fork`、`newSession`、`switchSession` 和 `navigateTree`。前三种操作在同一个 ACP ID 上收到了新会话的输出。前后两份独立 `/session` 报告中的 Pi 标识改变，`fork` 甚至保持了相同的消息数。内核随即关闭旧连接，清除统计基线和这轮不可比较的用量，不用报告里的标识替换原 ACP ID。侧栏能列出并分别加载两个 ID，按原 ID 追问后仍保留旧分支内容。
- **列表范围**。实测 0.0.36 在没有指定目录时沿用该进程上一次新建或加载的目录。复用模型探测连接导致项目会话漏列。Pi 全局列表改用从未打开项目的独立 ACP 连接，续接仍按原 ID 和规范化目录逐页校验。
- **树内切换**。扩展回到第一轮并生成新提问后，会话标识不变，消息总数从 5 增至 7。侧栏只有一项，原 ID 只回放新路径。对可能产生新消息的扩展命令及异常标题更新，用独立 ACP 加载核对既有提问。回放分叉会触发恢复，单纯截断、空回放和附件内容不一致仍按读取异常处理。没有新消息或可识别信号时，只能等后续回放出现差异后再识别。
- **标题保护**。重新连接后的普通提问也会保留已核对的提问锚点。收到了新标题时，待本轮结束并核对分支后再更新界面和本地记录。合成测试覆盖仅改名、改名并切换分支、未通过统计版本校验的入口，以及新标题早于分支变更回执到达的情况。
- **展开内容**。真实模板和技能在加载时返回展开后的输入。只有已声明命令、同一会话、原提问全部匹配、恰好新增一轮且回复一致时，才记录展开输入的摘要。重载时仍显示用户原先键入的命令。
- **恢复**。应用暂停队列并保存待恢复状态。用户可以刷新侧栏，或明确选择从原 ID 同步。新内容加载成功后先在本地归档建立独立只读快照，再更新聊天。快照不占用原 ID、不重复计量。合成测试覆盖发送前检测、手动同步、应用重启、空回放拒绝覆盖、恢复草稿与附件、队列暂停和取消归档。实机用例包含在 `./scripts/test-pi-acp.sh` 中。

## 15. P2-1 跨项目并发与适配器升级验收（2026-12-24）

- **重复请求 ID**。同一引擎内的两个项目同时发出 `id: 7` 的三选一询问，连续 12 轮共 24 次。先尝试跨窗口误答，再反序作答，最后一轮单独停止一路。24 份回执的 ID 和选项均归属正确。两个会话的命令不同，每轮用量分别为 10 和 30 Token，取消的一路没有多计。使用测试通知后端点击两类通知，验证定位到对应会话、展开项目、清除未读及按请求移除待办。
- **真实双项目**。同一个 Rust 引擎同时连接两个独立的 Pi 工作目录，首轮分别完成普通回复与自定义工具调用。两路同时发起扩展选择题，反序回答后再单路取消。另一路保留连接，下一轮用量差为 10，列表仍有两个独立 ID。
- **浏览器**。Pi 入口拒绝 Chrome 授权。测试对 `session/new` 和 `session/load` 检查空 `mcpServers`。未通过 ACP 转交与回环撤权测试前，即使用户在 Pi 侧自行加载相关扩展，Sololab 也不会提供浏览器开关。
- **安装与升级**。`./scripts/install-pi-acp.sh` 需要 Cargo，在替换启动器之前自动运行 `./scripts/check-pi-acp.sh`。它只用 Rust Core 执行一次 ACP `initialize`，核对版本、会话列表与续接、关闭、删除、图片、内嵌上下文、音频、插话、终端登录及 MCP 声明。内核批准的版本与安装版本独立校验。升级时应先在隔离环境验证候选版本，再同步批准的版本号。单独复验已安装入口可运行 `./scripts/check-pi-acp.sh`，完整隔离测试运行 `./scripts/test-pi-acp.sh`。
- **实测**。在带空格的临时 HOME 中从 npm 安装 0.0.36，握手和 5 组隔离测试全部通过。将期望版本改为 0.0.37 以及关闭候选入口的内嵌上下文时，校验均失败并指出对应字段。未替换开发机现有启动器。

## 16. 联合场景回归（2026-12-24）

- **迟到的目录更新**。合成用例在主回复结束与插话回执之间发送旧版思考模式和命令列表，验证思考模式不会进入审批设置，模板仍保留来源标记。在统计查询中收到的空命令列表也会清空输入框目录并停止后续查询，统计正文仍与会话隔离。
- **大型目录**。模型面板在收到目录时解析服务商和变体，搜索和移动高亮复用解析结果。用 4 家服务商、360 项模型及 3 条重复记录验证去重、折叠时保持当前快照可见、跨字段搜索和切换筛选后的键盘定位。
- **压缩与扩展问答**。实机在 `/compact` 前完成一次三选一询问。回放只包含最后两条普通提问，仍可完整保留本地前缀及询问答复。合成用例另测了问答在两个回放锚点之间或末尾、保留段缺失及同名提问导致匹配不唯一。只在唯一匹配时恢复。
- **计费提示**。确认入口按量计费后，额度面板直接显示 Pi 的计费方式。只有按量计费入口时隐藏 5 小时和每周的周期表头。连接异常仍保留单独的错误提示。
