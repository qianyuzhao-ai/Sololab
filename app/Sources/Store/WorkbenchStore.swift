import AppKit
import Foundation
import Observation
import SololabCore

@Observable @MainActor final class WorkbenchStore {
    private(set) var chats: [Conversation]
    var workspaceProjects: [WorkspaceProject]
    var current: Conversation {
        didSet {
            persist(oldValue)
            do { try database?.selectChat(id: current.id.uuidString) }
            catch { storageError = "无法保存当前会话。\(error)" }
        }
    }
    var query = ""
    var launch: LaunchProgress? = LaunchProgress()
    var launchStatus: LaunchStage? { launch?.stage }
    var historyErrors: [Agent: String] = [:]
    var catalogErrors: [Agent: String] = [:]
    var agentCatalogs: [Agent: SessionCatalog] = [:]
    var preferredDefaultAgent: (() -> Agent)?
    var preferredDefaultModelId: ((Agent) -> String?)?
    var historyError: String? {
        let errors = Agent.allCases.flatMap { agent in
            [historyErrors[agent], catalogErrors[agent]].compactMap { message in
                message.map { "\(agent.rawValue) · \($0)" }
            }
        }
        return errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
    private var hiddenSessions: [Agent: Set<String>] = [:]
    private var database: WorkspaceDb?
    var storageError: String?
    var onRemoveChat: ((UUID) -> Void)?
    private var sidebarOrder: [SidebarItem.ID] = []
    private(set) var expandedProjects: Set<String>

    // Inline rename state for folders and chats
    var renamingProjectOriginalName: String?
    var renamingProjectDraft = ""
    var renamingChatID: UUID?
    var renamingChatDraft = ""

    static func openWorkspace(at url: URL, legacy: UserDefaults?) -> WorkbenchStore {
        do {
            let database = try WorkspaceDb(
                path: url.path,
                legacyProjects: legacy?.data(forKey: "workspace.projects.v1"),
                legacySidebar: legacy?.data(forKey: "sidebarLayout.v2")
            )
            return WorkbenchStore(chats: [], database: database)
        } catch {
            let store = WorkbenchStore(chats: [])
            store.storageError = "无法打开工作区。本次更改不会保存。\n\(error)"
            return store
        }
    }

    init(
        chats: [Conversation],
        projects: [WorkspaceProject]? = nil,
        expandedProjects: Set<String>? = nil,
        database: WorkspaceDb? = nil
    ) {
        self.database = database
        var chats = chats
        if chats.isEmpty, let database {
            do {
                chats = try database.loadChats().compactMap { Self.restore($0) }
            } catch {
                self.database = nil
                storageError = "无法读取聊天记录，已暂停保存。\(error)"
            }
        }
        let selected = database?.selectedChat()
        let initial = chats.first { $0.id.uuidString == selected }
            ?? chats.first { $0.origin != .cliHistory }
            ?? Conversation("新聊天", .agy, project: nil)
        let resolvedChats = chats.contains { $0 === initial } ? chats : [initial] + chats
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

    func persist(_ chat: Conversation) {
        guard let database, chats.contains(where: { $0 === chat }), let provider = chat.agent.provider else { return }
        do {
            if chat.native == nil && chat.blocks.isEmpty && chat.draft.isEmpty && chat.files.isEmpty {
                try database.removeChat(id: chat.id.uuidString)
                return
            }
            // Until ACP accepts the prompt, restore it as editable input after a crash.
            let pending = chat.pendingInput
            let transcript = chat.blocks.dropLast(pending == nil ? 0 : 1)
            try database.saveChat(chat: ChatRecord(
                provider: provider, id: chat.id.uuidString, title: chat.title, project: chat.project, model: chat.model,
                native: chat.native,
                draft: chat.draft.isEmpty ? pending?.text ?? "" : chat.draft,
                files: chat.files.isEmpty ? pending?.files ?? [] : chat.files,
                blocks: transcript.compactMap(\.stored), interrupted: chat.running && pending == nil,
                syncedAt: chat.syncedAt, sourceTitle: chat.sourceTitle, lastReplyAt: chat.lastReplyAt,
                usage: chat.usage
            ))
        } catch { storageError = "无法保存聊天记录。\(error)" }
    }

    private static func restore(_ record: ChatRecord) -> Conversation? {
        guard let id = UUID(uuidString: record.id) else { return nil }
        let metadataOnly = record.native != nil && record.blocks.isEmpty && record.draft.isEmpty && record.files.isEmpty
        let agent: Agent = record.provider == .codex ? .codex : .agy
        let chat = Conversation(record.title, agent, record.blocks.map(Block.init),
            project: record.project, model: record.model,
            origin: record.interrupted ? .interrupted : (metadataOnly ? .cliHistory : .active), id: id)
        chat.native = record.native
        chat.lastReplyAt = record.lastReplyAt
        chat.usage = record.usage
        chat.syncedAt = record.syncedAt
        chat.sourceTitle = record.sourceTitle
        chat.draft = record.draft
        chat.files = record.files
        return chat
    }

    private func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath().path
    }

    func mergeHistory(_ entries: [HistoryEntry], for agent: Agent = .agy) throws {
        guard let provider = agent.provider else { return }
        let existing = Dictionary(chats.filter { $0.agent == agent }.compactMap { chat in
            chat.native.map { ($0.sessionId, chat) }
        }, uniquingKeysWith: { first, _ in first })
        var known = hiddenSessions[agent] ?? []
        let folders = Dictionary(workspaceProjects.map { (canonicalPath($0.path), $0.name) },
                                 uniquingKeysWith: { first, _ in first })
        let rows: [ChatRecord] = entries.compactMap { entry in
            guard known.insert(entry.native.sessionId).inserted else { return nil }
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let chat = existing[entry.native.sessionId] {
                // Only a title still following the CLI may change on refresh.
                if !title.isEmpty, chat.native == entry.native, chat.sourceTitle != title {
                    let followsCLI = chat.title == chat.sourceTitle
                    chat.sourceTitle = title
                    if followsCLI {
                        chat.title = title
                        persist(chat)
                    }
                }
                return nil
            }
            let displayTitle = title.isEmpty ? "未命名会话" : title
            return ChatRecord(provider: provider, id: UUID().uuidString, title: displayTitle,
                project: folders[canonicalPath(entry.native.cwd)], model: agent.defaultModel,
                native: entry.native, draft: "", files: [], blocks: [], interrupted: false, syncedAt: nil, sourceTitle: displayTitle)
        }
        guard !rows.isEmpty else { return }
        let added = try database?.cacheHistory(rows: rows) ?? rows
        guard !added.isEmpty else { return }
        // Keep the selected conversation, its draft and all manually sorted rows intact.
        let index = chats.firstIndex { $0.native != nil } ?? chats.endIndex
        chats.insert(contentsOf: added.compactMap { Self.restore($0) }, at: index)
    }

    private func forget(_ chat: Conversation) {
        if let native = chat.native { hiddenSessions[chat.agent, default: []].insert(native.sessionId) }
        onRemoveChat?(chat.id)
        do { try database?.removeChat(id: chat.id.uuidString) }
        catch { storageError = "无法移除聊天记录。\(error)" }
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
            query.isEmpty || [chat.title, chat.agent.rawValue, chat.model, chat.project ?? "",
                              chat.native?.cwd ?? "", chat.native?.sessionId ?? ""].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    enum SidebarItem: Identifiable {
        enum ID: Hashable {
            case folder(String)
            case chat(UUID)

            var isFolder: Bool {
                if case .folder = self { return true }
                return false
            }

            var key: RowKey {
                switch self {
                case .folder(let name): .folder(name: name)
                case .chat(let id): .chat(id: id.uuidString)
                }
            }

            init?(_ key: RowKey) {
                switch key {
                case .folder(let name): self = .folder(name)
                case .chat(let value):
                    guard let id = UUID(uuidString: value) else { return nil }
                    self = .chat(id)
                }
            }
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

    private func restoreSidebarLayout() {
        do {
            guard let layout = try database?.load() else { return }
            let pinned = Set(layout.pinned)
            workspaceProjects = layout.folders.map { folder in
                WorkspaceProject(
                    name: folder.name,
                    folderTint: ProjectFolderTint(rawValue: folder.folderTint) ?? .gray,
                    isPinned: pinned.contains(.folder(name: folder.name)),
                    path: folder.path,
                    directoryMissing: !FileManager.default.fileExists(atPath: folder.path)
                )
            }
            for chat in chats { chat.isPinned = pinned.contains(.chat(id: chat.id.uuidString)) }
            if let saved = layout.expandedProjects {
                expandedProjects = Set(saved).intersection(projects)
            }
            // Ignore legacy manual chat positions, retaining the relative order of folders.
            var available = Set(allWorkspaceProjects.map { SidebarItem.ID.folder($0.name) })
            sidebarOrder = layout.order.compactMap(SidebarItem.ID.init).filter { available.remove($0) != nil }
        } catch {
            database = nil
            storageError = "无法读取侧栏，已暂停保存。\n\(error)"
        }
    }

    private func saveSidebarLayout() {
        guard let database else { return }
        let folders = workspaceProjects.map {
            FolderRecord(name: $0.name, path: $0.path, folderTint: $0.folderTint.rawValue, isPinned: $0.isPinned)
        }
        let pinned = folders.filter(\.isPinned).map { RowKey.folder(name: $0.name) }
            + chats.filter(\.isPinned).map { RowKey.chat(id: $0.id.uuidString) }
        do {
            try database.save(layout: WorkspaceLayout(
                folders: folders, order: sidebarOrder.map(\.key), pinned: pinned,
                expandedProjects: expandedProjects.sorted()
            ))
        } catch {
            storageError = "无法保存侧栏。\n\(error)"
        }
    }

    var sidebarItems: (pinned: [SidebarItem], regular: [SidebarItem]) {
        let matches = results
        let matchingProjects = Set(matches.filter { !$0.isPinned }.compactMap(\.project))
        let ranks = Dictionary(uniqueKeysWithValues: sidebarOrder.enumerated().map { ($1, $0) })
        let folders = allWorkspaceProjects.filter {
            query.isEmpty || matchingProjects.contains($0.name) || $0.name.localizedCaseInsensitiveContains(query)
        }.sorted {
            ranks[.folder($0.name), default: .max] < ranks[.folder($1.name), default: .max]
        }
        var pinned = folders.filter(\.isPinned).map(SidebarItem.folder)
        var regular = folders.filter { !$0.isPinned }.map(SidebarItem.folder)
        for chat in recentFirst(matches.filter { $0.isPinned || $0.project == nil }) {
            if chat.isPinned {
                pinned.append(.chat(chat))
            } else {
                regular.append(.chat(chat))
            }
        }
        return (pinned, regular)
    }

    private func recentFirst(_ conversations: [Conversation]) -> [Conversation] {
        // Stable sorting preserves the original order for chats without a recorded reply.
        conversations.sorted { ($0.lastReplyAt ?? 0) > ($1.lastReplyAt ?? 0) }
    }

    func moveSidebarItems(_ sources: [SidebarItem.ID], before target: SidebarItem.ID?) {
        guard query.isEmpty, sources.allSatisfy(\.isFolder), target?.isFolder != false else { return }
        let items = sidebarItems
        let updated = reorderSidebar(
            order: sidebarOrder.map(\.key),
            pinned: items.pinned.filter(\.id.isFolder).map(\.id.key),
            regular: items.regular.filter(\.id.isFolder).map(\.id.key),
            sources: sources.map(\.key),
            before: target?.key
        ).compactMap(SidebarItem.ID.init)
        guard updated != sidebarOrder else { return }
        sidebarOrder = updated
        saveSidebarLayout()
    }

    func folderSessions(in project: String) -> [Conversation] {
        recentFirst(results.filter { $0.project == project && !$0.isPinned })
    }

    func allSessionsCount(in project: String) -> Int {
        chats.filter { $0.project == project }.count
    }

    func isProjectExpanded(_ name: String) -> Bool {
        if !query.isEmpty { return true }
        return expandedProjects.contains(name)
    }

    func toggleProject(_ name: String) {
        guard query.isEmpty else { return }
        if expandedProjects.contains(name) {
            expandedProjects.remove(name)
        } else {
            expandedProjects.insert(name)
        }
        saveSidebarLayout()
    }

    func setProjectTint(_ name: String, tint: ProjectFolderTint) {
        defer { saveSidebarLayout() }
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
            persist(chat)
        }
        if expandedProjects.remove(original) != nil {
            expandedProjects.insert(trimmed)
        }
        saveSidebarLayout()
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
        persist(chat)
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
        forget(chat)
        guard chats.count > 1 else {
            chats = [Conversation("新聊天", chat.agent, project: chat.project)]
            current = chats[0]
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
        for chat in chats where chat.project == project { forget(chat) }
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
        for chat in chats where chat.project == name { forget(chat) }
        sidebarOrder.removeAll { $0 == .folder(name) }
        workspaceProjects.removeAll { $0.name == name }
        expandedProjects.remove(name)
        saveSidebarLayout()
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
            if expandedProjects.insert(existing.name).inserted { saveSidebarLayout() }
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
        let path = canonicalPath(url.path)
        for chat in chats where chat.project == nil {
            guard let native = chat.native, canonicalPath(native.cwd) == path else { continue }
            chat.project = name
            persist(chat)
        }
        if !sidebarOrder.isEmpty { sidebarOrder.append(.folder(name)) }
        expandedProjects.insert(name)
        saveSidebarLayout()
    }

    func relocateProject(_ name: String, to directory: URL) {
        guard let idx = workspaceProjects.firstIndex(where: { $0.name == name }) else { return }
        workspaceProjects[idx].path = directory.standardizedFileURL.path
        workspaceProjects[idx].directoryMissing = false
        saveSidebarLayout()
    }

    func updateCatalog(_ catalog: SessionCatalog, for agent: Agent) {
        guard !catalog.models.isEmpty
            || !catalog.thoughtLevels.isEmpty
            || !catalog.modes.isEmpty
            || !catalog.availableCommands.isEmpty else { return }
        catalogErrors[agent] = nil
        agentCatalogs[agent] = catalog
        let preferredModel = preferredDefaultModelId?(agent)
        for chat in chats where chat.agent == agent && chat.native == nil && chat.blocks.isEmpty {
            chat.applyCatalogDefaults(catalog, preferredModelId: preferredModel, onlyIfUnset: true)
        }
    }

    func applyPreferredDefaultModel(for agent: Agent) {
        guard let catalog = agentCatalogs[agent] else { return }
        let preferredModel = preferredDefaultModelId?(agent)
        for chat in chats where chat.agent == agent && chat.native == nil && chat.blocks.isEmpty {
            chat.applyCatalogDefaults(catalog, preferredModelId: preferredModel, onlyIfUnset: false)
        }
    }

    func selectAgent(_ agent: Agent) {
        guard !current.running, !current.waiting, agent != current.agent else { return }
        if current.blocks.isEmpty && current.native == nil {
            current.agent = agent
            current.model = agent.defaultModel
            current.modelId = nil
            current.thoughtLevel = nil
            current.thoughtLevelName = nil
            current.modeId = nil
            current.modeName = nil
            current.availableCommands = []
            if let catalog = agentCatalogs[agent] {
                current.applyCatalogDefaults(
                    catalog,
                    preferredModelId: preferredDefaultModelId?(agent),
                    onlyIfUnset: false
                )
            }
            persist(current)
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
        let chosenAgent = agent ?? preferredDefaultAgent?() ?? current.agent
        let created = Conversation("新聊天", chosenAgent, project: nil)
        if let catalog = agentCatalogs[chosenAgent] {
            created.applyCatalogDefaults(
                catalog,
                preferredModelId: preferredDefaultModelId?(chosenAgent),
                onlyIfUnset: false
            )
        }
        current = created
        chats.insert(created, at: 0)
        query = ""
    }

    func newChat(in project: String, agent: Agent? = nil) {
        let chosenAgent = agent ?? preferredDefaultAgent?() ?? current.agent
        let isNewProject = !workspaceProjects.contains { $0.name == project }
        if isNewProject { workspaceProjects.append(WorkspaceProject(name: project)) }
        if expandedProjects.insert(project).inserted || isNewProject { saveSidebarLayout() }
        let created = Conversation("新聊天", chosenAgent, project: project)
        if let catalog = agentCatalogs[chosenAgent] {
            created.applyCatalogDefaults(
                catalog,
                preferredModelId: preferredDefaultModelId?(chosenAgent),
                onlyIfUnset: false
            )
        }
        current = created
        chats.insert(created, at: 0)
        query = ""
    }
}
