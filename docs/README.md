# Sololab 文档中心

**Sololab** 是面向 macOS 开发者的原生多 Agent 工作台。项目文档按版本归档。

## V1 版本规划

[V1 文档](./V1/) 覆盖从界面原型到发布的五个阶段（Phase 0 至 Phase 4）。

- **接入范围**　V1 计划通过 ACP 接入四个 CLI，包括 Google Antigravity（反重力）、Codex、Grok Build 和 Pi。
- **本地 CLI 历史**　V1 计划支持查看四个 CLI 在终端中已有的对话，并从 Sololab 续接原会话。无法续接时保留可读取的历史。
- **界面与交互**　参考 Dia、Arc 和 Craft，采用内嵌圆角画布、可折叠侧边栏和悬浮输入框。
- **技术架构**　SwiftUI 与 AppKit 负责 macOS 原生界面，Rust 负责业务逻辑与 ACP 运行时，两层通过 UniFFI 连接。

### 当前进度

V1 目前处于 **Phase 0（界面与交互规划）**。这一阶段将使用模拟引擎打磨窗口外框、侧边栏、Focus 单会话和悬浮输入框。Phase 1 将接入 Rust 内核与真实 CLI。

### V1 文档索引

| 文档 | 内容 |
| --- | --- |
| [产品规格](./V1/product-spec.md) | V1 功能范围、用户流程、历史恢复与数据边界 |
| [CLI 输出与界面适配](./V1/output-and-ui.md) | Phase 0 前置调研、事件显示规则与回放样本 |
| [设计系统与交互规范](./V1/design-system-and-ux.md) | 视觉语言、核心界面、动效与无障碍适配 |
| [技术架构](./V1/architecture.md) | Swift 与 Rust 分层、UniFFI 桥接、流式渲染与目录规划 |
| [ACP 兼容性与权限审批](./V1/acp-compatibility.md) | 四个 CLI 的启动命令、握手记录与审批差异 |
| [引擎契约](./V1/engine-contract.md) | 模拟引擎与真实引擎共用的状态、事件和进程生命周期 |
| [实施路线图](./V1/roadmap.md) | Phase 0 至 Phase 4 的目标与交付范围 |
| [验收标准](./V1/acceptance-criteria.md) | 各阶段的测试场景与通过条件 |
