# Sololab · macOS 27 原生前端（`Sololab-Swift`）

当前主窗口通过 ACP v1 连接本机 Antigravity CLI。请先在终端确认 `agy acp --help` 可用，并用 `agy login` 完成登录。启动时查找 PATH、`~/.local/bin`、`/opt/homebrew/bin` 和 `/usr/local/bin`。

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
- `Return` 发送，`Shift + Return` 换行。`@` 可选择总计不超过 256 KiB 的 UTF-8 文本，发送时会将文件路径和内容一起交给 CLI。
- 左下角添加真实目录。在文件夹里新建会话时，CLI 的工作目录为所选路径。无项目会话使用独立临时目录。工作目录不限制 CLI 的文件访问范围。
- 每个会话首次发送时启动独立的 `agy acp` 进程，多轮对话复用 sessionId。CLI 可能按本机规则执行命令或修改文件。只有 CLI 发出的审批请求才会显示选项，Sololab 不自动批准。停止会发送 `session/cancel`，超时后关闭进程。
- 项目路径、显示名称、颜色、排序和置顶信息保存在本机 UserDefaults。聊天和消息仍为进程内状态，未接入 CLI 历史恢复。侧栏归档和删除仅影响当前应用中的会话，不删除 CLI 管理的记录。
- `swift test --package-path app` 默认离线。运行 `SOLOLAB_LIVE_AGY=1 swift test --package-path app --filter liveAntigravity` 可在独立临时目录验证双轮对话，会使用当前登录账号的模型额度。

## 代码结构

SwiftPM 使用单一可执行目标 `Sololab`（`Sources/`）与测试目标 `SololabTests`（`Tests/SololabTests/`）。`SololabApp.swift` 组装工作台状态和 Antigravity 引擎。

- `DesignSystem/`
  - `DesignTokens.generated.swift`：由根目录 `DESIGN.md` 生成的 `DS.Color`、`DS.Typography`、`DS.Radius`、`DS.Space`、`DS.Size`、`DS.Shadow`、`DS.Motion` 令牌。
  - `ComponentMeta.swift` 与 `Components/`：7 个通用基础组件（`ActionButton`、`AgentBadge`、`ContextPill`、`IconButton`、`SearchField`、`SettingRow`、`SidebarRow`）及其配套 `*.meta.swift` 元数据契约。
  - `DesignLab.swift` 与 `KitchenSink/`：设计系统规范总览全景检视页（7 大检视分区）。
- `EngineBridge/`：定义 `CoreEngineClient` 协议，当前由 Swift 的 `AntigravityEngine` 管理会话，`AntigravitySession` 处理 ACP 帧，`ACPProcess` 管理子进程和标准输入输出。Rust UniFFI 桥尚未接入。
- `Store/`：`Conversation` 数据模型（项目分组、文件夹主题色、置顶、无分组会话）与 `WorkbenchStore` 状态管理。
- `Window/`：`Workbench` 窗口骨架、单行顶栏、侧栏拖拽调宽手柄与全局快捷键。
- `Features/`：按 `Sidebar`（含 `SidebarContextMenu`）、`FocusSession`（`ConversationView`、`BlockView`）、`Composer`（`Composer`、`Editor`）和 `AgentRegistry`（`AgentPicker`）组织业务视图。
- `Tests/SololabTests/`：`AntigravityTests` 与 `WorkbenchStoreTests` 单元测试。
