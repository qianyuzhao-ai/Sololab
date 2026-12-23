# Sololab V2 文档导览：多 Agent 协同

> **唯一协议红线**：V2 所有多 Agent 并发、广播、接力与审查功能，底层连接仍然**只允许使用 ACP（Agent Client Protocol）**。任何协同编排都由 `sololab-core` 在本地完成，严禁绕过 ACP 调用普通 CLI 命令、直连模型服务、提取跨 CLI 凭据，或跨会话批量自动放行权限。详见 [V1 ACP 连接规则](../V1/acp-compatibility.md#连接规则)。

## 1. V1 到 V2 的演进定位

在 V1（`0.1.x`）中，Sololab 完成了面向单会话极速专注体验（**Focus 模式**）的核心基座：
- 通过 Rust 内核与 UniFFI 静态桥接，统一接入 **Google Antigravity、Codex、Grok Build、Pi** 四套 ACP 入口；
- 打通本地 SQLite 持久化、终端 CLI 历史发现与原 ID 续接、模型与思考强度协商、额度状态栏、会话摘要与后台进程监管；
- 落地按会话独占的 Chrome DevTools MCP 浏览器控制、顶部刘海语音输入、多屏截图矢量标注与视觉翻译。

**V2 的核心主题是从「单 Agent 专注对话」拓展到「多 Agent 协同工作台」**：让开发者能够在同一个 macOS 原生窗口中，指挥多个不同专长的 CLI Agent 并排对比方案、在隔离工作树中并发修改代码、按工序接力执行「规划 → 实现 → 审查」，并在统一的待办视角下安全处理多路权限请求。

## 2. V2 多 Agent 协同的四大支柱

| 协同支柱 | 解决的核心痛点 | 核心机制 |
| --- | --- | --- |
| **1. Split 并排对比与广播** | 同一需求想同时对比不同 CLI / 模型的方案质量，来回切会话效率低 | 同屏并排 2–3 个独立 ACP 会话，支持广播提问（Broadcast Prompt）、单路独立追问与单路失败重试 |
| **2. Git Worktree 并发隔离** | 多个 Agent 同时改同一个项目目录会互相覆盖文件、污染构建缓存 | 为并发编码任务按需创建受管 `git worktree` 独立目录，任务完成后对照 Diff 择优应用或合并回主分支 |
| **3. Agent 接力与内嵌审查（Handoff）** | 擅长架构规划、代码编写与严格 Code Review 的往往是不同 Agent 或模型 | 显式组装交接包（选中结论、文件快照与 Git Diff），经用户预览确认后作为标准 ACP 消息投递给下一棒会话 |
| **4. Mission Grid 并行监控与待办聚合** | 后台同时跑 4–6 个长任务时，容易漏掉某一路的权限审批或扩展提问 | 全局网格总览各路实时状态、耗时与上下文水位；聚合待决审批队列，绑定原请求逐单决策，杜绝误放行 |

## 3. V2 目录结构与后续拓展约定

`docs/V2/` 按「产品规格 → 架构与引擎契约 → 界面与交互 → 路线图与验收」组织核心基线文档；后续具体子功能进入详细设计时，可在本目录下按模块新增专题草案（如 `worktree-isolation.md`、`handoff-protocol.md`、`split-canvas.md` 等）。

| 文档 | 范围与职责 |
| --- | --- |
| [产品规格](product-spec.md) | V2 多 Agent 协同场景、四大协同模式的用户流程、能力降级与安全边界 |
| [并发架构与引擎契约](architecture-and-engine.md) | `sololab-core` 多会话编排层、广播与交接数据流、Git Worktree 托管、独占资源锁与 SQLite 表拓展 |
| [多 Agent 界面与交互规范](ux-and-interaction.md) | 延续 Dia · Arc · Craft 气质的 `Focus / Split / Grid` 视图切换、并排画布、广播输入框与交接预览面板规范 |
| [实施路线图与验收标准](roadmap-and-acceptance.md) | M1–M4 里程碑划分、离线高并发合成流压测指标与四家真实 CLI 跨会话协同验收清单 |
