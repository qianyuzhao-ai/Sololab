# Sololab 文档中心

**Sololab** 是面向 macOS 开发者的原生多 Agent 工作台。项目文档按版本归档。

## V1 版本规划

[V1 文档](./V1/) 覆盖从界面原型到发布的五个阶段（Phase 0 至 Phase 4）。

- **接入范围**　V1 计划通过 ACP 接入四个 CLI，包括 Google Antigravity（反重力）、Codex、Grok Build 和 Pi。
- **本地 CLI 历史**　V1 计划支持查看四个 CLI 在终端中已有的对话，并从 Sololab 续接原会话。无法续接时保留可读取的历史。
- **界面与交互**　参考 Dia、Arc 和 Craft，采用内嵌圆角画布、可折叠染色分组侧边栏和悬浮输入框。
- **技术架构与双仓库组织**　采用前后端物理拆分的双仓库结构：**`Sololab-Swift`**（当前仓库）负责 SwiftUI + AppKit 原生界面与 Agent 友好设计系统；**`Sololab-Rust`** 独立仓库负责业务逻辑、持久化与 ACP 运行时，两仓通过 UniFFI（`SololabCore.xcframework`）桥接。

### 当前进度

V1 目前处于 **Phase 0（原生前端与设计系统打磨）**。`Sololab-Swift` 已落地完整的 macOS 原生设计系统工具链（`DESIGN.md` → 代码生成 + 静态门禁校验 + 规范总览 Kitchen Sink）及工作台核心界面（侧边栏、Focus 会话流、悬浮输入框与模拟引擎）。Phase 1 将对接 `Sololab-Rust` 内核与真实 CLI。

### 当前仓库导览（`Sololab-Swift`）

| 入口 | 说明 |
| --- | --- |
| [DESIGN.md](../DESIGN.md) | 设计系统唯一事实源（AppKit 动态语义色、排版、圆角、间距、阴影与弹簧令牌） |
| [AGENTS.md](../AGENTS.md) | Agent 编码与 UI 改动强制规范（组件契约与提交前校验命令） |
| [app/README.md](../app/README.md) | macOS SwiftPM 工程运行方式、快捷键、设计系统命令与源码目录说明 |
| `scripts/` | 本地启动脚本（`run-app.sh`）、令牌生成器（`ds-theme.swift`）与设计系统静态校验器（`ds-validate.swift`） |

### V1 文档索引

| 文档 | 内容 |
| --- | --- |
| [产品规格](./V1/product-spec.md) | V1 功能范围、用户流程、历史恢复与数据边界 |
| [CLI 输出与界面适配](./V1/output-and-ui.md) | Phase 0 前置调研、事件显示规则与回放样本 |
| [设计系统与交互规范](./V1/design-system-and-ux.md) | 视觉语言、核心界面、动效与无障碍适配 |
| [技术架构](./V1/architecture.md) | Swift 与 Rust 分层、UniFFI 桥接、双仓库拓扑与工程目录结构 |
| [ACP 兼容性与权限审批](./V1/acp-compatibility.md) | 四个 CLI 的启动命令、握手记录与审批差异 |
| [引擎契约](./V1/engine-contract.md) | 模拟引擎与真实引擎共用的状态、事件和进程生命周期 |
| [实施路线图](./V1/roadmap.md) | Phase 0 至 Phase 4 的目标与交付范围 |
| [验收标准](./V1/acceptance-criteria.md) | 各阶段的测试场景与通过条件 |
