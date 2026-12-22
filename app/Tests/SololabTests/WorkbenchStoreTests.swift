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
        #expect(store.current.model == Agent.grok.defaultModel)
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
        #expect(store.current === chat && chat.agent == .agy && chat.model == Agent.agy.defaultModel)
        chat.blocks = [.question("运行", ["拒绝"])]
        store.selectAgent(.codex)
        #expect(store.chats.count == 1 && chat.agent == .agy)
    }

    @Test func pinnedFoldersAndPinnedChatTabs() {
        let project = WorkspaceProject(name: "Sololab-Swift", folderTint: .neutral, directoryMissing: true)
        let first = Conversation("第一条会话", .agy, project: "Sololab-Swift")
        let second = Conversation("第二条会话", .codex, project: "Sololab-Swift")
        let store = WorkbenchStore(chats: [first, second], projects: [project])

        #expect(store.pinnedProjects.isEmpty)
        store.toggleProjectPin("Sololab-Swift")
        #expect(store.pinnedProjects.count == 1)

        store.togglePin(second)
        #expect(store.pinnedChats.count == 1 && store.pinnedChats.first === second)
        #expect(store.folderSessions(in: "Sololab-Swift").count == 1)

        store.togglePin(second)
        #expect(store.pinnedChats.isEmpty && store.folderSessions(in: "Sololab-Swift").count == 2)

        store.archiveChat(first)
        #expect(store.chats.count == 1)

        store.relocateProject("Sololab-Swift")
        #expect(store.allWorkspaceProjects[0].directoryMissing == false)
    }
}
