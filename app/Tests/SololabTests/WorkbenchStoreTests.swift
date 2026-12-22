import Foundation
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

    @Test func sidebarMixesFoldersAndStandaloneChats() {
        let note = Conversation("速记", .codex, project: nil)
        let store = WorkbenchStore(chats: [
            Conversation("一", .agy, project: "A"), note,
            Conversation("二", .agy, project: "A"),
            Conversation("三", .agy, project: "B")
        ], projects: ["Empty", "A", "B"].map { WorkspaceProject(name: $0) })

        let initial: [WorkbenchStore.SidebarItem.ID] = [.folder("A"), .chat(note.id), .folder("B"), .folder("Empty")]
        #expect(store.sidebarItems.regular.map(\.id) == initial)
        store.togglePin(note)
        store.toggleProjectPin("B")
        #expect(store.sidebarItems.pinned.map(\.id) == [.chat(note.id), .folder("B")])
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("A"), .folder("Empty")])
        store.togglePin(note)
        store.toggleProjectPin("B")
        #expect(store.sidebarItems.regular.map(\.id) == initial)

        store.newUngroupedChat()
        let created = store.current
        #expect(store.sidebarItems.regular.first?.id == .chat(created.id))
        store.newChat(in: "B")
        #expect(store.sidebarItems.regular.map(\.id) == [
            .folder("B"), .chat(created.id), .folder("A"), .chat(note.id), .folder("Empty")
        ])
    }

    @Test func manualSidebarOrderKeepsFolderContentsAndSurvivesEdits() {
        let child = Conversation("已有对话", .agy, project: "A")
        let note = Conversation("速记", .codex, project: nil)
        let store = WorkbenchStore(chats: [child, note], projects: [
            WorkspaceProject(name: "A"), WorkspaceProject(name: "Empty")
        ])
        let chat = WorkbenchStore.SidebarItem.ID.chat(note.id)
        store.moveSidebarItems([chat], before: .folder("A"))
        #expect(store.sidebarItems.regular.map(\.id) == [chat, .folder("A"), .folder("Empty")])
        store.moveSidebarItems([.folder("Empty")], before: chat)
        store.moveSidebarItems([chat], before: nil)
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("Empty"), .folder("A"), chat])
        #expect(store.current === child && note.project == nil && store.isProjectExpanded("A"))

        store.beginRenamingProject("A")
        store.renamingProjectDraft = "B"
        store.commitRenamingProject()
        store.newChat(in: "B")
        #expect(store.folderSessions(in: "B").last === child)
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("Empty"), .folder("B"), chat])
        store.newUngroupedChat()
        let newest = WorkbenchStore.SidebarItem.ID.chat(store.current.id)
        #expect(store.sidebarItems.regular.map(\.id) == [newest, .folder("Empty"), .folder("B"), chat])
        store.archiveChat(note)
        #expect(store.sidebarItems.regular.map(\.id) == [newest, .folder("Empty"), .folder("B")])
    }

    private let noteID = UUID()
    private let childID = UUID()

    private func fixture(sidebarDefaults: UserDefaults? = nil) -> WorkbenchStore {
        WorkbenchStore(chats: [
            Conversation("A", .agy, project: "Sololab-Swift", id: childID),
            Conversation("B", .agy, project: nil, id: noteID)
        ], projects: [
            WorkspaceProject(name: "Agent OS", isPinned: true),
            WorkspaceProject(name: "Sololab-Swift"), WorkspaceProject(name: "Sololab-Rust"),
            WorkspaceProject(name: "Labs")
        ], sidebarDefaults: sidebarDefaults)
    }

    @Test func sidebarLayoutSurvivesRelaunch() throws {
        let suite = "SololabTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = fixture(sidebarDefaults: defaults)
        let note = try #require(store.chats.first { $0.project == nil })
        let child = try #require(store.chats.first { $0.project == "Sololab-Swift" })
        store.moveSidebarItems([.chat(note.id)], before: .folder("Sololab-Swift"))
        store.togglePin(child)
        store.moveSidebarItems([.chat(child.id)], before: .folder("Agent OS"))
        let expected = store.sidebarItems

        let restored = fixture(sidebarDefaults: UserDefaults(suiteName: suite))
        #expect(restored.sidebarItems.pinned.map(\.id) == expected.pinned.map(\.id))
        #expect(restored.sidebarItems.regular.map(\.id) == expected.regular.map(\.id))
        #expect(fixture().sidebarItems.pinned.count == 1)
    }

    @Test func sidebarLayoutHandlesMissingAndRenamedRows() throws {
        let suite = "SololabTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = fixture(sidebarDefaults: defaults)
        store.beginRenamingProject("Labs")
        store.renamingProjectDraft = "Renamed"
        store.commitRenamingProject()
        store.newUngroupedChat()
        store.moveSidebarItems([.folder("Renamed")], before: .folder("Sololab-Swift"))

        let restored = WorkbenchStore(workspaceDefaults: defaults)
        let folders = restored.sidebarItems.regular.compactMap { item -> String? in
            if case .folder(let folder) = item { return folder.name }
            return nil
        }
        #expect(folders == ["Renamed", "Sololab-Swift", "Sololab-Rust"])
    }

    @Test func sidebarReorderingRespectsPinBoundary() {
        let note = Conversation("速记", .codex, project: nil)
        let store = WorkbenchStore(chats: [note], projects: [
            WorkspaceProject(name: "A"), WorkspaceProject(name: "B")
        ])
        let chat = WorkbenchStore.SidebarItem.ID.chat(note.id)
        store.moveSidebarItems([.folder("B")], before: chat)
        store.togglePin(note)
        store.toggleProjectPin("A")
        store.moveSidebarItems([.folder("A")], before: chat)
        store.moveSidebarItems([chat], before: .folder("B"))
        #expect(store.sidebarItems.pinned.map(\.id) == [.folder("A"), chat])
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("B")])
        store.togglePin(note)
        store.toggleProjectPin("A")
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("B"), .folder("A"), chat])
    }

    @Test func folderColorsContextMenuActionsUngroupedAndRenaming() {
        let project = WorkspaceProject(name: "Sololab-Swift", folderTint: .gray, directoryMissing: true)
        let first = Conversation("第一条会话", .agy, project: "Sololab-Swift")
        let second = Conversation("第二条会话", .codex, project: "Sololab-Swift")
        let store = WorkbenchStore(chats: [first, second], projects: [project, WorkspaceProject(name: "Orbit")])

        // 1. Top-right new chat creates an ungrouped conversation (project == nil)
        store.newUngroupedChat(agent: .pi)
        #expect(store.current.project == nil)
        #expect(store.sidebarItems.regular.first?.id == .chat(store.current.id))

        // 2. Switch folder color across macOS system tints
        store.setProjectTint("Sololab-Swift", tint: .orange)
        #expect(store.allWorkspaceProjects.first { $0.name == "Sololab-Swift" }?.folderTint == .orange)

        // 3. Pin folder & pin chat
        store.toggleProjectPin("Sololab-Swift")
        #expect(store.sidebarItems.pinned.map(\.id) == [.folder("Sololab-Swift")])
        store.togglePin(second)
        #expect(store.sidebarItems.pinned.map(\.id) == [.folder("Sololab-Swift"), .chat(second.id)])
        #expect(store.folderSessions(in: "Sololab-Swift").count == 1)

        // 4. Rename folder & verify child chats follow
        store.beginRenamingProject("Sololab-Swift")
        store.renamingProjectDraft = "Sololab-macOS"
        store.commitRenamingProject()
        #expect(first.project == "Sololab-macOS" && second.project == "Sololab-macOS")
        #expect(store.isProjectExpanded("Sololab-macOS"))

        // 5. Rename chat
        store.beginRenamingChat(first)
        store.renamingChatDraft = "重命名后的会话"
        store.commitRenamingChat()
        #expect(first.title == "重命名后的会话")

        // 6. Archive all chats in folder & remove project
        store.archiveAllChats(in: "Sololab-macOS")
        #expect(store.allSessionsCount(in: "Sololab-macOS") == 0)
        store.removeProject("Sololab-macOS")
        #expect(!store.projects.contains("Sololab-macOS"))
    }
}
