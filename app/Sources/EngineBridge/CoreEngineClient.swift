@MainActor protocol CoreEngineClient {
    func sync(_ chat: Conversation, checkAccess: Bool) async
    func fork(_ chat: Conversation) async
    func send(_ chat: Conversation)
    func stop(_ chat: Conversation)
    func answer(_ choice: String, in chat: Conversation)
}
