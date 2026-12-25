# Sololab 文档中心

**所有 CLI 连接只允许使用 ACP（Agent Client Protocol）。** 这一约束覆盖现有和后续接入的 CLI。详见[连接规则与能力缺失时的处理](V1/acp-compatibility.md#连接规则)。

**Sololab** 是面向 macOS 开发者的原生多 Agent 工作台。项目文档按版本归档。

## 设计系统

下载或在本地打开 [设计系统可视化](design-system.html)，可离线查看语义令牌、组件和动效。修改 [DESIGN.md](../DESIGN.md) 后，在仓库根目录运行 `swift scripts/ds-theme.swift` 同步 Swift 和 HTML 令牌，运行 `swift scripts/ds-theme.swift --check` 检查一致性。组件示例需随 SwiftUI 实现手动维护。

## V1 版本规划

[V1 文档](./V1/) 覆盖从界面原型到发布的五个阶段（Phase 0 至 Phase 4）。

- **接入范围**　V1 计划通过 ACP 接入四个 CLI，包括 Google Antigravity（反重力）、Codex、Grok Build 和 Pi。
- **本地 CLI 历史**　V1 计划支持查看四个 CLI 在终端中已有的对话，并从 Sololab 续接原会话。无法续接时保留可读取的历史。
- **界面与交互**　参考 Dia、Arc 和 Craft，采用内嵌圆角画布、可折叠染色分组侧边栏和悬浮输入框。
- **单仓开发**　`app/` 放 SwiftUI 与 AppKit 客户端，`core/` 放 Rust 内核。应用构建先生成 Rust 静态库和绑定，协议样本与验收标准随代码一起维护。

### 当前进度

主应用当前版本为 [`0.2.3`](../CHANGELOG.md)，通过 UniFFI 静态链接同仓 Rust 内核，接入 Antigravity、Codex、Grok Build 和 Pi 四套 ACP 入口。应用支持本地 SQLite 持久化、CLI 历史同步与原 ID 续接、Chrome DevTools MCP 会话级浏览器授权、顶部语音输入、原生多屏截图矢量标注与视觉翻译、会话摘要与后台进程监管，以及 `480×460` 原生分屏自适应布局。首次运行请先执行 `./scripts/build-core.sh`，详见[客户端说明](../app/README.md)。

---

## V2 版本规划（细节打磨与主力 CLI 深度适配）

[V2 文档](./V2/) 在 V1 基础框架完成的基础上，聚焦于**逐项打磨工程与交互细节、彻底摆脱原型感**，首先完成对 Codex、Google Antigravity（反重力）和 Pi 三大主力 CLI 的深度适配与体验闭环：

- **零冷启动热驻留与按需用量策略**　活跃会话采用热连接驻留与空闲自动释放锁，结合无锁历史回放消除连续追问卡顿与终端锁冲突；保留 Codex、反重力与 Pi 现有的本地历史记录归一化计数同步，并与 ACP 实时单轮用量、上下文水位和额度链路协同。
- **全量配置、精细化审批与无损插话**　按各 CLI 协议能力完整透出模型家族、思考强度、速度档位、权限模式与斜杠命令参数提示；明确区分审批授权的作用域与同工具多步进度，并在支持 `_session/steering` 的连接上实现运行中无损插话。
- **生态特性与原生阅读画布融合**　深度适配 Codex 的代码审查、子 Agent 与会话回退/分叉，反重力的目录软链接对齐、`/grill-me` 问卷、GFM Alerts / Carousel 与工作区安全 `file://` 行号跳转，以及 Pi 的启动环境收纳、内嵌上下文与扩展生态边界。
- **原生右侧多标签固定工作台与目录协同**　激活顶栏右侧栏入口（`⌥⌘I`），以纯内嵌固定分栏承载多标签编码工作台（点 `+` 与关空标签共用浏览器式起始页，同一排标签栏自由并列打开 Markdown/源码文件预览、`± 变更对比` 与 `☰ 会话大纲`，右侧内嵌可折叠的 `.gitignore` 懒加载项目目录树与只读 Git 状态微点，支持选行直接 `@` 引用至左侧输入框）。

### V2 文档索引

| 文档 | 内容 |
| --- | --- |
| [Codex 深度适配计划书](./V2/codex-adaptation.md) | `_session/read` 无锁预览、热连接驻留、Speed 与 Permission Profiles、精细化审批、`_session/steering`、子 Agent 与 `rewind/fork` 规划 |
| [Google Antigravity（反重力）深度适配计划书](./V2/antigravity-adaptation.md) | 目录软链接对齐、热连接驻留与权限无缝切换、Neon/Carbon/Orchestrator 模型分组、同工具分步审批、`/grill-me` 问卷及 GFM Alerts / Carousel / `file://` 渲染规划 |
| [Pi 深度适配计划书](./V2/pi-adaptation.md) | 本地历史同步保留与热驻留 `/session` 低开销统计、启动提速与 Startup Info 收纳、API 多模型可搜索 Popover 与按需思考探测、`embeddedContext` 与 `_session/steering`、TypeScript 扩展生态兼容与漂移防护规划 |
| [右侧多标签固定工作台方案](./V2/right-sidebar.md) | 四档纯内嵌窗口自适应（零浮动遮罩抽屉，兼容 `480×460`）、浏览器式起始页与多标签流转（Markdown 富文本/源码预览、`± 变更对比`、`☰ 会话大纲`）、内嵌可折叠项目目录树（语义图标与只读 Git 状态点）及按需 `FSEvents` 刷新方案 |
| [内置浏览器与浏览器能力重构方案](./V2/built-in-browser.md) | 参考 Antigravity 桌面端，重构浏览器入口、会话授权、页面执行与任务记录，覆盖并排浏览、实时观察、登录接管和现有 Chrome 能力迁移 |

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
