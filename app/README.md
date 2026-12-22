# Sololab · macOS 27 原生前端（`Sololab-Swift`）

本目录是 `Sololab-Swift` 仓库中的 macOS 原生客户端 SwiftPM 工程（Rust 业务内核位于独立的 `Sololab-Rust` 仓库，Phase 0 使用内置 `PreviewMockEngine` 驱动界面交互）。

## 运行、测试与设计系统校验

在仓库根目录（`Sololab-Swift/`）执行：

- **构建并启动应用**：`./scripts/run-app.sh`（或在 Xcode 打开 `app/Package.swift`），脚本生成临时签名的 `app/.build/Sololab.app`。
- **编译与单元测试**：`swift build --package-path app` / `swift test --package-path app`。
- **设计系统生成与校验**（详见根目录 [`DESIGN.md`](../DESIGN.md) 与 [`AGENTS.md`](../AGENTS.md)）：
  - 修改 `DESIGN.md` 后重新生成令牌：`swift scripts/ds-theme.swift`
  - 修改任何 Swift UI 代码后执行静态规范校验：`swift scripts/ds-validate.swift`

## 快捷键与核心交互

- `⌘N` 新建无项目分组会话，`⌃⌘S` 折叠/展开侧栏，`⇧⌘D`（或点击侧栏左下角实验瓶按钮）打开设计系统规范总览（`DesignLab`）。
- 侧栏与主画布交界处支持 `200–360pt` 手动拖拽调宽（双击恢复默认 `240pt`）；右键点击项目文件夹或对话可打开原生浮层菜单（支持切换 8 种 macOS 文件夹主题色及卡片联动染色、置顶、内联重命名、归档等）。
- `Return` 发送，`Shift + Return` 换行。输入框的 `@` 菜单附加示例文件名。切换已有消息对话的 Agent 会自动创建新会话。
- 在 `Sources/EngineBridge/Samples.swift` 编辑样本，在 `Sources/EngineBridge/PreviewMockEngine.swift` 调整模拟回复。Codex 展示代码和工具，Antigravity 展示审批，Grok Build 展示计划，Pi 展示选择题。

当前 Phase 0 预览使用本机 UserDefaults 保存侧栏拖拽顺序和置顶状态。重启时按标识恢复仍存在的项目和会话。临时新增的文件夹、聊天和消息仅保存在进程内存中。预览不连接真实 CLI 或执行本机命令。

## 代码结构

SwiftPM 使用单一可执行目标 `Sololab`（`Sources/`）与测试目标 `SololabTests`（`Tests/SololabTests/`）。`SololabApp.swift` 组装工作台状态和模拟引擎。

- `DesignSystem/`
  - `DesignTokens.generated.swift`：由根目录 `DESIGN.md` 生成的 `DS.Color`、`DS.Typography`、`DS.Radius`、`DS.Space`、`DS.Size`、`DS.Shadow`、`DS.Motion` 令牌。
  - `ComponentMeta.swift` 与 `Components/`：7 个通用基础组件（`ActionButton`、`AgentBadge`、`ContextPill`、`IconButton`、`SearchField`、`SettingRow`、`SidebarRow`）及其配套 `*.meta.swift` 元数据契约。
  - `DesignLab.swift` 与 `KitchenSink/`：设计系统规范总览全景检视页（7 大检视分区）。
- `EngineBridge/`：定义 `CoreEngineClient` 协议，提供 `PreviewMockEngine` 模拟实现与 `Samples` 样本（Phase 1 起对接 `Sololab-Rust` 导出的 UniFFI 绑定）。
- `Store/`：`Conversation` 数据模型（项目分组、文件夹主题色、置顶、无分组会话）与 `WorkbenchStore` 状态管理。
- `Window/`：`Workbench` 窗口骨架、单行顶栏、侧栏拖拽调宽手柄与全局快捷键。
- `Features/`：按 `Sidebar`（含 `SidebarContextMenu`）、`FocusSession`（`ConversationView`、`BlockView`）、`Composer`（`Composer`、`Editor`）和 `AgentRegistry`（`AgentPicker`）组织业务视图。
- `Tests/SololabTests/`：`MockTests` 与 `WorkbenchStoreTests` 单元测试。
