# Pi 详细适配方案

**状态：基础能力已实现，扩展兼容性待真机验收。** Sololab 已接入 `pi-acp`。本轮先解决用量来源和原会话续接，再验证扩展交互，最后接入 V2 多会话。本文不代表真机验收结果。

目标场景：用户从项目中选中一条 Pi 历史，切换模型与思考强度，发送带图片的问题，回答扩展询问。重启 Sololab 后，用户仍能在原会话继续工作。任一步失败，都能找回已保存的内容和未发送的草稿。

## Pi 扩展生态：哪些能直接用？

**让 Pi 加载并执行用户信任的扩展，Sololab 只消费 ACP 事件。** 不需要在 Swift 中运行 TypeScript。能调用某个扩展命令，不代表能列出它所属的包、版本和启用状态。没有注册命令的钩子也可能正在运行。

核对依据：[Pi 扩展](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/extensions.md)、[Pi Packages](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/packages.md)、[适配器说明](https://github.com/svkozak/pi-acp#extensions)。下表按本机 Pi 1.10.0 文档及 `pi-acp` 0.0.36 发布包的 README、`dist/index.js` 核对，不把上游主分支当作已发布功能。

| 生态能力 | 现有代码与证据 | 还缺什么 |
| --- | --- | --- |
| 扩展命令、提示词模板、Skills | Rust `session.rs` 的 `parse_slash_commands` 解析名称和描述；[SkillCatalog](../app/Sources/Store/SkillCatalog.swift) 将 `skill:` 归入技能；[Composer](../app/Sources/Features/Composer/Composer.swift) 插入 `/名称 `，可继续填参数 | 适配器 `toAvailableCommands` 未保留可靠的包来源，普通命令与模板不能准确区分。Sololab 未保留 `input.hint`。本地技能候选不代表 Pi 已加载 |
| 工具、钩子、上下文处理 | Pi 执行钩子；注册工具走现有 ACP 工具流。[会话流测试](../app/Tests/SololabTests/ConversationStreamTests.swift) 覆盖通用展示 | 不能观察所有内部钩子。第三方工具的特殊返回、拦截效果需分别验证，不运行其终端渲染器 |
| 消息与扩展询问 | `session.rs` 识别询问；[权限卡](../app/Sources/Features/FocusSession/PermissionCardView.swift) 区分问答和授权；[系统通知](../app/Sources/Store/NotificationCoordinator.swift) 已区分提醒 | `notify`、扩展错误可能只是聊天文本，不等于系统通知。真实扩展的确认、拒绝、单选与取消仍需端到端验证 |
| 模型、思考与用量 | [模型测试](../app/Tests/SololabTests/ModelCatalogTests.swift) 覆盖按模型探测；[GrokPiTests](../app/Tests/SololabTests/GrokPiTests.swift) 覆盖过滤重复模式、统计隔离、身份恢复与本地归档 | 扩展注册的模型只认 ACP 实际返回值。现有代码不能据此识别具体提供方扩展 |
| 历史和运行控制 | `session.rs` 已有 list、load、set_config_option、cancel；[失败保护测试](../app/Tests/SololabTests/SessionFallbackTests.swift) 覆盖草稿和消息保留 | `pi-acp` 明示：扩展新建、分叉或切换会话后，当前线程可能跟随新会话，重载却回到原会话。通用加载逻辑不能保证解决此问题 |
| 自由输入和终端界面 | 0.0.36 会取消 `input/editor`；`custom` 无交互结果；状态栏、挂件、页眉页脚等不转发 | 不宣称支持 TUI、Pi 主题或快捷键。优先使用扩展自己提供的带参数命令 |
| 包管理与项目信任 | Pi Packages 可分发扩展、技能、模板和主题，扩展具有 Pi 进程权限 | 未发现可用的 ACP 包管理接口。安装、更新、启停和信任由用户在 Pi 侧管理，不代为执行包命令或修改配置 |

### 首批兼容验证

1. **先测命令是否准确。** 在两个项目启用不同的无副作用命令、模板和技能，检查菜单、参数和展开结果。当前 `SkillCatalog` 合并会话与全局目录，[RustCoreEngineClient](../app/Sources/EngineBridge/RustCoreEngineClient.swift) 只应用非空命令数组。补测显式空列表能否清除旧项，把「未上报」与「已清空」分开。
2. **再测一次完整交互。** 参考 Pi 自带 `hello.ts`、`permission-gate.ts`、`protected-paths.ts`，分别验证自定义工具、确认拒绝和路径保护。用隔离项目与无敏感内容的临时文件；不把安装示例等同于启用保护。再用一个必须调用 `custom` 的命令验证不支持时不会永久等待。
3. **单独测会话切换。** 在临时会话 A 触发扩展分叉到 B，记录 ACP 暴露的 ID、后续消息归属和重载结果。若协议无法识别切换，不将此类扩展列为兼容；不能靠解析聊天文字猜测 ID。
4. **最后再决定是否做扩展目录。** 首版只列当前会话可用命令和技能。只有适配器能通过 ACP 返回可信的包标识、作用域和状态后，再设计已安装扩展列表。

本次已运行 4 个 Swift 测试套件中的 7 个相关测试，全部通过。范围为 `GrokPiTests`、`SessionFallbackTests`、`codexAndPiProbeDistinctPerModelEffortsViaACP` 和 `multimodalQuestionSummaryJSONTreeAndLiveVsHistoryReplay`。这些是受控测试，不是第三方扩展认证。

## 1. 现状与边界

遵循[连接规则](V1/acp-compatibility.md#连接规则)。唯一链路是 Swift → UniFFI → Rust → 本地 stdio ACP → `pi-acp`。安装参考 [`scripts/install-pi-acp.sh`](../scripts/install-pi-acp.sh)。Sololab、调试脚本和测试均不得直连 Pi RPC、SDK、普通 CLI 或模型服务，不读取 Pi 私有历史和凭据。

[既有探测](V1/acp-compatibility.md#接入基线)记录的是 Pi 1.10.0 与 `svkozak/pi-acp` 0.0.36。版本用于复现，功能开关取决于本次握手、当前会话声明和实测结果。

| 能力 | 已知事实 | 交付条件 |
| --- | --- | --- |
| 列表与加载 | 握手声明 list、loadSession | 能找回指定项目的既有会话并按原 ID 续接，不能只测新建 |
| 模型与思考 | 适配器可能把思考级别重复放进旧版 modes | 按配置项 ID 映射，不能显示为审批模式 |
| 图片与文件 | 基线声明图片，未支持内嵌上下文、音频 | 逐项检查，不支持时由用户决定是否转换或移除 |
| 扩展交互 | confirm、select 借用权限请求 | 按原选项回传；不承诺逐工具审批或自由输入 |
| 用量 | 已有 `/session` 差值逻辑；Swift 另有私有目录扫描路径 | 移除扫描，只保留 ACP 与 Sololab 自有记录 |
| 浏览器 | [基线适配器未转交 MCP 配置](V1/browser-automation.md) | 保持关闭，升级后须用本地测试页验证实际调用与撤权 |

## 2. P0：先修正用量来源

[`UsageHistory.swift`](../app/Sources/Store/UsageHistory.swift) 当前会按 `PI_CODING_AGENT_SESSION_DIR` 或默认目录枚举 Pi 会话。这与连接规则冲突。此项独立提交，不等其他功能完成。

1. 移除 Pi 目录发现、文件解析入口和对应定时刷新路径。历史图表仅汇总 Sololab 保存的 ACP 轮次，标注「仅统计 Sololab 已记录的用量」。旧汇总无法确认来源时不合并，不删除用户会话。
2. 复核 Rust [`session.rs`](../core/crates/sololab-core/src/session.rs) 与 [`usage.rs`](../core/crates/sololab-core/src/usage.rs)：仅对握手标识为 `pi-acp` 0.0.36、支持加载且当前会话声明 `session` 命令的连接，通过 ACP `session/prompt` 在用户轮次前后查询 `/session`。同会话串行执行，统计回复不写入对话、摘要或接力内容。
3. 例：累计输入从 100 增至 145，输出从 20 增至 32，记本轮输入 45、输出 12。输入含缓存读写，不重复累加。计数缺失、回退或跨会话时记未知；查询失败不重发用户消息。`usage_update` 的上下文占用与账户额度分开显示，缺费用不填零。
4. 验收：用注入的文件访问记录器断言刷新时不访问 Pi 目录；用合成 ACP 流覆盖重复回放、计数回退、未知版本和统计超时。重复刷新后同一轮只计一次。

## 3. P0：连接、恢复与取消

入口见 [`AppSettings.swift`](../app/Sources/Store/AppSettings.swift) 和 [`lib.rs`](../core/crates/sololab-core/src/lib.rs)。Rust 负责进程和能力判断，Swift 展示状态与可执行操作，不在视图按版本猜测能力。

| 阶段 | 正常路径 | 失败处理 |
| --- | --- | --- |
| 检测 | 查找配置的 `pi-acp`，发送 `initialize`，记录协议版本、适配器标识和能力 | 缺失提示安装；握手失败提示检查路径；握手成功不等于已登录 |
| 发现 | 按项目绝对路径调用 `session/list`，跟随 `nextCursor`，按提供方、项目和会话 ID 去重 | 遇到重复游标停止分页并标记不完整；不清空已有列表 |
| 打开 | 先显示本地快照，再用原 cwd、sessionId 调用 `session/load`；暂存回放，成功后合并 | 加载失败或 ID 无法确认时只读预览，保留草稿；禁止改用最近会话 |
| 新建 | 仅用户明确新建时调用 `session/new`，保存返回的 ID，再允许首轮发送 | 认证失败提示用户完成登录后重试，不创建替代会话 |
| 发送 | 每个会话同时只允许一个用户轮次；按连接代次与会话路由更新 | 断线保留部分输出，标记结果未确认；恢复后先加载，不自动重发 |
| 停止 | 发送 `session/cancel`，停止接受该轮新决策，等待原请求结束 | 超时隔离旧连接，忽略迟到事件；不能把取消请求当成工具已撤销 |

**真机验收**：准备同项目两条标题相同、内容不同的已有记录，另一个项目一条。选中较早的一条，续写唯一标记，重启后再加载两次。只有目标 ID 出现一次标记，另一项目不混入。分别记录 ACP 创建与用户已有终端会话的可见范围，不通过读取私有文件核对。

## 4. P1：让 Pi 的会话配置和输出可用

- **模型与思考强度**：新建、加载及配置更新后刷新可选项和当前值。优先使用 `configOptions` 和 `session/set_config_option`，仅提交服务端给出的 ID。切换模型后重新核对思考选项，不能沿用失效值。失败恢复上次确认值，缺选项时隐藏控件。保留 Rust 对 Pi 旧版 `modes` 的过滤。
- **斜杠命令**：按 `available_commands_update` 更新当前会话候选，允许声明晚于首屏。用户主动选择的命令走正常对话；仅内部统计请求隔离。切换会话不复用上一会话的命令清单。
- **附件**：在 [`Composer.swift`](../app/Sources/Features/Composer/Composer.swift) 发送前逐项检查。图片按协商能力发送；文本文件不支持内嵌时先展示转换后的正文及范围，确认后再发送。二进制和音频无法发送时指明文件名并保留草稿，不静默丢弃。
- **流式输出**：按[消息流契约](V1/conversation-stream.md)区分正文与思考。思考晚到不覆盖正文；扩展文本没有结构化标记时原样展示。工具按 `toolCallId` 合并更新，编辑有可靠 `oldText/newText` 才展示前后差异，缺快照不捏造删除内容。

## 5. P1：扩展询问与审批

沿用首次使用提示：「Pi 的工具审批由扩展控制。未配置审批扩展时，工具可能直接执行。」工具通知和事后 Diff 均不产生审批卡。

1. 收到 `session/request_permission` 后，按连接代次、会话 ID、JSON-RPC 请求 ID 绑定待办，保留 ID 类型。只有结构化信息明确为 `confirm` 或 `select` 时才标为「扩展询问」。其他请求保留原始权限语义。
2. 保留题目、说明、顺序与 `optionId`。例如[合成样本](V1/fixtures/cli-output.synthetic.jsonl)中两个选项均为 `allow_once`，选择「列表」必须向请求 `7` 返回 `selected`、`optionId: "1"`，不能按 kind 选第一项。`select` 是多项中选一，不推断支持多选。
3. 明确拒绝应返回对应选项；关闭询问返回 `cancelled`。提交后禁用重复操作，断线或回放的旧卡片只读。`input`、`editor` 无可用协议入口时显示适配器原提示，不把自由文本伪装成授权。
4. 用测试扩展经 ACP 验证确认、拒绝、三选一、取消和等待中断线。若声称扩展能拦截写入，另在临时项目验证拒绝后目标文件未改变。没有测试扩展时标为未验证。

## 6. P2：V2 多会话验收

对照 [V2 路线图](V2/roadmap-and-acceptance.md)，补充以下判定口径：

- **混合广播**：Antigravity、Codex、Pi 三栏发送文本文件和图片。先列出各栏差异，确认后每个选中会话只收到一条用户提问。单独记录内部统计请求，不计入用户提问次数。取消转换时不发出未确认的广播。
- **待办路由**：两条 Pi 连接同时使用请求 ID `7`，反序作答并取消其中一路。检查各自响应内容，另一栏继续输出。后台卡片跳转必须定位原会话。
- **工作区隔离**：两个工作目录分别加载历史、切换模型和停止生成。检查列表、命令、草稿、用量与工具结果均不串线。接力只带用户确认的内容，不传递授权或待答请求。

## 7. 提交与发布条件

| 顺序 | 独立提交范围 | 通过标准 |
| --- | --- | --- |
| 1 | Swift 用量来源与 Rust 统计回归 | 无私有目录访问，未知值不计零，统计回复不污染消息 |
| 2 | ACP 探测、列表、加载和取消 | 原 ID 续接、离线预览、断线恢复通过；不隐式新建或重发 |
| 3 | 配置、附件、流式输出与扩展卡片 | 配置失败可恢复，附件不静默丢失，选项精确回传 |
| 4 | 多栏广播与后台待办 | 并发重复 ID、取消、跨项目隔离通过 |

每次先跑受控 stdio ACP 测试，再用真实 `pi-acp` 验证。内核执行 `cargo test --manifest-path core/Cargo.toml`；桥接变更后运行 `./scripts/build-core.sh`。Swift UI 改动执行 `swift scripts/ds-validate.swift && swift build --package-path app`，再运行 `swift test --package-path app`。

每项留档：提交号、适配器握手标识、能力摘要、场景、预期、实际结果、通过／失败／未验证。只保存脱敏事件顺序与关联 ID，不提交真实提示词、项目路径或凭据。P0 未通过时不宣称完整适配；升级后重新协商，未验证的版本特例保持关闭，保留基础 ACP 能力和本地记录。
