import Foundation
import SololabCore

@MainActor protocol CoreEngineClient: AnyObject, Sendable {
    var browser: BrowserAccess { get }
    func loadPiCommands(in chat: Conversation) async
    func resolveModel(_ id: String, for agent: Agent) async throws -> ModelOption
    func sync(_ chat: Conversation, checkAccess: Bool) async
    func refreshPiBranches(in chat: Conversation) async
    func recoverOriginalPiSession(_ chat: Conversation) async
    func confirmPiAttachments(_ confirmation: PiAttachmentConfirmation, in chat: Conversation)
    func send(_ chat: Conversation)
    func submitAnswers(_ text: String, in chat: Conversation)
    func enqueue(_ chat: Conversation)
    func interject(_ chat: Conversation)
    func interjectQueued(_ promptID: UUID, in chat: Conversation)
    func sendQueuedNow(_ promptID: UUID, in chat: Conversation)
    func sendNextQueued(in chat: Conversation)
    func stop(_ chat: Conversation)
    func answer(_ reply: DecisionReply, in chat: Conversation)
    func canSteer(for chat: Conversation) -> Bool
    func cancelSubagent(_ childSessionID: String, in chat: Conversation)
    func rewindAndEdit(fromPromptBlockAt blockIndex: Int, cursorID: String, in chat: Conversation) async -> String?
    func forkSession(
        from chat: Conversation,
        upToBlockCount: Int,
        cursorID: String?,
        prefillDraft: (text: String, files: [String])?
    ) async -> String?
}

extension CoreEngineClient {
    func refreshPiBranches(in chat: Conversation) async {}
    func recoverOriginalPiSession(_ chat: Conversation) async {}
    func loadPiCommands(in chat: Conversation) async {}
    func resolveModel(_ id: String, for agent: Agent) async throws -> ModelOption {
        throw HistoryError.Unavailable(message: "当前连接无法读取模型配置。")
    }
    func confirmPiAttachments(_ confirmation: PiAttachmentConfirmation, in chat: Conversation) {}
    func canSteer(for chat: Conversation) -> Bool { false }
    func cancelSubagent(_ childSessionID: String, in chat: Conversation) {}
    func rewindAndEdit(fromPromptBlockAt blockIndex: Int, cursorID: String, in chat: Conversation) async -> String? {
        "当前连接不支持原地回退。"
    }
    func forkSession(
        from chat: Conversation,
        upToBlockCount: Int,
        cursorID: String?,
        prefillDraft: (text: String, files: [String])?
    ) async -> String? {
        "当前连接不支持会话分叉。"
    }
}
