# Sololab · macOS 27 前端预览

在仓库根目录执行 `./scripts/run-app.sh`，或在 Xcode 打开 `app/Package.swift` 运行 Sololab。脚本生成临时签名的 `app/.build/Sololab.app`。运行测试使用 `swift test --package-path app`。

- ⌘N 新建会话，⌘K 搜索，⌃⌘S 折叠侧栏，⇧⌘D 打开独立的 Design Lab。
- Return 发送，Shift + Return 换行。输入框的 @ 菜单附加示例文件名。切换已有对话的 Agent 会创建新会话。
- 在 `Sources/EngineBridge/Samples.swift` 编辑样本，在 `Sources/EngineBridge/PreviewMockEngine.swift` 调整模拟回复。Codex 展示代码和工具，Antigravity 展示审批，Grok Build 展示计划，Pi 展示选择题。

所有内容仅保存在当前进程中。此预览不读取项目文件或真实历史，不连接 CLI，不执行命令。

## 代码结构

SwiftPM 使用单一可执行目标，源码根目录为 `Sources/`。`SololabApp.swift` 组装工作台状态和模拟引擎。

- `DesignSystem/` 管理主题、通用控件和 Design Lab。
- `EngineBridge/` 定义引擎协议，提供 Mock 实现和样本。
- `Store/` 保存会话与工作台状态，处理检索和会话选择。
- `Window/` 负责窗口布局、标题栏与快捷键。
- `Features/` 按 Sidebar、FocusSession、Composer、CommandPalette 和 AgentRegistry 分组。目前后两项只提供会话搜索框和 Agent 选择器。
