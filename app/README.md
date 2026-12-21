# Sololab · macOS 27 前端预览

在仓库根目录执行 `./scripts/run-app.sh`，或在 Xcode 打开 `app/Package.swift` 运行 Sololab。脚本生成临时签名的 `app/.build/Sololab.app`。运行测试使用 `swift test --package-path app`。

- ⌘N 新建会话，⌘K 搜索，⌃⌘S 折叠侧栏，⇧⌘D 打开独立的 Design Lab。
- Return 发送，Shift + Return 换行。输入框的 @ 菜单附加示例文件名。切换已有对话的 Agent 会创建新会话。
- 在 `Sources/Sololab/MockEngine.swift` 编辑样本与回复。Codex 展示代码和工具，Antigravity 展示审批，Grok Build 展示计划，Pi 展示选择题。

所有内容仅保存在当前进程中。此预览不读取项目文件或真实历史，不连接 CLI，不执行命令。
