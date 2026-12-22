@MainActor enum Samples {
    static func store() -> WorkbenchStore {
        WorkbenchStore(chats: chats(), projects: projects())
    }

    static func projects() -> [WorkspaceProject] {
        [
            WorkspaceProject(
                name: "Sololab",
                branch: "main",
                path: "~/Developer/Sololab-Swift",
                files: [
                    .file("Sololab/DESIGN.md", "DESIGN.md", icon: "doc.richtext", gitBadge: "M"),
                    .folder("Sololab/Sources", "Sources", children: [
                        .folder("Sololab/Sources/DesignSystem", "DesignSystem", children: [
                            .file("Sololab/Sources/DesignSystem/DesignTokens.generated.swift", "DesignTokens.generated.swift"),
                            .file("Sololab/Sources/DesignSystem/Components/SidebarRow.swift", "SidebarRow.swift", gitBadge: "+96 −0")
                        ]),
                        .folder("Sololab/Sources/Features", "Features", children: [
                            .file("Sololab/Sources/Features/Sidebar/Sidebar.swift", "Sidebar.swift", gitBadge: "+74 −18"),
                            .file("Sololab/Sources/Features/FocusSession/ConversationView.swift", "ConversationView.swift", gitBadge: "+12 −4"),
                            .file("Sololab/Sources/Features/Composer/Composer.swift", "Composer.swift")
                        ]),
                        .file("Sololab/Sources/SololabApp.swift", "SololabApp.swift")
                    ]),
                    .file("Sololab/Package.swift", "Package.swift", icon: "shippingbox")
                ]
            ),
            WorkspaceProject(
                name: "Orbit",
                branch: "feat/acp-session",
                path: "~/Developer/Orbit",
                files: [
                    .folder("Orbit/Sources", "Sources", children: [
                        .file("Orbit/Sources/Session Transport.swift", "SessionTransport.swift", gitBadge: "+28 −7"),
                        .file("Orbit/Sources/ReleaseNotes.md", "ReleaseNotes.md", icon: "doc.text", gitBadge: "U")
                    ]),
                    .file("Orbit/README.md", "README.md", icon: "doc.text")
                ]
            )
        ]
    }

    static func chats() -> [Conversation] {
        [
            Conversation("优化流式消息渲染", .codex, [
                .prompt("长对话里每次收到新内容都会触发整页刷新，能只更新正在输出的部分吗？", ["MessageView.swift"]),
                .activity("brain", "思考过程", "2.4s", "检查消息的标识和视图依赖，定位重复布局的来源。"),
                .activity("doc.text", "读取  MessageView.swift", "128ms", "消息列表中的每一行都依赖同一份完整文本。"),
                .activity("square.and.pencil", "编辑  MessageView.swift", "+12  −5", "−  let message: String\n+  let message: Message\n+  // 每行独立观察文本变化"),
                .prose("可以。把每条消息拆成**独立的可观察对象**，让列表只关心消息的顺序。收到新片段时，直接追加到最后一条消息。"),
                .code("Swift", """
                @Observable
                final class Message: Identifiable {
                    let id = UUID()
                    var text = ""
                }
                """),
                .prose("在消息行里读取 `message.text`，已经完成的段落就能保持稳定。即使连续输出，前面的代码块也不需要重新排版。")
            ]),
            Conversation("检查启动流程", .agy, [
                .prompt("检查启动流程并运行单元测试。", []),
                .activity("doc.text", "读取  App.swift", "92ms", "预览入口已就绪。"),
                .question("运行 swift test", ["允许一次", "拒绝"])
            ]),
            Conversation("侧边栏交互方案", .grok, [
                .prompt("整理侧边栏的交互细节。", []),
                .activity("checklist", "执行计划 · 2 项", "完成", "✓ 检查折叠状态\n✓ 验证键盘导航"),
                .prose("侧边栏收起后保留展开入口，按 **⌘K** 可以直接搜索会话。")
            ], origin: .cliHistory),
            Conversation("整理发布说明", .pi, [
                .prompt("把更新整理成发布说明。", []), .question("选择输出格式", ["表格", "列表"])
            ], project: "Orbit"),
            Conversation("深色主题色板", .codex, [
                .prompt("预览深色主题。", []), .prose("点击侧边栏底部的主题按钮即可切换。")
            ], project: "Orbit")
        ]
    }
}
