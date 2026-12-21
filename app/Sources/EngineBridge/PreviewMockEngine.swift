import Foundation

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
