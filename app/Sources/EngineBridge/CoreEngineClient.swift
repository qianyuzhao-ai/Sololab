@MainActor protocol CoreEngineClient {
    func send(_ chat: Conversation)
    func stop(_ chat: Conversation)
    func answer(_ choice: String, in chat: Conversation)
}
