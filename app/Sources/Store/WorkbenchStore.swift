import AppKit
import Foundation
import Observation

@Observable @MainActor final class WorkbenchStore {
    private(set) var chats: [Conversation]
    var workspaceProjects: [WorkspaceProject]
    var current: Conversation
    var query = ""
    private let sidebarDefaults: UserDefaults?
    var onRemoveChat: ((UUID) -> Void)?
    private var sidebarOrder: [SidebarItem.ID] = []
    var expandedProjects: Set<String>

    // Inline rename state for folders and chats
    var renamingProjectOriginalName: String?
    var renamingProjectDraft = ""
    var renamingChatID: UUID?
    var renamingChatDraft = ""

    convenience init(workspaceDefaults defaults: UserDefaults?) {
        var projects = defaults?.data(forKey: "workspace.projects.v1")
            .flatMap { try? JSONDecoder().decode([WorkspaceProject].self, from: $0) } ?? []
        for index in projects.indices {
            projects[index].directoryMissing = !FileManager.default.fileExists(atPath: projects[index].path)
        }
        self.init(chats: [], projects: projects, sidebarDefaults: defaults)
    }

    private func saveProjects() {
        if let data = try? JSONEncoder().encode(workspaceProjects) {
            sidebarDefaults?.set(data, forKey: "workspace.projects.v1")
        }
        saveSidebarLayout()
    }

    init(
        chats: [Conversation],
        projects: [WorkspaceProject]? = nil,
        expandedProjects: Set<String>? = nil,
        sidebarDefaults: UserDefaults? = nil
    ) {
        self.sidebarDefaults = sidebarDefaults
        let initial = chats.first ?? Conversation("新聊天", .agy, project: nil)
        let resolvedChats = chats.isEmpty ? [initial] : chats
        self.chats = resolvedChats
        self.current = initial

        if let projects {
            self.workspaceProjects = projects
        } else {
            var seen = Set<String>()
            let names = resolvedChats.compactMap(\.project).filter { seen.insert($0).inserted }
            self.workspaceProjects = names.map { WorkspaceProject(name: $0) }
        }

        if let expandedProjects {
            self.expandedProjects = expandedProjects
        } else if let initialProject = initial.project {
            self.expandedProjects = [initialProject]
        } else {
            self.expandedProjects = []
        }
        restoreSidebarLayout()
    }

    var projects: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for p in workspaceProjects where seen.insert(p.name).inserted {
            ordered.append(p.name)
        }
        for chat in chats {
            if let proj = chat.project, seen.insert(proj).inserted {
                ordered.append(proj)
            }
        }
        return ordered
    }

    var allWorkspaceProjects: [WorkspaceProject] {
        var byName: [String: WorkspaceProject] = [:]
        for p in workspaceProjects {
            byName[p.name] = p
        }
        return projects.map { byName[$0] ?? WorkspaceProject(name: $0) }
    }

    var results: [Conversation] {
        chats.filter { chat in
            query.isEmpty || [chat.title, chat.agent.rawValue, chat.model, chat.project ?? ""].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    enum SidebarItem: Identifiable {
        enum ID: Hashable, Codable {
            case folder(String)
            case chat(UUID)
        }

        case folder(WorkspaceProject)
        case chat(Conversation)

        var id: ID {
            switch self {
            case .folder(let project): .folder(project.id)
            case .chat(let chat): .chat(chat.id)
            }
        }
    }

    private struct SidebarLayout: Codable {
        static let key = "sidebarLayout.v2"
        let order: [SidebarItem.ID]
        let pinned: Set<SidebarItem.ID>
    }

    private func restoreSidebarLayout() {
        guard let data = sidebarDefaults?.data(forKey: SidebarLayout.key),
              let layout = try? JSONDecoder().decode(SidebarLayout.self, from: data) else { return }

        for index in workspaceProjects.indices {
            let name = workspaceProjects[index].name
            workspaceProjects[index].isPinned = layout.pinned.contains(.folder(name))
        }
        for chat in chats {
            chat.isPinned = layout.pinned.contains(.chat(chat.id))
        }
        // Only restore IDs still present in this workspace, once per row.
        let items = sidebarItems
        var available = Set((items.pinned + items.regular).map(\.id))
        sidebarOrder = layout.order.filter { available.remove($0) != nil }
    }

    private func saveSidebarLayout() {
        guard let sidebarDefaults else { return }
        let folders = workspaceProjects.filter(\.isPinned).map { SidebarItem.ID.folder($0.name) }
        let sessions = chats.filter(\.isPinned).map { SidebarItem.ID.chat($0.id) }
        let layout = SidebarLayout(order: sidebarOrder, pinned: Set(folders + sessions))
        if let data = try? JSONEncoder().encode(layout) {
            sidebarDefaults.set(data, forKey: SidebarLayout.key)
        }
    }

    var sidebarItems: (pinned: [SidebarItem], regular: [SidebarItem]) {
        let folders = allWorkspaceProjects
        var remaining = Dictionary(uniqueKeysWithValues: folders.map { ($0.name, $0) })
        var pinned: [SidebarItem] = []
        var regular: [SidebarItem] = []

        func appendFolder(_ name: String) {
            guard let folder = remaining.removeValue(forKey: name) else { return }
            if folder.isPinned {
                pinned.append(.folder(folder))
            } else {
                regular.append(.folder(folder))
            }
        }

        // A folder takes the position of its first conversation in the shared order.
        for chat in results {
            if chat.isPinned {
                pinned.append(.chat(chat))
            } else if let project = chat.project {
                appendFolder(project)
            } else {
                regular.append(.chat(chat))
            }
        }
        for folder in folders {
            appendFolder(folder.name)
        }
        guard !sidebarOrder.isEmpty else { return (pinned, regular) }
        let ranks = Dictionary(uniqueKeysWithValues: sidebarOrder.enumerated().map { ($1, $0) })
        func ordered(_ items: [SidebarItem]) -> [SidebarItem] {
            items.sorted { ranks[$0.id, default: -1] < ranks[$1.id, default: -1] }
        }
        return (ordered(pinned), ordered(regular))
    }

    func moveSidebarItems(_ sources: [SidebarItem.ID], before target: SidebarItem.ID?) {
        guard query.isEmpty, let first = sources.first else { return }
        let items = sidebarItems
        let pinned = items.pinned.map(\.id)
        let regular = items.regular.map(\.id)
        let section = pinned.contains(first) ? pinned : regular
        let moving = Set(sources)
        guard moving.isSubset(of: section) else { return }
        var reordered = section.filter { !moving.contains($0) }
        let index: Int
        if let target {
            guard let destination = reordered.firstIndex(of: target) else { return }
            index = destination
        } else {
            index = reordered.endIndex
        }
        reordered.insert(contentsOf: section.filter(moving.contains), at: index)
        guard reordered != section else { return }

        // Keep slots belonging to the other section intact across pin/unpin.
        let visible = pinned + regular
        let existing = Set(sidebarOrder)
        let active = Set(visible)
        let order = visible.filter { !existing.contains($0) } + sidebarOrder.filter(active.contains)
        let slots = Set(section)
        let positions = order.indices.filter { slots.contains(order[$0]) }
        var updated = order
        for (index, id) in zip(positions, reordered) {
            updated[index] = id
        }
        sidebarOrder = updated
        saveSidebarLayout()
    }

    func folderSessions(in project: String) -> [Conversation] {
        results.filter { $0.project == project && !$0.isPinned }
    }

    func allSessionsCount(in project: String) -> Int {
        chats.filter { $0.project == project }.count
    }

    func isProjectExpanded(_ name: String) -> Bool {
        if !query.isEmpty { return true }
        return expandedProjects.contains(name)
    }

    func toggleProject(_ name: String) {
        if expandedProjects.contains(name) {
            expandedProjects.remove(name)
        } else {
            expandedProjects.insert(name)
        }
    }

    func setProjectTint(_ name: String, tint: ProjectFolderTint) {
        defer { saveProjects() }
        if let idx = workspaceProjects.firstIndex(where: { $0.name == name }) {
            workspaceProjects[idx].folderTint = tint
        } else {
            workspaceProjects.append(WorkspaceProject(name: name, folderTint: tint))
        }
    }

    func toggleProjectPin(_ name: String) {
        if let idx = workspaceProjects.firstIndex(where: { $0.name == name }) {
            workspaceProjects[idx].isPinned.toggle()
        } else {
            workspaceProjects.append(WorkspaceProject(name: name, isPinned: true))
        }
        saveSidebarLayout()
    }

    func beginRenamingProject(_ name: String) {
        renamingChatID = nil
        renamingProjectOriginalName = name
        renamingProjectDraft = name
    }

    func commitRenamingProject() {
        guard let original = renamingProjectOriginalName else { return }
        let trimmed = renamingProjectDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingProjectOriginalName = nil
        guard !trimmed.isEmpty, trimmed != original, !projects.contains(trimmed) else { return }

        if let idx = workspaceProjects.firstIndex(where: { $0.name == original }) {
            workspaceProjects[idx].name = trimmed
        } else {
            workspaceProjects.append(WorkspaceProject(name: trimmed))
        }
        if let index = sidebarOrder.firstIndex(of: .folder(original)) {
            sidebarOrder[index] = .folder(trimmed)
        }
        for chat in chats where chat.project == original {
            chat.project = trimmed
        }
        saveProjects()
        if expandedProjects.remove(original) != nil {
            expandedProjects.insert(trimmed)
        }
    }

    func cancelRenamingProject() {
        renamingProjectOriginalName = nil
    }

    func beginRenamingChat(_ chat: Conversation) {
        renamingProjectOriginalName = nil
        renamingChatID = chat.id
        renamingChatDraft = chat.title
    }

    func commitRenamingChat() {
        guard let id = renamingChatID else { return }
        let trimmed = renamingChatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingChatID = nil
        guard !trimmed.isEmpty, let chat = chats.first(where: { $0.id == id }) else { return }
        chat.title = trimmed
    }

    func cancelRenamingChat() {
        renamingChatID = nil
    }

    func canRevealInFinder(_ project: WorkspaceProject) -> Bool {
        guard !project.directoryMissing else { return false }
        let expanded = (project.path as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: expanded)
    }

    func revealInFinder(_ project: WorkspaceProject) {
        guard canRevealInFinder(project) else { return }
        let expanded = (project.path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func togglePin(_ chat: Conversation) {
        chat.isPinned.toggle()
        saveSidebarLayout()
    }

    func archiveChat(_ chat: Conversation) {
        onRemoveChat?(chat.id)
        guard chats.count > 1 else {
            current = Conversation("新聊天", .agy, project: chat.project)
            chats = [current]
            return
        }
        let wasCurrent = current.id == chat.id
        let project = chat.project
        chats.removeAll { $0.id == chat.id }
        if wasCurrent {
            current = chats.first { $0.project == project } ?? chats[0]
        }
    }

    func archiveAllChats(in project: String) {
        for chat in chats where chat.project == project { onRemoveChat?(chat.id) }
        let remaining = chats.filter { $0.project != project }
        if remaining.isEmpty {
            let fallback = Conversation("新聊天", current.agent, project: nil)
            chats = [fallback]
            current = fallback
        } else {
            chats = remaining
            if current.project == project {
                current = remaining[0]
            }
        }
    }

    func removeProject(_ name: String) {
        for chat in chats where chat.project == name { onRemoveChat?(chat.id) }
        sidebarOrder.removeAll { $0 == .folder(name) }
        workspaceProjects.removeAll { $0.name == name }
        saveProjects()
        expandedProjects.remove(name)
        let remainingChats = chats.filter { $0.project != name }
        if remainingChats.isEmpty {
            let fallbackChat = Conversation("新聊天", current.agent, project: nil)
            chats = [fallbackChat]
            current = fallbackChat
        } else {
            chats = remainingChats
            if current.project == name {
                current = remainingChats[0]
            }
        }
    }

    func addProject(_ directory: URL) {
        let url = directory.standardizedFileURL
        if let existing = workspaceProjects.first(where: { $0.path == url.path }) {
            expandedProjects.insert(existing.name)
            return
        }
        let base = url.lastPathComponent
        var name = base
        var suffix = 2
        while projects.contains(name) {
            name = "\(base) (\(suffix))"
            suffix += 1
        }
        workspaceProjects.append(WorkspaceProject(name: name, path: url.path))
        if !sidebarOrder.isEmpty { sidebarOrder.append(.folder(name)) }
        expandedProjects.insert(name)
        saveProjects()
    }

    func relocateProject(_ name: String, to directory: URL) {
        guard let idx = workspaceProjects.firstIndex(where: { $0.name == name }) else { return }
        workspaceProjects[idx].path = directory.standardizedFileURL.path
        workspaceProjects[idx].directoryMissing = false
        saveProjects()
    }

    func selectAgent(_ agent: Agent) {
        guard !current.running, !current.waiting, agent != current.agent else { return }
        if current.blocks.isEmpty {
            current.agent = agent
            current.model = agent.defaultModel
        } else if let project = current.project {
            newChat(in: project, agent: agent)
        } else {
            newUngroupedChat(agent: agent)
        }
    }

    func newChat(_ agent: Agent) {
        if let project = current.project {
            newChat(in: project, agent: agent)
        } else {
            newUngroupedChat(agent: agent)
        }
    }

    func newUngroupedChat(agent: Agent? = nil) {
        let chosenAgent = agent ?? current.agent
        let created = Conversation("新聊天", chosenAgent, project: nil)
        current = created
        chats.insert(created, at: 0)
        query = ""
    }

    func newChat(in project: String, agent: Agent? = nil) {
        let chosenAgent = agent ?? current.agent
        expandedProjects.insert(project)
        if !workspaceProjects.contains(where: { $0.name == project }) {
            workspaceProjects.append(WorkspaceProject(name: project))
        }
        let created = Conversation("新聊天", chosenAgent, project: project)
        current = created
        chats.insert(created, at: 0)
        query = ""
    }
}
