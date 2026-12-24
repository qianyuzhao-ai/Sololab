import Foundation

@MainActor protocol CoreEngineClient: AnyObject, Sendable {
    var browser: BrowserAccess { get }
    func sync(_ chat: Conversation, checkAccess: Bool) async
    func send(_ chat: Conversation)
    func submitAnswers(_ text: String, in chat: Conversation)
    func enqueue(_ chat: Conversation)
    func interject(_ chat: Conversation)
    func interjectQueued(_ promptID: UUID, in chat: Conversation)
    func sendQueuedNow(_ promptID: UUID, in chat: Conversation)
    func sendNextQueued(in chat: Conversation)
    func stop(_ chat: Conversation)
    func answer(_ choice: String, in chat: Conversation)
    func canSteer(for chat: Conversation) -> Bool
}

extension CoreEngineClient {
    func canSteer(for chat: Conversation) -> Bool { false }
}
