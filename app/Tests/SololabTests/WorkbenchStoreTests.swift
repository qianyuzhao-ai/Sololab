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

    @Test func multiProjectFilesAndCollapseState() {
        let project = WorkspaceProject(
            name: "Alpha",
            branch: "main",
            directoryMissing: true,
            files: [
                .folder("Alpha/Sources", "Sources", children: [
                    .file("Alpha/Sources/Sidebar.swift", "Sidebar.swift", gitBadge: "M"),
                    .file("Alpha/Sources/Editor.swift", "Editor.swift")
                ])
            ]
        )
        let store = WorkbenchStore(chats: [Conversation("初始", .codex, project: "Alpha")], projects: [project])
        #expect(store.expandedFolders.contains("Alpha/Sources"))

        store.query = "sidebar"
        let filtered = store.filteredFiles(in: store.allWorkspaceProjects[0])
        #expect(filtered.count == 1 && filtered[0].children?.count == 1)

        store.toggleProject("Alpha")
        #expect(store.isProjectCollapsed("Alpha"))

        store.newChat(in: "Alpha", agent: .pi)
        #expect(!store.isProjectCollapsed("Alpha") && store.current.agent == .pi)

        store.relocateProject("Alpha")
        #expect(store.allWorkspaceProjects[0].directoryMissing == false)
    }
}
