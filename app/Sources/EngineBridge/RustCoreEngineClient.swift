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
        guard !text.isEmpty, !chat.running, !chat.syncing, !chat.waiting, chat.agent == .agy else { return }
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
        if let error = core.submit(id: id.uuidString, directory: directory, text: text, files: files,
            native: chat.native, cached: chat.native == nil ? [] : chat.blocks.compactMap(\.stored)) {
            chat.blocks.append(.note(error))
            return
        }
        var start = chat.blocks.count
        let prompt = Block.prompt(text, files.map { URL(fileURLWithPath: $0).lastPathComponent })
        chat.pendingInput = (text, files)
        chat.blocks.append(prompt)
        chat.draft = ""
        chat.files = []
        chat.running = true
        chat.syncError = nil
        store?.persist(chat)
        observers[id] = Task { [weak self, weak chat] in
            var checkpoint = Date.distantPast
            var submitted = false
            while !Task.isCancelled, let self, let chat {
                if let view = core.takeUpdate(id: id.uuidString) {
                    let changed = view.native != nil && chat.native == nil || submitted != view.submitted
                    submitted = view.submitted
                    if submitted || !view.running { chat.pendingInput = nil }
                    if let native = view.native { chat.native = native }
                    if let replay = view.replay {
                        chat.blocks = replay.map(Block.init)
                        start = chat.blocks.count
                    }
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
                    if changed || !view.running || Date().timeIntervalSince(checkpoint) >= 1 {
                        store?.persist(chat)
                        checkpoint = Date()
                    }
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

    func history() async throws -> [HistoryEntry] {
        try await Task.detached { [core] in try core.listHistory() }.value
    }

    private func read(_ native: NativeSession, local: [SololabCore.Output]) async throws -> [Block] {
        let output = try await Task.detached { [core] in
            try reconcileHistory(local: local, remote: core.readHistory(native: native))
        }.value
        try Task.checkCancellation()
        return output.map(Block.init)
    }

    func sync(_ chat: Conversation) async {
        guard let native = chat.native, !chat.running, !chat.syncing else { return }
        chat.syncing = true
        defer { chat.syncing = false }
        do {
            let blocks = try await read(native, local: chat.blocks.compactMap(\.stored))
            if chat.blocks != blocks { chat.blocks = blocks }
            chat.syncError = nil
            store?.persist(chat)
        } catch is CancellationError {
        } catch {
            chat.syncError = "同步失败，已保留本地记录。\(error)"
        }
    }

    func openHistory(_ entry: HistoryEntry) async throws {
        guard let store else { return }
        if let chat = store.chats.first(where: { $0.native?.sessionId == entry.native.sessionId }) {
            if let project = chat.project { store.expandedProjects.insert(project) }
            store.query = ""
            store.current = chat
            await sync(chat)
            return
        }
        let blocks = try await read(entry.native, local: [])
        guard !store.chats.contains(where: { $0.native?.sessionId == entry.native.sessionId }) else { return }
        store.importChat(entry, blocks: blocks)
    }

    func shutdown() {
        if let store {
            for chat in store.chats where chat.running || chat === store.current { store.persist(chat) }
        }
        observers.values.forEach { $0.cancel() }
        observers.removeAll()
        decisions.removeAll()
        core.shutdown()
    }
}

extension Block {
    var stored: SololabCore.Output? {
        switch self {
        case let .prompt(text, files): .prompt(text: text, files: files)
        case let .code(language, source): .code(language: language, source: source)
        case let .prose(text): .text(text: text)
        case let .activity(_, title, status, detail): .tool(title: title, status: status, detail: detail)
        case let .note(text): .note(text: text)
        case .question: nil
        }
    }

    init(_ output: SololabCore.Output) {
        switch output {
        case let .prompt(text, files): self = .prompt(text, files)
        case let .code(language, source): self = .code(language, source)
        case let .text(text): self = .prose(text)
        case let .tool(title, status, detail): self = .activity("wrench", title, status, detail)
        case let .note(text): self = .note(text)
        }
    }
}
