import Testing
@testable import Sololab

@MainActor struct WorkbenchStoreTests {
    @Test func switchingAgentPreservesExistingChat() {
        let original = Conversation("已有对话", .pi, [.prose("内容")], project: "Example")
        original.draft = "原草稿"
        let store = WorkbenchStore(chats: [original])
        store.query = "example"
        #expect(store.results.first === original)
        store.selectAgent(.grok)
        #expect(store.current !== original)
        #expect(store.current.project == "Example")
        #expect(store.projects == ["Example"])
        #expect(store.query.isEmpty)
        #expect(original.draft == "原草稿" && original.agent == .pi)
        store.query = "grok"
        #expect(store.results.count == 1 && store.results.first === store.current)
    }

    @Test func emptyChatReusesSelectionAndBusyChatStaysBound() {
        let store = WorkbenchStore(chats: [])
        let chat = store.current
        store.selectAgent(.agy)
        #expect(store.current === chat && chat.agent == .agy)
        chat.blocks = [.question("运行", ["拒绝"])]
        store.selectAgent(.codex)
        #expect(store.chats.count == 1 && chat.agent == .agy)
    }
}
