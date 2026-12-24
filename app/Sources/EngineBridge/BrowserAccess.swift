import Foundation
import Observation
import SololabCore

enum BrowserTurnReport: Equatable {
    case noRecord
    case reported
    case failed(BrowserFailure)

    var failure: BrowserFailure? {
        if case let .failed(reason) = self { return reason }
        return nil
    }

    static func inspect(_ blocks: [Block]) -> Self {
        // Prefer a typed cause from the latest call. A few adapters only mention
        // file access in the subsequent reply. Never consult an older turn.
        var denied = false
        for block in blocks.reversed() {
            switch block {
            case .prompt:
                return .noRecord
            case let .prose(text) where text.contains("DevToolsActivePort"):
                denied = denied || text.contains("EPERM") || text.contains("EACCES") || text.contains("blocked reading")
            case let .tool(tool) where tool.isBrowserOperation:
                if tool.status == .completed { return .reported }
                guard tool.status == .failed else { return .failed(.interrupted) }
                if let cause = tool.browserFailure { return .failed(cause) }
                return .failed(denied ? .fileAccess : .operation)
            default:
                continue
            }
        }
        return .noRecord
    }
}

/// Only the Rust grant owns access. Never restore authorization from a saved chat.
@Observable @MainActor final class BrowserAccess {
    private(set) var status: BrowserStatus = .available
    private(set) var pending: UUID?
    private weak var store: WorkbenchStore?
    private var engines: [Agent: Engine]
    private var closed = false
    @ObservationIgnored private var releasePoll: Task<Void, Never>?

    init(store: WorkbenchStore, engines: [Agent: Engine]) {
        self.store = store
        self.engines = engines
        refresh()
    }

    func updateEngine(_ engine: Engine, for agent: Agent) {
        engines[agent] = engine
        refresh()
    }

    func supports(_ agent: Agent) -> Bool {
        (agent == .agy || agent == .codex) && engines[agent] != nil
    }

    func owns(_ chat: Conversation) -> Bool {
        guard case let .authorized(id, provider) = status else { return false }
        return id == chat.id.uuidString && provider == chat.agent.provider
    }

    var ownerName: String? {
        guard case let .authorized(id, provider) = status else { return nil }
        let title = store?.chats.first { $0.id.uuidString == id }?.title ?? "其他会话"
        return "\(Agent(provider: provider).rawValue) · \(title)"
    }

    func refresh() {
        status = engines.values.first?.browserStatus() ?? .available
        guard !closed, case .releasing = status else {
            releasePoll?.cancel()
            releasePoll = nil
            return
        }
        guard releasePoll == nil else { return }
        releasePoll = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.releasePoll = nil
            self?.refresh()
        }
    }

    func authorize(_ chat: Conversation) async -> String? {
        let agent = chat.agent
        guard !closed, supports(agent), let core = engines[agent] else { return "当前 Agent 不支持 Chrome。" }
        guard pending == nil, !chat.running, !chat.waiting, !chat.syncing, !chat.isComposerLocked else {
            return "请等待当前操作结束后再授权。"
        }
        pending = chat.id
        chat.requestingBrowser = true
        defer {
            chat.requestingBrowser = false
            pending = nil
            refresh()
        }
        let id = chat.id.uuidString
        let error = await Task.detached(priority: .userInitiated) { core.authorizeBrowser(id: id) }.value
        guard error == nil else { return error }
        guard !closed, chat.agent == agent, store?.chats.contains(where: { $0 === chat }) == true else {
            core.revokeBrowser(id: id)
            return "会话已变更，已撤销 Chrome 授权。"
        }
        return nil
    }

    func revoke(_ chat: Conversation) {
        chat.browserReport = nil
        chat.browserBlankPageWarning = false
        engines[chat.agent]?.revokeBrowser(id: chat.id.uuidString)
        refresh()
    }

    func shutdown() {
        closed = true
        releasePoll?.cancel()
        releasePoll = nil
    }
}
