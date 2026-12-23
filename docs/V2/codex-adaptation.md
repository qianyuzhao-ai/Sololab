# V2 · Codex 深度适配计划书

**定位**：在 V1「已打通对话、历史与原生归档」的基础上，逐项消除冷启动卡顿、读写锁冲突、配置残缺、审批语义笼统、强杀式插话与违规日志扫描等粗糙点，将 Codex 在 Sololab 中的日常体验打磨至一等公民工程工具水准。

**协议红线**：严格遵循 [ACP 连接规则](../V1/acp-compatibility.md#连接规则)。唯一允许链路为 `SwiftUI → UniFFI → Rust Core → 本地 stdio ACP → codex-acp`（基线版本 `@agentclientprotocol/codex-acp` 2.16.1+，底层 `codex-cli` 0.177.4+）。任何正式代码、调试脚本与自动化测试均**禁止**直接启动 `codex` 普通 CLI、直连 Codex App Server、直接请求 OpenAI 模型接口，或读写 `~/.codex`（`CODEX_HOME`）下的会话文件、配置与凭据。能力缺失或认证失效时明确报错并完整保留本地快照与未发送草稿。

---

## 1. 现状诊断：V1 距离主力工具还差在哪里？

对照当前仓库 `0.1.10` 的 Rust 内核与 Swift 客户端实现，以及 `codex-acp` 协议能力，V1 存在以下 8 处造成「Demo 感」的具体短板：

| 维度 | 现有代码与位置 | 当前痛点与隐患 | V2 目标状态 |
| --- | --- | --- | --- |
| **1. 用量数据源违规** | [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 枚举 `CODEX_HOME/{sessions,archived_sessions}` 下的 `.jsonl` | 直接读取 CLI 私有历史日志，违反 `AGENTS.md` 与 ACP 连接规则；且按自然日粗暴覆盖 ACP 统计，日志结构变动即解析不完整 | **100% 纯 ACP 用量链路**：移除 `~/.codex` 扫描，平滑冻结旧快照，仅采集 ACP `usage`、`usage_update` 与 `quota/status` |
| **2. 每轮强关进程** | [`session.rs`](../../core/crates/sololab-core/src/session.rs) 在 `client.can_load == true` 时每轮结束即 `close()` | 每次追问都要重启 `codex-acp` 与底层 Codex App Server，再全量 `session/load` 回放并对账，长会话首字延迟越来越高 | **活跃会话热连接驻留（Warm Keep-Alive）**：连续对话零冷启动；空闲超时、切后台或用户手动释放时优雅归还终端锁 |
| **3. 只读预览抢写锁** | `session.rs` 已解析 `can_read_session`，但仅用于 `read_archived`；`session::read` 仍调用 `session/load` | 侧栏点击查看或后台 `synchronizeRecent` 同步时走 `session/load`，与外部终端并发会触发 `thread_active_writer` 锁冲突 | **读写分离**：只要握手声明 `_meta.sessionRead.supported`，预览与同步一律走无锁 `_session/read`，仅发送时获取写会话 |
| **4. 探针粗糙且需重启** | [`SettingsView.swift`](../../app/Sources/Features/Settings/SettingsView.swift) 仅凭可执行文件存在即显示绿点「已就绪」；改路径需重启应用 | 无法区分「缺 `codex-acp` / 握手失败 / 未登录 / Provider 不匹配」，违背「握手成功不等于已登录」原则 | **四级实时 ACP 诊断与热重载**：展示适配器与 Agent 版本、认证方式与能力标签，路径变更热重建 `AgentConnection` |
| **5. 会话配置残缺** | `parse_session_catalog_for` 仅解析 `model`、`reasoning_effort`、`mode`；[`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) 硬截断前 4 项 | 漏掉 Codex **Speed（`Standard` / `Fast` / `Ultrafast`）** 速度档位；自定义 `permission-profile:*` 缺少语义化说明；推荐模型被硬编码截断 | **完整配置矩阵**：支持 Speed 档位选择与持久化、Permission Profile 分组说明、基于协议推荐标记与系列的智能模型菜单 |
| **6. 插话强杀当前轮** | [`RustCoreEngineClient.swift`](../../app/Sources/EngineBridge/RustCoreEngineClient.swift) `interject` 直接 `session/cancel` | 强行打断正在执行的工具与推理链，丢失当前轮半途上下文 | **原生无损引导（`_session/steering`）**：优先在当前工具完成后平滑注入补充指令，不支持时再回退取消重发 |
| **7. 审批范围模糊** | [`PermissionCardView.swift`](../../app/Sources/Features/FocusSession/PermissionCardView.swift) 将所有 `allow_always` 统称「持续规则」，横向紧凑按钮无范围标签 | Codex 同为 `allow_always` 可能代表「本会话允许」「写入命令前缀规则」或「放行网络主机名」，用户难以判断持久化影响边界 | **结构化作用域透出**：显式标出「仅本次 / 本会话 / 命令前缀规则 / 网络域名规则」及作用对象，严格区分拒绝选项与取消整轮 |
| **8. 工程高阶能力断层** | [`SkillCatalog.swift`](../../app/Sources/Store/SkillCatalog.swift) 命令分类静态硬编码；未协商 `subagents` 与 `cursor_update` | `/review*`、`/goal`、`/mcp reconnect` 缺少参数提示（`input.hint`）；子 Agent 沦为扁平工具行；不支持原地改提问重发与会话分叉 | **完整工程闭环**：补齐参数提示与命令对账、接入 ACP 子 Agent 树、后台常驻终端独立停止，以及 `session/rewind` / `session/fork` |

---

## 2. P0：ACP 合规整改——纯 ACP 用量与账户额度体系

此板块作为第一优先级独立提交，彻底切断对 `~/.codex` 的任何文件系统访问。

### 2.1 移除私有目录扫描与历史数据平滑过渡

1. **清理扫描代码**：在 [`UsageHistory.swift`](../../app/Sources/Store/UsageHistory.swift) 的 `UsageScanner.scan` 中移除 `CODEX_HOME` / `~/.codex/sessions` 与 `~/.codex/archived_sessions` 的目录遍历及 `SessionReader` 中 `.codex` 日志解析分支。
2. **保留既有统计快照、明确口径标注**：不删除用户本机 `UsageDatabase`（`workspace.sqlite.usage.sqlite`）中已落库的旧聚合样本，但对 Codex 不再执行任何非 ACP 日志导入（仅保留反重力现有的本地归一化计数扫描，因 `agy acp` 暂无其他单轮 Token 获取途径）。更新 [`UsageSettings.swift`](../../app/Sources/Features/Settings/UsageSettings.swift) 底部口径文案，准确说明各 CLI 的统计来源边界。
3. **防回归门禁**：在 [`UsageHistoryTests.swift`](../../app/Tests/SololabTests/UsageHistoryTests.swift) 中注入沙盒临时 `CODEX_HOME` 诱饵文件与路径访问钩子，断言执行 `store.refreshUsage()` 全程零访问 `CODEX_HOME`。

### 2.2 单轮 Token、费用与上下文水位的精确解耦

1. **单轮消耗（`TurnUsage`）**：严格取 ACP `session/prompt` 结束帧 `result.usage` 中的 `inputTokens`、`cachedReadTokens`、`outputTokens`、`reasoningTokens`（或 `thoughtTokens`）与 `totalTokens`。若当轮收到 `usage_update.cost`（会话累计美元金额），仅在具备明确基线（新建会话基线为 `0`，或同连接/可验证前序累计值单调递增）时通过 [`UsageCost::since`](../../core/crates/sololab-core/src/usage.rs) 计算本轮增量费用；基线不明或货币不一致时记为 `None`，绝不填 `0.00` 误导统计。
2. **上下文窗口水位（`ContextUsageRingView`）**：仅由实时 `usage_update` 的 `(used, size)` 驱动输入框右下角圆环与会话摘要浮层。执行 `/compact` 后立即刷新最新水位；未上报时不占位，且绝不拿上下文窗口占用去反推账户剩余额度。
3. **账户额度（`quota/status`）**：
   - 握手声明 `agentCapabilities.quota` 时，在只读探测连接上调用 `quota/status`。
   - 严格按 `meter.window` 的 ISO-8601 时长（`PT5H` / `PT300M` 归入 5 小时窗口，`P7D` / `P1W` / `PT168H` 归入每周窗口）解析多个 `poolId`（如主编码池、附加池），展示精确重置时间 `resetsAt`。
   - 当用户使用 OpenAI API Key 或自定义 Gateway 登录导致 `pools` 为空或仅含非周期按量池时，在顶栏 `QuotaPanel` 显示「当前账号采用 API 按量计费，无固定周期额度上限」，避免误报「额度查询失败」。

---

## 3. P0：连接生命周期、无锁预览与连接健康度诊断

### 3.1 活跃会话热连接驻留（Warm Link Keep-Alive）

当前 [`session.rs`](../../core/crates/sololab-core/src/session.rs) 在每轮 `prompt` 返回后，只要 `client.can_load == true` 就立即销毁 `Link` 进程，是为了让用户在终端随时可以打开同一会话。但代价是用户在 Sololab 内连续追问 10 轮就要重启 10 次 Codex App Server 并重放 10 次完整历史。

V2 改为**「热驻留 + 智能释放写锁」**状态机：

```mermaid
stateDiagram-v2
    [*] --> IdleDisconnected
    IdleDisconnected --> ReadOnlyPreview: 侧栏查看 / 后台自动同步 (_session/read)
    ReadOnlyPreview --> IdleDisconnected: 回放完成立即回收只读连接
    IdleDisconnected --> WarmActiveLink: 用户点击发送 (initialize + session/new 或 session/load)
    WarmActiveLink --> RunningTurn: session/prompt
    RunningTurn --> WarmActiveLink: end_turn / cancelled (保留进程与配置)
    WarmActiveLink --> RunningTurn: 连续追问 (零冷启动，增量应用 TurnConfig)
    WarmActiveLink --> IdleDisconnected: 空闲满 90s / 切换至其他会话满 30s / 应用退至后台 / 手动释放锁 / 变更浏览器 MCP 授权
```

1. **连续对话零冷启动**：一轮结束后保留 `Link` 与已确认的 `SessionCatalog`，下一轮仅在用户修改了模型、思考强度、速度或权限模式时发送差量 `session/set_config_option`，直接提交 `session/prompt`。
2. **自动与手动释放写锁**：
   - 会话进入空闲态后启动受控计时器：若用户切走该会话超过 30 秒、停留当前会话无输入超过 90 秒，或 macOS 应用失去焦点（`NSApplication.didResignActiveNotification`，且当前无在途运行轮次），自动优雅关闭 `Link`，确保用户切去终端执行 `codex` 时不会撞锁。
   - 在顶栏会话摘要浮层（`SessionSummaryPopoverView`）提供轻量状态指示（`连接已就绪 · 可直接追问` / `已释放终端锁`）与一键「释放连接」入口。

### 3.2 全面启用无锁只读回放（`_session/read`）

1. 升级 `session::read`（供 `Engine::read_history` 调用）：握手后若 `link.can_read_session == true`（即 `codex-acp` 声明 `_meta.sessionRead.supported: true`），**一律使用 `_session/read`**（传入规范化后的 `sessionId` 与 `cwd`）拉取历史回放，不再调用 `session/load`。
2. **收益**：
   - 用户即使在外部终端或 IDE 中正开着同一个 Codex 会话，Sololab 侧栏依然可以无冲突地实时预览与增量同步该会话内容，不会弹出 `thread_active_writer` 错误锁死视图；
   - 仅当用户在 Sololab 输入框按下发送、尝试真正写入该会话且外部写锁仍未释放时，才由 `session/load` 精准捕获 `HistoryError::InUse`，在输入框上方展示「该会话正在其他终端或编辑器中运行，关闭后点击重试即可在此继续」，并 100% 保留当前草稿与附件。

### 3.3 四级连接诊断、登录态检查与路径热重载

重构设置页「Agent 与 ACP」中的 Codex 卡片（遵循 `DESIGN.md` 令牌与 `SettingRow` 契约）及 `Engine` 探针接口：

1. **四级真实状态（取代仅查文件存在）**：
   - **缺少适配器**：未检测到 `codex-acp`（或误填了 `codex` 本体路径）。提示运行 `./scripts/install-codex-acp.sh` 安装受管适配器，附一键复制安装命令按钮。
   - **握手异常 / 版本过低**：进程退出、非 ACP v1 响应或超时，展示脱敏 `stderr` 尾部摘要。
   - **待认证 / 登录失效**：握手成功但认证检查未通过（解析 `initialize` 返回的 `authMethods` 与认证状态探测，或首轮 `-32000` 认证错误），明确区分 ChatGPT 账号登录与 `CODEX_API_KEY` / `OPENAI_API_KEY` 模式，引导用户在终端完成 `codex login` 后点击「重新检测」。
   - **已就绪**：展示 `agentInfo` 返回的真实适配器名称与版本号（如 `codex-acp 2.16.1`）、支持的能力胶囊（`无锁历史读取`、`原生归档`、`额度查询`、`Chrome 协同`、`运行中插话`）。
2. **路径热重载**：修改或恢复 Codex 可执行文件路径后，仅在当前无在途运行的 Codex 会话时即时重建 `.codex` 的 `AgentConnection` 并重新拉取 `SessionCatalog`（若有在途会话则提示「将在当前回复完成后生效」），彻底告别「修改后需重启应用」。
3. **跨 Model Provider 续接错误识别**：`codex-acp` 规定会话绑定创建时的 Model Provider，切换 Provider 后续接旧会话会返回特定结构化错误。内核识别该错误码后输出可读说明（「该会话由另一模型服务商创建，无法在当前认证配置下续接；历史记录仍可只读查看」），防止用户误以为数据库损坏。

---

## 4. P1：完整会话配置矩阵、斜杠命令与 Skills 协同

### 4.1 补齐 Speed（速度档位）与 Permission Profiles

1. **Speed 速度档位（`Standard` / `Fast` / `Ultrafast`）**：
   - 在 Rust [`SessionCatalog`](../../core/crates/sololab-core/src/lib.rs) 与 `TurnConfig` 中新增向后兼容字段（`#[serde(default)]`、`#[uniffi(default = None)]`）：`speed_config_id`、`current_speed`、`speeds: Vec<ConfigOptionChoice>`。
   - 在 `parse_session_catalog_for` 中识别 `category == "speed"` 或 `id == "speed"` / `"service_tier"` 的配置项；在 `ChatRecord` 中持久化会话选定的速度档位。
   - 在 `ModelEffortPicker` 菜单底部（当 `catalog.speeds` 非空时）增加分隔线与「响应速度」子菜单或分段项，非默认档位（如 `Fast` / `Ultrafast`）在选择器摘要中紧凑标出，设置页同步支持配置「新会话默认速度档位」。
2. **模型与思考强度的无损组织**：
   - 移除 [`ModelMenu.swift`](../../app/Sources/Features/AgentRegistry/ModelMenu.swift) 中 `let limit = chat.agent == .codex ? 4 : groups.count` 的硬编码数字截断；改为按服务端返回顺序保留主推模型，仅当模型组超过 6 组时按系列折叠次级快照模型至「更多模型」。
   - 保持 `probe_session_catalog` 在临时探测会话中逐模型探测精确 `reasoning_effort` 的能力；切换模型后若原 `thoughtLevel` 不在新模型支持列表中，自动回退至新模型的 `effort.current` 默认档位。
3. **权限模式与自定义 Permission Profiles**：
   - 除内置 `read-only`、`workspace-write`、`agent`、`agent-full-access` 外，识别 `permission-profile:<id>` 前缀的配置值，在 [`AccessModePicker`](../../app/Sources/Features/AgentRegistry/AgentPicker.swift) 中归入「自定义权限配置」分组，完整展示适配器下发的 `name` 与 `description` tooltip，绝不丢失或显示原始内部 ID。

### 4.2 斜杠命令、参数提示与 Skills 精确路由

1. **保留参数提示（`input.hint`）与显式清空**：
   - 在 `SlashCommandItem` 中新增 `#[uniffi(default = "")] pub input_hint: String`，解析 ACP `availableCommands[].input.hint`。
   - 在 `SlashSkillPickerPanel` 行尾及选中插入后的输入框占位符中展示参数提示（例如选择 `/review-branch` 后提示输入目标分支名，选择 `/compact` 后提示可选压缩指令）。
   - 修复 `RustCoreEngineClient` 中 `if !view.availableCommands.isEmpty` 的条件限制：引入 `has_available_commands_update: bool` 区分「本帧未更新命令」与「服务端显式清空可用命令」。
2. **校准瞬态命令与对话命令边界**：
   - 核查 `codex-acp` 全部内置命令在 `session/load` / `_session/read` 回放中的持久化行为：
     - **纯瞬态控制/查询命令**（不落远端对话历史，走 `EphemeralCommandOutputPanel` 浮层且在 `reconcile_history` 中豁免）：`/status`、`/mcp`（含 `/mcp reconnect`）、`/skills`、`/compact`、`/rename`、`/logout`。
     - **持久工程任务命令**（会触发模型推理、工具调用或审查报告，必须进入主对话流持久化）：`/review`、`/review-branch`、`/review-commit`、`/goal` 以及所有工作区 Skills。
   - 移除 `SkillCatalog.codexEphemeralCommands` 中可能产生真实规划回复的 `"plan"` 误判（或保留 `outputRequiresTranscript` 动态升级兜底并补齐回放测试）。
3. **Skills 去重与触发语法对齐**：
   - 核验 `codex-acp` `availableCommands` 上报的 Skills 格式（`$` 前缀或标准名称）与项目 `.agents/skills`、`$HOME/.agents/skills` 本地扫描结果的归一化去重（`canonicalSkillKey`），确保点击面板任一技能插入的触发词可被 `codex-acp` 100% 识别激活。

---

## 5. P1：精细化权限审批、异步提问与无损插话（Steering）

### 5.1 审批卡片作用域透明化与取消语义隔离

参照 `codex-acp` 权限映射规范与[统一审批契约](../V1/acp-compatibility.md#统一审批契约)：

1. **完整透出授权作用范围**：
   - 解析 `session/request_permission` 各选项的 `optionId`、`name`、`kind` 及附加元数据，不把所有 `allow_always` 统一简写为「持续规则」或「本会话允许」。
   - 在 [`PermissionCardView`](../../app/Sources/Features/FocusSession/PermissionCardView.swift) 中（无论横向或纵向布局，当存在持久/会话级规则时自动切换为纵向清晰列表排布，遵守 `ActionButton` 单视图最多 1 个 `.primary` 的组件契约）：
     - 单次允许（`allow_once`）：允许使用 `.primary` 样式；
     - 会话级允许（如 `acceptForSession`）：标明 `仅本会话有效`；
     - 写入持久化规则（如允许特定命令前缀、允许写入工作区外路径、放行特定网络域名/主机）：使用 `.secondary` 样式，并以 `DS.Color.statusWarning` 胶囊明确标出**将修改本地持久规则**及具体前缀/主机名，严禁设为默认回车高亮项。
2. **拒绝选项 vs 停止整轮严格分离**：
   - 用户点击审批卡上的拒绝或名为 `Cancel` / `Deny` 的选项时，发送 `{"outcome":{"outcome":"selected","optionId":"<原ID>"}}`，保持当前轮继续运行以便 Codex 调整策略或向用户汇报原因；
   - 用户点击输入框「停止」按钮时，才发送 `session/cancel` 通知并对所有排队待办逐条回复 `{"outcome":{"outcome":"cancelled"}}`。

### 5.2 运行中无损插话（`_session/steering`）

1. **握手能力识别**：在 `Link::handshake_inner` 中检测 `init["_meta"]["steering"]["supported"] == true`（或标准 steering 能力声明），记入 `Link.can_steer`。
2. **平滑注入机制**：
   - 当会话正在运行且 `can_steer == true` 时，用户在输入框点击「插话」（或按插话快捷键）不再调用 `session/cancel` 杀死当前轮次，而是通过当前活跃 `Link` 发送 `_session/steering` 请求（携带补充文本与附件块）。
   - 若适配器返回 `outcome: "injected"`，在时间线当前位置插入用户的补充提示块，Codex 在当前工具执行完毕后自然吸收新指令继续本轮推理；
   - 若返回当前轮已结束无法注入，则无缝转为正常下一轮 `session/prompt`；若连接不支持 steering，保留现有「停止当前轮并立即发送」作为明确标注的回退行为。

### 5.3 异步表单提问（Async Questions）完善

针对 Codex 在规划或排查期间发起的 `request_user_input` / 异步表单问答：
- 在 [`QuestionnaireView`](../../app/Sources/Features/FocusSession/QuestionnaireView.swift) 中支持单选、多选与自由补充输入，若适配器通过非阻塞表单协议或 steering 接收答案，按协议原路径回传并将已提交答案原地固化至 `QuestionSummary`；
- 确保中途停止、断线或 `_session/read` 历史回放后，已完成或已失效的问卷卡片处于只读终态，不残留可点击的悬空提交按钮。

---

## 6. P2：工程级工具呈现、子 Agent、回退分叉与浏览器加固

### 6.1 多类型工具与 `/review` 结果富渲染

1. **文件变更与位置跳转**：支持标准 `diff` 内容块及多文件增删统计（保留新建文件 `oldText: Some("")` 与缺少前序快照 `oldText: None` 的视觉区分）；对 `locations` 中经校验位于当前项目工作区内的文件与行号，提供安全点击动作（在 Finder 中显示 / 用系统默认编辑器打开 / 复制 `相对路径:行号`），不执行任何可执行脚本。
2. **检索、媒体与代码审查**：为 Codex 的 Web Search 工具渲染可折叠的来源标题与安全 `https://` 链接列表；为图片查看/生成工具在 4 MiB 安全上限内渲染内联缩略图（仅展示实际返回的字节或工作区内安全文件，不捏造占位图）；优化 `/review`、`/review-branch`、`/review-commit` 返回的结构化问题卡片与代码片段可读性。

### 6.2 原生 ACP 子 Agent 会话（`subagents`）与后台终端控制

1. **子 Agent 生命周期可视化**：在 `initialize` 的 `clientCapabilities` 中协商 `subagents: {}`。解析 `subagent_update`、`session_message` 与工具结果中的子会话引用，在 `ProcessGroupView` 内部以嵌套子任务行呈现并行子 Agent 的角色、当前步骤与完成状态，并支持对单个卡住的子 Agent 单独发起 `session/cancel(childSessionId)` 而不中断主会话。
2. **后台常驻终端监管**：对接 `codex-acp` 上报的后台终端任务状态，与顶栏 [`SessionSummary`](../V1/session-summary.md) 活跃进程面板打通——优先提供 ACP 协议级「停止后台终端」动作，进程组信号清理作为兜底。

### 6.3 原地编辑重发（`session/rewind`）与分支探索（`session/fork`）

1. 记录每轮 `cursor_update` 游标至本地消息轮次元数据（`#[serde(default)]`）。
2. 当握手声明支持 `session/rewind` 与 `session/fork` 时：
   - 悬停历史用户提问块（`PromptBlockView`）提供「从此轮重新编辑」与「从此处分叉新会话」操作；
   - 重新编辑前明确提示「将回退此轮之后的对话记录（不会自动回滚磁盘上已修改的代码文件）」，确认后调用 `session/rewind` 并填入原提问供修改重发；
   - 分叉操作调用 `session/fork` 在侧栏同项目下生成带溯源标题的新会话，零文件拷贝、纯 ACP 原生完成。

### 6.4 原生归档一致性与 Chrome 浏览器协同加固

1. **原生归档协议优先级**：`parse_archive_protocol` 优先采用 ACP 标准 `agentCapabilities.sessionCapabilities.archive`（`session/archive`、`session/unarchive`、`session/list { archived: "only" }`），仅在未声明标准能力但声明了 `sessionIndex` / `sessionArchive` 时使用现有 `_session/archive` 兼容路径。归档正在热驻留的会话前先优雅关闭活跃 `Link`。
2. **Chrome DevTools MCP 稳定性打磨**（针对 [浏览器方案实测问题](../V1/browser-automation.md)）：
   - 核查并消除 `codex-acp` 首轮延迟加载 MCP 工具时偶发误答「工具不可用」的启动时序问题（确保安装器固定 Node 绝对路径并在连接预热阶段确认 MCP 就绪）；
   - 强化跨轮 SHA-256 `pageId` 与实际页面 URL 的二次核验提示，针对外站新标签空白页（`about:blank`）或 `PageUnavailable` 给出清晰的页面状态诊断，避免工具返回完成但实际为空白页的静默假成功。

---

## 7. 分阶段交付计划与验收标准

所有改动严格遵循 `AGENTS.md` 开发规范：涉及 `DESIGN.md` 令牌改动先执行 `swift scripts/ds-theme.swift`；涉及任何 `.swift` UI 文件必须通过 `swift scripts/ds-validate.swift && swift build --package-path app`；涉及 Rust 内核与 UniFFI 桥接必须执行 `cargo test --manifest-path core/Cargo.toml --workspace --locked`、`./scripts/build-core.sh` 与 `python3 scripts/test-app.py`。每完成一个独立板块使用中文提交 commit。

| 阶段 | 独立提交板块 | 自动化测试与真机验收通过标准 |
| --- | --- | --- |
| **P0-1** | 移除 Codex 私有日志扫描与纯 ACP 用量/额度校准 | 沙盒断言刷新用量时零读取 `CODEX_HOME`；`result.usage`、`usage_update` 成本差值与 `quota/status`（含订阅双窗口与 API Key 空池）单测全部通过 |
| **P0-2** | `_session/read` 无锁预览与热连接驻留生命周期 | 外部终端保持同一 Codex 会话活跃时，Sololab 侧栏预览与后台同步零 `thread_active_writer` 报错；连续 3 轮追问复用同一 `codex-acp` PID，空闲超时或退后台后 PID 自动优雅回收 |
| **P0-3** | 设置页四级 ACP 探针、认证状态与路径热重载 | 覆盖缺适配器、握手失败、未登录、已就绪四态展示；修改路径无需重启即可建立新会话；跨 Provider 续接报错清晰且草稿不丢 |
| **P1-1** | Speed 速度档位、Permission Profiles 与模型菜单升级 | `Standard/Fast/Ultrafast` 与自定义 `permission-profile:*` 可选且跨重启持久化；切换模型自动校验 `reasoning_effort`；`ds-validate.swift` 零违规 |
| **P1-2** | 斜杠命令 `input.hint`、空列表刷新与对账加固 | `/status`、`/mcp`、`/compact` 走瞬态面板且后续同步零对账错误；`/review*`、`/goal` 正常进入对话流并附参数提示；Skills 点击触发准确 |
| **P1-3** | 精细化审批作用域与 `_session/steering` 无损插话 | 同为 `allow_always` 的会话授权、命令前缀规则、域名规则在卡片上明确区分且非默认高亮；运行中插话走 `_session/steering` 注入不杀进程，取消与拒绝严格分离 |
| **P2-1** | 子 Agent 视图、后台终端停止、`rewind/fork` 与浏览器加固 | 多子 Agent 并行进度可展开且支持单子任务取消；`session/rewind` 与 `session/fork` 在真机 `codex-acp` 下历史对账一致；Chrome `browser_live_recovery` 与 `browser_live_business` 回归全绿 |
