# 首批 CLI 接入与权限审批

首批只接 Google Antigravity（反重力）、Codex、Grok Build 和 Pi。Sololab 是 ACP 客户端，使用本地 stdio。CLI 的沙箱、组织策略、扩展和用户规则仍然生效。界面只展示 Agent 实际交给客户端的决策，不能保证每次执行前都会弹窗。

## 连接规则

**Sololab 与所有 CLI 之间唯一允许的通信协议是 ACP（Agent Client Protocol）。** 这条规则适用于所有版本、开发调试、自动化测试和正式发布。目标是减少绕过服务方规定的接入方式带来的账号风险。使用 ACP 不能保证账号不会被封禁，仍需遵守各服务的条款、授权范围和使用限额。

- Rust 只启动已配置的原生 ACP 入口或经项目确认的 ACP 适配器，通过本地 stdio 发送 `initialize` 并按协商结果调用能力。可在本机查找可执行文件。版本和能力信息以 ACP 返回为准，缺失时显示未知。
- 新建会话、消息与附件、流式输出、工具审批、取消、历史发现、回放、同步和续接均走 ACP。适配器的内部实现与 Sololab 隔离。禁止 Sololab 直接连接底层 App Server、模型 API 或私有服务，禁止用普通命令行收发消息、模拟终端或抓取屏幕。
- 登录由用户在对应 CLI 支持的流程中完成。Sololab 不提取或复用 CLI 的令牌、Cookie 或密钥，不绕过权限确认。不得直接读写 CLI 自有历史文件、数据库或日志来同步会话。可离线读取 Sololab 自己保存的快照。
- 无可用 ACP 入口、握手失败、认证失效或能力不足时，停止受影响的操作，给出原因并保留本地记录和草稿。禁止自动切换到其他协议或新建替代会话。

## 接入基线

2026-12-21 在本机临时目录使用空 clientCapabilities 发送 ACP v1 `initialize`。下表四组均返回版本 1、`loadSession: true` 和图片能力。未创建会话，未发送模型请求。登录、审批效果、续接和历史回放仍需按[验收清单](acceptance-criteria.md)实测。版本用于复现，升级后重新协商。

| 产品 | 本机版本 | 启动命令 | 内嵌上下文 / 音频 |
| --- | --- | --- | --- |
| Google Antigravity CLI | agy 1.6.1 | `agy acp` | 支持 / 支持 |
| Codex | codex-cli 0.177.4，@agentclientprotocol/codex-acp 2.16.1 | `codex-acp` | 支持 / 未声明 |
| Grok Build | grok 2.0.21 unified，public 1.0.112 | `grok agent stdio` | 支持 / 不支持 |
| Pi | pi 1.10.0，svkozak/pi-acp 0.0.36 | `pi-acp` | 不支持 / 不支持 |

2026-12-24 补充。上表记录首次握手的结果。Sololab 现在为 Pi 受管入口启用 `PI_ACP_ENABLE_EMBEDDED_CONTEXT=true`，已在 0.0.36 验证代码和 Markdown 附件。自定义入口仍按实际握手决定是否需要转换预览。安装或升级时，脚本通过 Cargo 运行 Rust 内核的 ACP 能力校验。Pi 的浏览器 MCP 授权保持关闭。详见 [Pi 适配与验收记录](../V2/pi-adaptation.md)。

探测时分别报告 CLI 与适配器的路径、版本、握手结果及认证状态。只看到可执行文件或握手成功时，不能标记为已登录。适配器缺失时提示安装对应包，禁止将普通交互 CLI 当作 ACP 进程启动。文件附件按实际能力发送，不支持时保留草稿并提示用户选择是否转为可预览的文本。

## 终端历史的发现与恢复

上述四组握手均声明 `sessionCapabilities.list` 与 `loadSession`。这两项分别表示可以请求列表和加载，是否能访问独立终端创建的记录仍需逐家验证。

- 按 [ACP Session List](https://agentclientprotocol.com/protocol/v1/session-list) 协商列表能力。以项目绝对路径作为 cwd，按 nextCursor 分页。按 [Session Setup](https://agentclientprotocol.com/protocol/v1/session-setup) 使用原 sessionId 和 cwd 调用 session/load，接收回放。禁止用“最近一次会话”替代用户选中的 ID。
- 对 Antigravity、Grok Build 验证原生入口与终端共享历史范围。对 Codex、Pi 额外核对适配器与底层 CLI 使用同一配置和历史目录，验证原生 ID 与 ACP ID 的对应关系。
- 列表缺失或覆盖不全时，只展示 ACP 可见的记录和已有本地快照，并标注能力限制。禁止调用额外的查询、导出命令或解析 CLI 存储。无法可靠映射 ID 时仅预览。若四家中任何一家无法读取或续接正常保存的终端会话，记录为该家验收阻塞。

## 账户额度

- 若握手声明了 `agentCapabilities.quota`，通过 ACP `quota/status` 查询。根据 `window` 区分 5 小时和每周额度，不能依赖返回顺序。
- Antigravity 也支持[通过 ACP 查询用量](https://antigravity.google/docs/changelog/?tab=cli)。仅在临时探测会话的 `available_commands_update` 声明 `usage` 后，在同一会话通过 `session/prompt` 提交 `/usage`。只解析回复中 Quota 部分各模型组的剩余比例，不写入工作区会话或 Token 统计。
- Grok Build 在 ACP 握手标识 `_meta.grokShell: true` 且未提供标准额度能力时，使用 [Grok Shell 的只读 ACP 账单扩展](https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-shell/src/extensions/billing.rs) `_x.ai/billing`。仅接受明确标记为每周的 `creditUsagePercent`，以 `currentPeriod.end` 作为重置时间。本机 `grok agent stdio` 返回 `grokShell: false`，不支持该查询。
- 上下文占用和轮次 Token 均不能推算账户剩余额度。未提供可识别额度时，面板隐藏相应行，可在刷新按钮的提示中查看原因。

## 每轮用量

优先使用 ACP `session/prompt` 响应的 `usage`。Grok 还可读取[完整的整轮统计](https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-shell/src/agent/mvp_agent/prompt_response_meta_tests.rs) `_meta.usage`，忽略累计和最后一次模型调用的独立字段。

Pi 使用仓库脚本 `scripts/install-pi-acp.sh` 安装适配器。仅在握手标识为 `pi-acp` 0.0.36、支持加载会话且当前会话声明内置 `session` 命令时，通过 ACP 查询 `/session`。首次发送前建立基线，成功结束后查询一次，热连接复用上轮后置计数。释放或重连后重新建立基线。后置查询超时则丢弃连接，保留本轮回复。取两次有效 Token 计数的差值，输入包含缓存读取和写入。统计回复与对话隔离，不录入聊天记录。计数缺失或回退时保留未知状态。

## 四种权限路径

### Google Antigravity

使用原生 ACP。命令或文件修改需要确认时，展示请求中的操作、目标和可选项。CLI 规则已允许或拒绝的操作可能没有审批帧，时间线只记 Agent 报告的结果。新建 Antigravity 会话在权限列表支持时默认选择“完全访问权限”，自动批准文件编辑、命令和工具请求。用户可在发送前切换权限。模型探测与历史同步保持普通权限。只有处于完全访问模式的会话发送消息时，才对该会话的独立 ACP 进程附加 `--dangerously-skip-permissions`。不要根据官方截图固化 Allow / Deny 的 ID 或数量。

依据见 [Google ACP 接入说明](https://antigravity.google/docs/ide/extensions/acp/) 和[权限规则](https://antigravity.google/docs/permissions/)。

### Codex

Sololab 使用无附加参数的 `codex-acp`，只在 ACP 层发送请求。适配器配置见[安装说明](../../app/README.md#codex-接入)。列表与续接使用规范化的项目目录，避免 macOS 下同一目录的 `/var` 与 `/private/var` 别名导致查询遗漏。

已使用 2.16.1 和独立工作目录验证三轮对话。外部 ACP 客户端创建会话，Sololab 通过列表发现并加载，重开 SQLite 后在原 ID 续接。另一个外部 ACP 连接回放了该轮并追加消息，Sololab 再次同步得到三轮。此项验证不直接调用普通 CLI 或读取其存储。权限与工具的真实场景另行验证。

由适配器启动 Codex App Server，将命令、文件变更和额外权限申请转为标准请求。审批策略和沙箱决定何时询问。只展示适配器公开的配置选项，首版不主动放宽现有策略。

特别注意同为 `allow_always` 的选项可能表示 `acceptForSession`、写入命令前缀规则或修改网络规则。保留完整选项名、对象、前缀或主机名，不能统一翻译为“本会话允许”。取消当前任务和选择名为 `cancel` 的拒绝选项也应分别处理。无需依赖 JetBrains AIR 专用元数据。

依据见 [Codex ACP](https://github.com/agentclientprotocol/codex-acp) 与[权限选项映射](https://github.com/agentclientprotocol/codex-acp/blob/main/docs/air-extensions.md#permission-presentation)。

### Grok Build

使用原生 `grok agent stdio`。本机 `grok help acp` 返回未知子命令。握手实测先收到 `_x.ai/settings/update` 通知，再收到 initialize 响应。按请求 ID 匹配响应，未知通知可忽略，禁止把设置通知当成授权。

保留 CLI 当前权限模式、规则与 hooks，不添加 `--always-approve`。需要人工选择时处理标准审批。若选项会记住规则或启用全局自动审批，要显示影响范围，禁止默认选中。首版不提供 Grok 专用规则编辑器，不改写规则或自行拼装选项 ID。

依据见 [xAI Agent Mode](https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/15-agent-mode.md) 与[权限选择处理代码](https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/src/app/dispatch/permissions.rs)。

### Pi

选用 [svkozak/pi-acp](https://github.com/svkozak/pi-acp)，由它启动 `pi --mode rpc`。本机 0.0.36 的 `requestExtensionPermission` 将扩展的 `ctx.ui.confirm`、`ctx.ui.select` 转成 ACP 权限请求。选择题也可能使用 `allow_once`，应保留题目、说明和选项顺序，按原 ID 回传。识别为扩展问答时展示“扩展询问”，不写成“已授权命令”。该版本不支持 input/editor 自由输入，显示适配器返回的提示。

工具执行通知和事后 Diff 不提供执行前拦截。Pi 的 `--approve` 针对项目本地文件信任。没有能拦截工具的扩展时，不能承诺逐工具审批。首次使用明确提示此边界。需要强制审批的用户应先验证其扩展能在拒绝时阻止操作。

## 统一审批契约

参照 [ACP Tool Calls](https://agentclientprotocol.com/protocol/v1/tool-calls) 与 [Prompt Turn](https://agentclientprotocol.com/protocol/v1/prompt-turn)。

1. 收到 `session/request_permission`，校验连接和 sessionId，保留 JSON-RPC id 原始类型、toolCall、options 和所属轮次。只有反向请求产生待办，普通 tool_call 更新不产生审批。
2. 显示工作区、会话、Agent、操作内容及全部选项。按 name 表达范围，kind 仅辅助样式。没有可用选项时提示协议异常并取消请求，不推断授权。多请求独立排队，切换会话不清空。
3. 用户选择后在原连接回复一次。以下示例仅适用于请求中确实提供了 `choice-7` 的情形。

```json
{"jsonrpc":"2.0","id":42,"result":{"outcome":{"outcome":"selected","optionId":"choice-7"}}}
```

4. 停止轮次时发送 `session/cancel` 通知，对所有未决请求逐一回复下列结果，取消期间新到的同轮请求也如此处理。等待原 prompt 的终止响应。选择拒绝仍走 selected，不能用取消代替拒绝。

```json
{"jsonrpc":"2.0","id":42,"result":{"outcome":{"outcome":"cancelled"}}}
```

5. 用户点击和停止竞争时只允许一次状态转移。连接断开后本地标记失效，不向重连进程补发。审计只记录来源、脱敏摘要、选择和时间。客户端不跨请求自动复用授权，不重放历史审批。
