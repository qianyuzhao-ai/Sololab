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

    @Test func folderColorsContextMenuActionsAndRenaming() {
        let project = WorkspaceProject(name: "Sololab-Swift", folderTint: .gray, directoryMissing: true)
        let first = Conversation("第一条会话", .agy, project: "Sololab-Swift")
        let second = Conversation("第二条会话", .codex, project: "Sololab-Swift")
        let other = Conversation("其他项目会话", .pi, project: "Orbit")
        let store = WorkbenchStore(chats: [first, second, other], projects: [project, WorkspaceProject(name: "Orbit")])

        // 1. Switch folder color across macOS system tints
        store.setProjectTint("Sololab-Swift", tint: .blue)
        #expect(store.allWorkspaceProjects.first { $0.name == "Sololab-Swift" }?.folderTint == .blue)

        // 2. Pin folder & pin chat
        store.toggleProjectPin("Sololab-Swift")
        #expect(store.pinnedProjects.count == 1)
        store.togglePin(second)
        #expect(store.pinnedChats.count == 1 && store.folderSessions(in: "Sololab-Swift").count == 1)

        // 3. Rename folder & verify child chats follow
        store.beginRenamingProject("Sololab-Swift")
        store.renamingProjectDraft = "Sololab-macOS"
        store.commitRenamingProject()
        #expect(first.project == "Sololab-macOS" && second.project == "Sololab-macOS")
        #expect(store.isProjectExpanded("Sololab-macOS"))

        // 4. Rename chat
        store.beginRenamingChat(first)
        store.renamingChatDraft = "重命名后的会话"
        store.commitRenamingChat()
        #expect(first.title == "重命名后的会话")

        // 5. Archive all chats in folder & remove project
        store.archiveAllChats(in: "Sololab-macOS")
        #expect(store.allSessionsCount(in: "Sololab-macOS") == 0)
        store.removeProject("Sololab-macOS")
        #expect(!store.projects.contains("Sololab-macOS"))
    }
}
