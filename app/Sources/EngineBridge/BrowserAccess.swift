import Foundation
import Observation
import SololabCore

/// Only the Rust grant owns access. Never restore authorization from a saved chat.
@Observable @MainActor final class BrowserAccess {
    private(set) var status: BrowserStatus = .available
    private(set) var pending: UUID?
    private weak var store: WorkbenchStore?
    private let engines: [Agent: Engine]
    private var closed = false

    init(store: WorkbenchStore, engines: [Agent: Engine]) {
        self.store = store
        self.engines = engines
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
        if case .releasing = status {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                self?.refresh()
            }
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
        engines[chat.agent]?.revokeBrowser(id: chat.id.uuidString)
        refresh()
    }

    func shutdown() { closed = true }
}
