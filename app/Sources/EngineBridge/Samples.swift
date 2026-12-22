import Foundation

@MainActor enum Samples {
    static func store(sidebarDefaults: UserDefaults? = nil) -> WorkbenchStore {
        WorkbenchStore(
            chats: chats(),
            projects: projects(),
            expandedProjects: ["Sololab-Swift", "Sololab-Rust"],
            sidebarDefaults: sidebarDefaults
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
            ], project: "Sololab-Swift", id: UUID(uuidString: "609D581C-746B-461C-B276-388D1AF6B507")!),
            Conversation("审查项目文档", .codex, [
                .prompt("检查启动流程并运行单元测试。", []),
                .activity("doc.text", "读取  App.swift", "92ms", "预览入口已就绪。"),
                .question("运行 swift test", ["允许一次", "拒绝"])
            ], project: "Sololab-Swift", id: UUID(uuidString: "D04EEE19-3610-43FE-92BF-698966E8B023")!),
            Conversation("macOS Native Multi-Agent Workbench", .agy, [
                .prompt("整理侧边栏的交互细节。", []),
                .activity("checklist", "执行计划 · 2 项", "完成", "✓ 文件夹主题色延伸至分组背景\n✓ 右上角新建无项目独立对话"),
                .prose("分组卡片会自动染上该文件夹对应的柔和主题底色；点击空文件夹（如 `Labs`）会展开「暂无对话 · + 新聊天」引导。")
            ], project: "Sololab-Swift", id: UUID(uuidString: "5CAA667F-ED29-4376-A9F8-3E90B8DDE664")!),
            Conversation("Mac Native Performance Evaluation", .agy, [
                .prompt("评估多进程并发流式输出时的帧率稳定性。", []),
                .prose("60/120fps 滚动锚点在连续输出下保持稳定。")
            ], project: "Sololab-Rust", id: UUID(uuidString: "CA1152FB-8182-4096-BB8B-72E7D962C726")!),
            Conversation("窄屏时隐藏左侧导航", .codex, [
                .prompt("支持拖拽调节侧边栏宽度与快捷键折叠。", []),
                .prose("侧边栏现支持在 200pt–360pt 间自由拖拽调节宽度，双击分隔边恢复默认 240pt。")
            ], project: "Sololab-Rust", id: UUID(uuidString: "C3C86B6B-6594-436B-A266-7B7C90E13907")!),
            Conversation("macOS 原生性能与动画表现", .codex, [
                .prompt("校准临界阻尼弹簧参数。", []),
                .prose("展开收起采用零回弹临界阻尼弹簧。")
            ], project: "Sololab-Rust", id: UUID(uuidString: "3596B5AA-48EC-4FFA-A496-5E4A4C93EEB6")!),
            Conversation("Run Project And Open Browser", .agy, [
                .prompt("启动本地站点预览。", []),
                .prose("已在本地端口启动开发服务器。")
            ], project: "qianyu-website", id: UUID(uuidString: "59CA834A-2FAB-4335-8A78-334511C64E5F")!),
            Conversation("为新项目设置设计系统", .codex, [
                .prompt("初始化站点 Token 与排版规范。", []),
                .prose("已完成基础色板与间距网格校准。")
            ], project: "qianyu-website", id: UUID(uuidString: "8A838340-45EA-43EA-923F-0BF96A945F96")!),
            Conversation("跨工作区全局调度草案", .pi, [
                .prompt("整理 Agent OS 顶层空间定位。", []),
                .prose("置顶文件夹和单独置顶的聊天会话都会常驻在顶部分隔线上方。")
            ], project: "Agent OS", id: UUID(uuidString: "46C343E7-4B29-4DE4-8E47-15411AC8BCD2")!),
            Conversation("临时速记：Swift 6 严格并发迁移备忘", .codex, [
                .prompt("记录一下 isolated deinit 的用法。", []),
                .prose("这是一条不归属任何项目文件夹的独立聊天记录；点击右上角新建聊天按钮会直接在此区域新增对话。")
            ], project: nil, id: UUID(uuidString: "55E72826-7B9D-40A0-94ED-D63F12730F33")!)
        ]
    }
}
