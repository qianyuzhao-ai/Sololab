# V1 · 四家 CLI 输出与界面适配

**Phase 0 的第一步是核对输出样本。** 先在四个 CLI 上验证相同场景，再确定 Focus 画布、工具详情和历史回放的组件。Phase 1 负责正式接入。首轮调研使用 ACP v1，观察 Sololab 进程实际收到的 JSON-RPC 帧，终端截图仅辅助理解。

## 证据范围

本轮已查阅官方资料、适配器代码及[本机握手记录](acp-compatibility.md)。握手中的 promptCapabilities 描述可发送的输入，不能证明 Agent 会返回图片、音频或资源。下表列出各来源能确认的行为，空缺项要用真实输出补齐。未采集模型对话或个人历史。

| 来源 | 已有依据 | 设计与实测重点 |
| --- | --- | --- |
| [Antigravity](https://antigravity.google/docs/ide/extensions/acp/) · agy 1.6.1 | Google 展示了回复、工具调用、文件 Diff、命令执行输出和审批 | 时间线区分命令和文件编辑。采样确认 Diff 字段、命令输出是否带终端引用、运行失败和历史回放的差别。暂不假设存在独立思考块 |
| [Codex ACP](https://github.com/agentclientprotocol/codex-acp) · 2.16.1 | 适配器列出推理、Shell、文件变更、MCP、检索、图片生成与查看、审查、计划及用量事件 | 按返回的内容类型展示工具结果。生成图片的工具事件不保证附带图片字节。核对多文件编辑、搜索来源、审查结果和子会话引用。不能依赖 AIR 专用字段 |
| [Grok Build](https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/15-agent-mode.md) · 2.0.21 | 文档列出 agent_message_chunk、agent_thought_chunk、tool_call、tool_call_update 和 plan。本机握手先收到 _x.ai/settings/update | 独立显示正文、思考与计划。设置通知不进入对话。验证重试、上下文压缩和 Diff 审查等扩展通知，只有识别出语义后才显示对应状态 |
| [Pi ACP](https://github.com/svkozak/pi-acp) · 0.0.36 | 本机 dist/index.js 将 thinking_delta 转为 agent_thought_chunk，正文与部分扩展文本共用 agent_message_chunk。edit 可返回 oldText/newText，usage_update 可含费用，扩展问答借用权限请求 | 实测晚到的思考、编辑前快照不可用、扩展问答、上下文占用。没有可靠标记时保留原文，不用关键词猜测消息类型。Pi 终端专用控件不假设可用 |

[Codex 计划格式](https://github.com/agentclientprotocol/codex-acp/blob/main/docs/plans.md)随协商变化。ACP v1 未声明 plan 时，清单走 plan，Markdown 计划作为普通正文完成后返回。支持完整快照后才声明 `clientCapabilities.plan: {}`，此时 plan_update 中的 items 和 markdown 按 planId 更新。两种模式分别采样，禁止从正文再生成重复计划。

## 事件如何显示

以下是通用接收规则，单个 CLI 只启用它实际返回的部分。依据为 [ACP 内容块](https://agentclientprotocol.com/protocol/v1/content)、[工具更新](https://agentclientprotocol.com/protocol/v1/tool-calls)和[轮次生命周期](https://agentclientprotocol.com/protocol/v1/prompt-turn)。

| 收到的内容 | 画布或控件 | 更新规则 |
| --- | --- | --- |
| user_message_chunk、agent_message_chunk | 用户提问块、Markdown 正文 | 按角色、消息 ID 和块类型合并相邻文本。无 ID 时只合并连续同类片段，跨工具或思考保留顺序。增量解析代码围栏、表格、列表、引用和链接 |
| agent_thought_chunk | 可展开的次级文字 | 仅展示实际返回内容。迟到片段不得覆盖正文，无数据不显示占位或推算时长 |
| text、image、audio、resource、resource_link | 正文、缩略图、按需播放、文件预览或链接 | 保留混排顺序，依据 MIME 与大小限制解码。未知格式显示名称与类型。禁止自动请求远程资源、执行 HTML 或打开本机路径 |
| tool_call、tool_call_update | 同一条可展开工具行 | 按会话、连接与 toolCallId 定位，状态和标题按字段更新，未提供的字段保留。更新中出现 content 时替换整个数组，空数组清空。多工具交错时不按最后一行归并 |
| 工具 content 内的 content、diff、terminal | 嵌套内容、逐文件差异、终端面板 | diff 使用 path、oldText、newText，保留空字符串与缺失值的区别。terminalId 仅作引用，无可用缓冲时显示“输出不可用”。命令输出按等宽纯文本展示，过滤终端控制序列 |
| rawInput、rawOutput、locations | 折叠参数、结果和文件定位 | 对象用脱敏结构树，字符串按纯文本展示。已展示的结构化结果不再平铺一遍。超长输出分段加载，无法确认的路径不可直接跳转 |
| plan、plan_update | 内联步骤或 Markdown 计划 | 旧版 entries 整体替换，带 ID 的完整快照覆盖对应计划。空清单清除旧步骤。普通 Markdown 任务列表留在消息内 |
| session/request_permission | 审批卡或扩展问答 | 按[四家权限规则](acp-compatibility.md)处理。历史回放仅展示结果，普通工具事件不生成授权按钮 |
| usage_update、session_info_update、available_commands_update、config_option_update、current_mode_update | 用量、标题、命令菜单与模型设置 | 不插入正文。上下文占用与累计消耗分开，费用缺失不显示为零。历史配置不能覆盖当前连接设置 |
| prompt 结果、JSON-RPC 错误、断连 | 轮次结束、停止、受限或中断提示 | 保留部分输出。工具失败只更新工具行，等待 prompt 结果再结束整轮。stderr 进入脱敏诊断 |
| 未知类型 | 可见内容用“暂不支持的内容”占位，未知通知仅记类型 | 继续处理后续帧，禁止原样显示敏感载荷或用未知请求触发操作 |

## Phase 0 采样与验收

1. 使用隔离测试目录和无敏感信息的样本项目。逐家记录 CLI、适配器、模型、协商能力和采样时间。分别收集实时 session/update、反向请求、prompt 结果和 session/load 回放。直接读取 CLI 本地记录时另记来源及字段映射，不能当作 ACP 帧解析。
2. 四家使用相同任务。先输出含中文、表格、链接与代码的回答，再读取和编辑两个样本文件，运行一条成功和一条失败的测试，最后验证拒绝、停止及恢复。按能力补采计划、图片、搜索、MCP、扩展问答和用量。区分未观察、明确不支持和测试阻塞。
3. 仅保存脱敏帧，替换路径、凭据、用户内容和二进制，保持 ID 引用、字段缺失及到达顺序。每家至少保留一组真实多轮流和对应回放，附预期组件顺序与终态。缺少真实样本时标记待验证，不以模拟结果通过验收。
4. Design Lab 支持逐帧、连续、暂停和重放。比较两种主题下的实时与历史视图。正文不重字，工具和计划不重复，历史不恢复审批按钮，未知事件不阻塞下一条，收起详情后阅读位置稳定。

### 可立即使用的模拟输入

[四组 JSONL 样本](fixtures/cli-output.synthetic.jsonl)是手写的协议示例，非真实抓包。每行是一条入站帧，按 params.sessionId 分组，无 sessionId 的设置通知作为 Grok 连接级事件处理，独立按文件顺序回放。只包含局部场景，未模拟完整握手和轮次。

| 分组 | 最终可见结果 |
| --- | --- |
| agy-demo | 一条已完成的 edit，保留标题，展开仅见一份 a.txt 差异 |
| codex-demo | 同一计划只保留“读取、验证”最终快照，跨分片代码围栏合成一个 Swift 代码块 |
| grok-demo | 握手设置通知不占行，思考、两步计划与正文分别可见 |
| pi-demo | 一次扩展选择题、上下文 25%，未提供费用，普通回答中不出现用量 JSON |
