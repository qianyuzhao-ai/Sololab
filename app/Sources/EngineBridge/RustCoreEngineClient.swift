import Foundation
import SololabCore

/// Adapts native editor state to the Rust engine. Only the active turn is refreshed.
@MainActor final class RustCoreEngineClient: CoreEngineClient {
    private let core: Engine
    private weak var store: WorkbenchStore?
    private var observers: [UUID: Task<Void, Never>] = [:]
    private var decisions: [UUID: UInt64] = [:]

    init(store: WorkbenchStore, executable: URL? = nil) {
        self.store = store
        core = Engine(executable: executable?.path)
        store.onRemoveChat = { [weak self] id in
            self?.observers.removeValue(forKey: id)?.cancel()
            self?.decisions[id] = nil
            self?.core.close(id: id.uuidString)
        }
    }

    func send(_ chat: Conversation) {
        let text = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.running, !chat.waiting, chat.agent == .agy else { return }
        var directory: String?
        if let project = chat.project {
            guard let folder = store?.workspaceProjects.first(where: { $0.name == project }) else {
                chat.blocks.append(.note("找不到项目目录，请重新选择。"))
                return
            }
            directory = (folder.path as NSString).expandingTildeInPath
        }
        let id = chat.id
        let files = chat.files
        if let error = core.submit(id: id.uuidString, directory: directory, text: text, files: files) {
            chat.blocks.append(.note(error))
            return
        }
        let start = chat.blocks.count
        let prompt = Block.prompt(text, files.map { URL(fileURLWithPath: $0).lastPathComponent })
        chat.blocks.append(prompt)
        chat.draft = ""
        chat.files = []
        chat.running = true
        observers[id] = Task { [weak self, weak chat] in
            while !Task.isCancelled, let self, let chat {
                if let view = core.takeUpdate(id: id.uuidString) {
                    if let model = view.model { chat.model = model }
                    var blocks = view.blocks.map(Block.init)
                    if view.running || view.submitted || !chat.draft.isEmpty || !chat.files.isEmpty {
                        blocks.insert(prompt, at: 0)
                    } else {
                        chat.draft = text
                        chat.files = files
                    }
                    if view.submitted && chat.title == "新聊天" { chat.title = String(text.prefix(32)) }
                    decisions[id] = view.decision?.token
                    if let decision = view.decision {
                        blocks.append(.question(decision.title, decision.choices))
                    }
                    chat.blocks.replaceSubrange(start..., with: blocks)
                    chat.running = view.running
                    if !view.running {
                        observers[id] = nil
                        return
                    }
                }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    func stop(_ chat: Conversation) {
        if chat.running { core.cancel(id: chat.id.uuidString) }
    }

    func answer(_ choice: String, in chat: Conversation) {
        guard let token = decisions[chat.id] else { return }
        core.answer(id: chat.id.uuidString, token: token, choice: choice)
    }

    func shutdown() {
        observers.values.forEach { $0.cancel() }
        observers.removeAll()
        decisions.removeAll()
        core.shutdown()
    }
}

private extension Block {
    init(_ output: SololabCore.Output) {
        switch output {
        case let .text(text): self = .prose(text)
        case let .tool(title, status, detail): self = .activity("wrench", title, status, detail)
        case let .note(text): self = .note(text)
        }
    }
}
