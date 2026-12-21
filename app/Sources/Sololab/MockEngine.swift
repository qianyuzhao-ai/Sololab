import Foundation
import Observation

enum Agent: String, CaseIterable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"
}

enum Block: Equatable {
    case prompt(String, [String])
    case activity(String, String, String, String)
    case prose(String)
    case code(String, String)
    case question(String, [String])
    case note(String)
}

@Observable @MainActor final class Conversation: Identifiable {
    let id = UUID()
    let project: String
    var title: String
    var agent: Agent
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
    var running = false
    var waiting: Bool {
        if case .question = blocks.last { return true }
        return false
    }

    init(_ title: String, _ agent: Agent, _ blocks: [Block] = [], project: String = "Sololab") {
        self.project = project
        self.title = title
        self.agent = agent
        self.blocks = blocks
    }
}

@MainActor protocol CoreEngineClient {
    func send(_ chat: Conversation)
    func stop(_ chat: Conversation)
    func answer(_ choice: String, in chat: Conversation)
}

@MainActor final class PreviewMockEngine: CoreEngineClient {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func send(_ chat: Conversation) {
        let prompt = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !chat.running, !chat.waiting else { return }
        if chat.blocks.isEmpty { chat.title = String(prompt.prefix(32)) }
        chat.blocks.append(.prompt(prompt, chat.files))
        chat.draft = ""
        chat.files = []
        chat.blocks.append(.activity("sparkle.magnifyingglass", "整理上下文", "0.3s", "仅使用模拟数据，未读取本地文件。"))
        stream("这是 **\(chat.agent.rawValue)** 的模拟回复。\n\n当前可以预览逐字输出、切换会话和中途停止。发送的内容只保留在本次预览中。", in: chat)
    }

    private func stream(_ text: String, in chat: Conversation) {
        chat.running = true
        chat.blocks.append(.prose(""))
        let index = chat.blocks.count - 1
        tasks[chat.id] = Task {
            var buffer = ""
            for character in text {
                do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
                guard !Task.isCancelled else { return }
                buffer.append(character)
                chat.blocks[index] = .prose(buffer)
            }
            chat.running = false
            tasks[chat.id] = nil
        }
    }

    func stop(_ chat: Conversation) {
        guard chat.running || chat.waiting else { return }
        tasks.removeValue(forKey: chat.id)?.cancel()
        if chat.waiting { chat.blocks.removeLast() }
        chat.running = false
        chat.blocks.append(.note("已停止"))
    }

    func answer(_ choice: String, in chat: Conversation) {
        guard case let .question(title, choices) = chat.blocks.last, choices.contains(choice) else { return }
        chat.blocks.removeLast()
        chat.blocks.append(.note("\(title) · \(choice)"))
        if choice != "拒绝" { stream("已选择「\(choice)」。本次为界面演示，没有执行命令。", in: chat) }
    }
}

@MainActor enum Samples {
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
            ]),
            Conversation("整理发布说明", .pi, [
                .prompt("把更新整理成发布说明。", []), .question("选择输出格式", ["表格", "列表"])
            ], project: "Orbit"),
            Conversation("深色主题色板", .codex, [
                .prompt("预览深色主题。", []), .prose("点击侧边栏底部的主题按钮即可切换。")
            ], project: "Orbit")
        ]
    }
}
