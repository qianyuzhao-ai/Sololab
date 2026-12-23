# Sololab 文档中心

> **置顶 · [Pi 详细适配方案](pi-adaptation.md)**（含扩展生态、已实现能力与待验收项）
> 优先整改用量来源、验证原会话续接，再完善模型与思考配置、扩展询问和 V2 多会话协同。

**所有 CLI 连接只允许使用 ACP（Agent Client Protocol）。** 这一约束覆盖现有和后续接入的 CLI。详见[连接规则与能力缺失时的处理](V1/acp-compatibility.md#连接规则)。

**Sololab** 是面向 macOS 开发者的原生多 Agent 工作台。项目文档按版本归档。

## V1 版本规划

[V1 文档](./V1/) 覆盖从界面原型到发布的五个阶段（Phase 0 至 Phase 4）。

- **接入范围**　V1 计划通过 ACP 接入四个 CLI，包括 Google Antigravity（反重力）、Codex、Grok Build 和 Pi。
- **本地 CLI 历史**　V1 计划支持查看四个 CLI 在终端中已有的对话，并从 Sololab 续接原会话。无法续接时保留可读取的历史。
- **界面与交互**　参考 Dia、Arc 和 Craft，采用内嵌圆角画布、可折叠染色分组侧边栏和悬浮输入框。
- **单仓开发**　`app/` 放 SwiftUI 与 AppKit 客户端，`core/` 放 Rust 内核。应用构建先生成 Rust 静态库和绑定，协议样本与验收标准随代码一起维护。

### 当前进度

主应用已发布至 `0.1.10`，通过 UniFFI 静态链接同仓 Rust 内核，完整接入 Antigravity、Codex、Grok Build 和 Pi 四套 ACP 入口，覆盖本地 SQLite 持久化、CLI 历史同步与原 ID 续接、Chrome DevTools MCP 会话级浏览器授权、顶部语音输入、原生多屏截图矢量标注与视觉翻译、会话摘要与后台进程监管，以及 `480×460` 原生分屏自适应布局。首次运行请先执行 `./scripts/build-core.sh`，详见[客户端说明](../app/README.md)。

---

## V2 版本规划（多 Agent 协同）

[V2 文档](./V2/) 在 V1 单会话专注体验与四家 ACP 稳定接入的基础上，重点向**多 Agent 并行、对比、接力与工作区隔离协同**拓展：

- **Split 并排对比与广播**　同屏并排 2–3 个独立 ACP 会话，支持广播提问、单路独立追问与单路失败独立重试，窄窗下自动无损折叠切换。
- **Git Worktree 并发隔离**　为同时动手修改代码的多个 Agent 按需分配受管 `git worktree`，完成后对照 Diff 择优采纳回主工作区，彻底消除并发写文件踩踏。
- **Agent 接力与内嵌审查（Handoff）**　显式勾选结论片段与 Git Diff 组装交接包，打通「规划 → 实现 → 审查」跨 CLI 协作流水线，时间线保留双向溯源锚点。
- **Mission Grid 与待办聚合**　全局看板监控后台多路长任务状态、耗时与水位，集中呈现待决权限审批与扩展问答（严格绑定原会话逐单确认，禁止跨会话批量放行）。

### V2 文档索引

| 文档 | 内容 |
| --- | --- |
| [V2 总览与导览](./V2/README.md) | V1 到 V2 的演进边界、四大协同支柱、ACP 合规红线与目录拓扑 |
| [多 Agent 协同产品规格](./V2/product-spec.md) | 协同组模型、并排广播、Worktree 隔离、Handoff 接力审查、Mission Grid 与独占资源仲裁 |
| [并发架构与引擎契约](./V2/architecture-and-engine.md) | `sololab-core` 协同编排层、UniFFI 拓展接口草案、受管 Worktree 机制、多路流式背压与 SQLite 表设计 |
| [多 Agent 界面与交互规范](./V2/ux-and-interaction.md) | 延续 Dia · Arc · Craft 气质的 `Focus / Split / Grid` 三态舞台、广播悬浮输入框与窄窗自适应规范 |
| [实施路线图与验收标准](./V2/roadmap-and-acceptance.md) | M1 至 M4 里程碑划分、离线 6 路高并发 120Hz 压测预算与四家真实 CLI 协同验收清单 |

---

### 当前仓库导览（`Sololab-Swift`）

| 入口 | 说明 |
| --- | --- |
| [DESIGN.md](../DESIGN.md) | 设计系统唯一事实源（AppKit 动态语义色、排版、圆角、间距、阴影与弹簧令牌） |
| [AGENTS.md](../AGENTS.md) | Agent 编码与 UI 改动强制规范（组件契约与提交前校验命令） |
| [app/README.md](../app/README.md) | macOS SwiftPM 工程运行方式、快捷键、设计系统命令与源码目录说明 |
| [core/README.md](../core/README.md) | Rust workspace、ACP 读帧器和离线验证命令 |
| `scripts/` | 本地启动脚本（`run-app.sh`）、令牌生成器（`ds-theme.swift`）与设计系统静态校验器（`ds-validate.swift`） |

### V1 文档索引

| 文档 | 内容 |
| --- | --- |
| [产品规格](./V1/product-spec.md) | V1 功能范围、用户流程、历史恢复与数据边界 |
| [CLI 输出与界面适配](./V1/output-and-ui.md) | Phase 0 前置调研、事件显示规则与回放样本 |
| [消息对话流设计](./V1/conversation-stream.md) | Focus 会话阅读中轴、过程自动收束、块级 Markdown、工具 Diff 与审批卡契约 |
| [设计系统与交互规范](./V1/design-system-and-ux.md) | 视觉语言、核心界面、动效与无障碍适配 |
| [技术架构](./V1/architecture.md) | Swift 与 Rust 分层、UniFFI 桥接、单仓构建、进程管理与数据归属 |
| [ACP 兼容性与权限审批](./V1/acp-compatibility.md) | 四个 CLI 的启动命令、握手记录与审批差异 |
| [浏览器操作方案（草案）](./V1/browser-automation.md) | 通过 ACP 按会话提供 Chrome DevTools MCP，控制本机 Chrome 的授权、并发与验收条件 |
| [语音输入方案（草案）](./V1/voice-input.md) | 顶部刘海悬浮语音输入交互设计、与 QuotaNotch 协同及 Google Gemini Transcribe Live 1 API 接入方案 |
| [截图、标注与翻译方案（草案）](./V1/screenshot.md) | 原生多屏区域/窗口截图、矢量绘图与隐私马赛克脱敏、贴入对话及 DeepSeek Flash 视觉翻译 API 接入方案 |
| [会话摘要按钮与浮层方案（草案）](./V1/session-summary.md) | 顶栏摘要按钮四态与锚定 Popover、工作项目与 Git 分支识别、会话元信息与上下文水位、本对话活跃后台进程识别与强制停止 |
| [引擎契约](./V1/engine-contract.md) | UniFFI 命令与 Rust 快照、事件、审批和进程生命周期 |
| [实施路线图](./V1/roadmap.md) | Phase 0 至 Phase 4 的目标与交付范围 |
| [验收标准](./V1/acceptance-criteria.md) | 各阶段的测试场景与通过条件 |
