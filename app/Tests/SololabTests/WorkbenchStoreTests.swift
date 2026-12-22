import Foundation
import SololabCore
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

    @Test func sidebarSeparatesProjectsFromStandaloneChats() {
        let note = Conversation("速记", .codex, project: nil)
        let store = WorkbenchStore(chats: [
            Conversation("一", .agy, project: "A"), note,
            Conversation("二", .agy, project: "A"),
            Conversation("三", .agy, project: "B")
        ], projects: ["Empty", "A", "B"].map { WorkspaceProject(name: $0) })

        let initial: [WorkbenchStore.SidebarItem.ID] = [.folder("Empty"), .folder("A"), .folder("B"), .chat(note.id)]
        #expect(store.sidebarItems.regular.map(\.id) == initial)
        store.togglePin(note)
        store.toggleProjectPin("B")
        #expect(store.sidebarItems.pinned.map(\.id) == [.folder("B"), .chat(note.id)])
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("Empty"), .folder("A")])
        store.togglePin(note)
        store.toggleProjectPin("B")
        #expect(store.sidebarItems.regular.map(\.id) == initial)

        store.newUngroupedChat()
        let created = store.current
        #expect(store.sidebarItems.regular[3].id == .chat(created.id))
        store.newChat(in: "B")
        #expect(store.sidebarItems.regular.map(\.id) == [
            .folder("Empty"), .folder("A"), .folder("B"), .chat(created.id), .chat(note.id)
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
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("A"), .folder("Empty"), chat])
        store.moveSidebarItems([.folder("Empty")], before: .folder("A"))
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
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("Empty"), .folder("B"), newest, chat])
        store.archiveChat(note)
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("Empty"), .folder("B"), newest])
    }

    @Test func newChatsLeadTheirSectionBeforeFirstReply() {
        let completed = Conversation("已完成", .agy, project: "A")
        let note = Conversation("速记", .agy, project: nil)
        completed.lastReplyAt = 10
        note.lastReplyAt = 20
        let store = WorkbenchStore(chats: [completed, note])
        store.newChat(in: "A")
        let created = store.current
        #expect(store.folderSessions(in: "A").first === created)
        #expect(created.lastReplyAt == nil)
        store.newUngroupedChat()
        #expect(store.sidebarItems.regular.map(\.id) == [.folder("A"), .chat(store.current.id), .chat(note.id)])
        #expect(store.folderSessions(in: "A").first === created)
        completed.blocks = [.question("允许执行？", ["允许", "拒绝"])]
        store.newChat(in: "A")
        #expect(store.folderSessions(in: "A").first === store.current)
        store.current.blocks = [.prompt("开始", [])]
        #expect(store.folderSessions(in: "A").first === completed)
    }

    @Test func pendingApprovalTemporarilyLeadsFolder() {
        let completed = Conversation("已完成", .agy, project: "A")
        let requesting = Conversation("申请授权", .agy, project: "A")
        let store = WorkbenchStore(chats: [completed, requesting])
        completed.lastReplyAt = 2
        requesting.lastReplyAt = 1
        requesting.blocks = [.question("允许执行？", ["允许", "拒绝"])]
        #expect(store.folderSessions(in: "A").first === requesting)
        #expect(store.current === completed)
        requesting.blocks = []
        #expect(store.folderSessions(in: "A").first === completed)
    }

    @Test func replyOrderIsScopedAndSurvivesDraftEditsAndRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("test.db")
        let db = try WorkspaceDb(path: url.path, legacyProjects: nil, legacySidebar: nil)
        let first = Conversation("first", .agy, project: nil)
        let second = Conversation("second", .codex, project: nil)
        let child = Conversation("child", .agy, project: "A")
        let sibling = Conversation("sibling", .codex, project: "A")
        let store = WorkbenchStore(chats: [first, second, child, sibling], database: db)
        first.lastReplyAt = 1
        second.lastReplyAt = 2
        sibling.lastReplyAt = 3
        for chat in [second, first, sibling, child] {
            chat.draft = "draft"
            store.persist(chat)
        }
        store.moveSidebarItems([.chat(first.id)], before: .chat(second.id))
        let expected: [WorkbenchStore.SidebarItem.ID] = [.folder("A"), .chat(second.id), .chat(first.id)]
        #expect(store.sidebarItems.regular.map(\.id) == expected)
        #expect(store.folderSessions(in: "A").map(\.id) == [sibling.id, child.id])
        store.togglePin(first)
        store.togglePin(second)
        #expect(store.sidebarItems.pinned.map(\.id) == [.chat(second.id), .chat(first.id)])
        store.togglePin(first)
        store.togglePin(second)
        let restored = WorkbenchStore.openWorkspace(at: url, legacy: nil)
        #expect(restored.sidebarItems.regular.map(\.id) == expected)
        #expect(restored.folderSessions(in: "A").map(\.id) == [sibling.id, child.id])
    }

    private let noteID = UUID()
    private let childID = UUID()

    private func fixture(database: WorkspaceDb? = nil) -> WorkbenchStore {
        WorkbenchStore(chats: [
            Conversation("A", .agy, project: "Sololab-Swift", id: childID),
            Conversation("B", .agy, project: nil, id: noteID)
        ], projects: [
            WorkspaceProject(name: "Agent OS", isPinned: true),
            WorkspaceProject(name: "Sololab-Swift"), WorkspaceProject(name: "Sololab-Rust"),
            WorkspaceProject(name: "Labs")
        ], database: database)
    }

    @Test func sidebarLayoutSurvivesRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("test.db").path
        let db = try WorkspaceDb(path: path, legacyProjects: nil, legacySidebar: nil)

        let store = fixture(database: db)
        let note = try #require(store.chats.first { $0.project == nil })
        let child = try #require(store.chats.first { $0.project == "Sololab-Swift" })
        store.moveSidebarItems([.chat(note.id)], before: .folder("Sololab-Swift"))
        store.moveSidebarItems([.folder("Labs")], before: .folder("Sololab-Swift"))
        store.togglePin(child)
        store.moveSidebarItems([.chat(child.id)], before: .folder("Agent OS"))
        let expected = store.sidebarItems

        let restored = fixture(database: try WorkspaceDb(path: path, legacyProjects: nil, legacySidebar: nil))
        #expect(restored.sidebarItems.pinned.map(\.id) == expected.pinned.map(\.id))
        #expect(restored.sidebarItems.regular.map(\.id) == expected.regular.map(\.id))
        #expect(fixture().sidebarItems.pinned.count == 1)
    }

    @Test func projectDisclosureSurvivesRelaunchAndSearch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("layout.db")
        func reopen() -> WorkbenchStore { WorkbenchStore.openWorkspace(at: url, legacy: nil) }
        let store = reopen()
        store.newChat(in: "A")
        store.current.draft = "draft"
        store.persist(store.current)
        store.addProject(root.appendingPathComponent("B"))
        store.toggleProjectPin("B")
        store.toggleProject("A")
        store.query = "A"
        #expect(store.isProjectExpanded("A"))
        store.toggleProject("A")
        store.query = ""
        store.beginRenamingProject("B")
        store.renamingProjectDraft = "Renamed"
        store.commitRenamingProject()

        let restored = reopen()
        #expect(restored.current.project == "A")
        #expect(!restored.isProjectExpanded("A"))
        #expect(restored.expandedProjects == ["Renamed"])
        restored.toggleProject("Renamed")
        #expect(reopen().expandedProjects.isEmpty)
        restored.newChat(in: "A")
        #expect(reopen().expandedProjects == ["A"])
        restored.removeProject("A")
        #expect(reopen().expandedProjects.isEmpty)
    }

    @Test func sidebarLayoutHandlesMissingAndRenamedRows() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("test.db").path
        let db = try WorkspaceDb(path: path, legacyProjects: nil, legacySidebar: nil)
        let store = fixture(database: db)
        store.beginRenamingProject("Labs")
        store.renamingProjectDraft = "Renamed"
        store.commitRenamingProject()
        store.newUngroupedChat()
        store.moveSidebarItems([.folder("Renamed")], before: .folder("Sololab-Swift"))

        let restored = WorkbenchStore.openWorkspace(at: URL(fileURLWithPath: path), legacy: nil)
        let folders = restored.sidebarItems.regular.compactMap { item -> String? in
            if case .folder(let folder) = item { return folder.name }
            return nil
        }
        #expect(folders == ["Renamed", "Sololab-Swift", "Sololab-Rust"])
    }

    @Test func importsLegacySidebarOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("test.db")
        let suite = "SololabTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let projects = [WorkspaceProject(name: "A", folderTint: .green), WorkspaceProject(name: "B")]
        defaults.set(try JSONEncoder().encode(projects), forKey: "workspace.projects.v1")
        let layout = #"{"order":[{"folder":{"_0":"B"}},{"folder":{"_0":"A"}}],"pinned":[{"folder":{"_0":"B"}}]}"#
        defaults.set(Data(layout.utf8), forKey: "sidebarLayout.v2")
        let store = WorkbenchStore.openWorkspace(at: url, legacy: defaults)
        #expect(store.storageError == nil)
        #expect(store.sidebarItems.pinned.first?.id == .folder("B"))
        #expect(store.workspaceProjects.first?.folderTint == .green)
        store.removeProject("B")
        let reopened = WorkbenchStore.openWorkspace(at: url, legacy: defaults)
        #expect(reopened.projects == ["A"])
    }

    @Test func sidebarReorderingRespectsPinBoundary() {
        let note = Conversation("速记", .codex, project: nil)
        let store = WorkbenchStore(chats: [note], projects: [
            WorkspaceProject(name: "A"), WorkspaceProject(name: "B")
        ])
        let chat = WorkbenchStore.SidebarItem.ID.chat(note.id)
        store.moveSidebarItems([.folder("B")], before: .folder("A"))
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
        #expect(store.sidebarItems.regular.last?.id == .chat(store.current.id))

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
