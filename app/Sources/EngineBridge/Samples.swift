import Foundation

@MainActor enum Samples {
    static func store() -> WorkbenchStore {
        WorkbenchStore(
            chats: chats(),
            projects: projects(),
            expandedProjects: ["Sololab-Swift"]
        )
    }

    static func projects() -> [WorkspaceProject] {
        [
            WorkspaceProject(name: "Agent OS", folderTint: .green, isPinned: true),
            WorkspaceProject(name: "Labs", folderTint: .purple),
            WorkspaceProject(
                name: "Sololab-Swift",
                folderTint: .gray,
                path: FileManager.default.currentDirectoryPath
            ),
            WorkspaceProject(name: "Sololab-Rust", folderTint: .orange),
            WorkspaceProject(name: "qianyu-website", folderTint: .gray),
            WorkspaceProject(name: "一缺抱憾亭", folderTint: .gray)
        ]
    }

    static func chats() -> [Conversation] {
        [
            Conversation("Swift macOS Design System Setup", .agy, [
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
            ], project: "Sololab-Swift"),
            Conversation("审查项目文档", .codex, [
                .prompt("检查启动流程并运行单元测试。", []),
                .activity("doc.text", "读取  App.swift", "92ms", "预览入口已就绪。"),
                .question("运行 swift test", ["允许一次", "拒绝"])
            ], project: "Sololab-Swift"),
            Conversation("macOS Native Multi-Agent Workbench", .agy, [
                .prompt("整理侧边栏的交互细节。", []),
                .activity("checklist", "执行计划 · 2 项", "完成", "✓ 检查项目文件夹卡片收折\n✓ 验证右键切换 macOS 八色主题与菜单"),
                .prose("右键任意项目文件夹即可实时切换 macOS 系统主题色、置顶、重命名、在 Finder 中显示或归档。")
            ], project: "Sololab-Swift"),
            Conversation("Run Project And Open Browser", .agy, [
                .prompt("启动本地站点预览。", []),
                .prose("已在本地端口启动开发服务器。")
            ], project: "qianyu-website"),
            Conversation("为新项目设置设计系统", .codex, [
                .prompt("初始化站点 Token 与排版规范。", []),
                .prose("已完成基础色板与间距网格校准。")
            ], project: "qianyu-website"),
            Conversation("跨工作区全局调度草案", .pi, [
                .prompt("整理 Agent OS 顶层空间定位。", []),
                .prose("置顶文件夹和单独置顶的聊天会话都会常驻在顶部分隔线上方。")
            ], project: "Agent OS"),
            Conversation("ACP JSON-RPC 传输层基准测试", .grok, [
                .prompt("压测 Rust core 吞吐性能。", []),
                .prose("流式分帧延迟稳定在亚毫秒级。")
            ], project: "Sololab-Rust")
        ]
    }
}
