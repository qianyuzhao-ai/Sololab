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
            if current.hasUnreadReply {
                markChatRead(current)
            }
            do { try database?.selectChat(id: current.id.uuidString) }
            catch { storageError = "无法保存当前会话。\(error)" }
        }
    }
    let usageScanner = UsageScanner()
    var usageDatabaseURL: URL?
    var usageDatabase: UsageDatabase?
    var savedUsage: [String: [UsageSample]] = [:]
    var usageHistory = UsageHistory()
    var usageRevision = 0
    var scanningUsage = false
    var usageSaved = false
    var query = ""
    var launch: LaunchProgress? = LaunchProgress()
    var launchStatus: LaunchStage? { launch?.stage }
    var historyErrors: [Agent: String] = [:]
    var catalogErrors: [Agent: String] = [:]
    var agentCatalogs: [Agent: SessionCatalog] = [:]
    var preferredDefaultAgent: (() -> Agent)?
    var preferredDefaultModelId: ((Agent) -> String?)?
    var preferredDefaultThoughtLevel: ((Agent) -> String?)?
    var preferredDefaultSpeed: ((Agent) -> String?)?
    var preferredDefaultModeId: ((Agent) -> String?)?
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
    private let unreadDefaults: UserDefaults?
    private static let unreadStorageKey = "workspace.unreadChatIDs.v1"
    private(set) var archivedLocalChats: [ArchivedChatRecord] = []
    private(set) var archivingChatIDs: Set<UUID> = []
    var storageError: String?
    var onChangingAgent: ((Conversation) -> Void)?
    var onRemoveChat: ((UUID) -> Void)?
    var onArchiveNative: ((Agent, UUID, NativeSession) async throws -> Void)?
    var onUnarchiveNative: ((Agent, NativeSession) async throws -> Void)?
    var onChatRead: ((UUID) -> Void)?
    var onAttentionStateChanged: (() -> Void)?
    private var sidebarOrder: [SidebarItem.ID] = []
    private(set) var expandedProjects: Set<String>

    // Inline rename state for folders and chats
    var renamingProjectOriginalName: String?
    var renamingProjectDraft = ""
    var renamingChatID: UUID?
    var renamingChatDraft = ""

    static func openWorkspace(
        at url: URL,
        legacy: UserDefaults?,
        unreadDefaults: UserDefaults? = .standard
    ) -> WorkbenchStore {
        do {
            let database = try WorkspaceDb(
                path: url.path,
                legacyProjects: legacy?.data(forKey: "workspace.projects.v1"),
                legacySidebar: legacy?.data(forKey: "sidebarLayout.v2")
            )
            let store = WorkbenchStore(chats: [], database: database, unreadDefaults: unreadDefaults)
            store.openUsageDatabase(at: url.appendingPathExtension("usage.sqlite"))
            return store
        } catch {
            let store = WorkbenchStore(chats: [], unreadDefaults: unreadDefaults)
            store.storageError = "无法打开工作区。本次更改不会保存。\n\(error)"
            return store
        }
    }

    init(
        chats: [Conversation],
        projects: [WorkspaceProject]? = nil,
        expandedProjects: Set<String>? = nil,
        database: WorkspaceDb? = nil,
        unreadDefaults: UserDefaults? = nil
    ) {
        self.database = database
        self.unreadDefaults = unreadDefaults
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
        restoreUnreadStates()
        reloadArchivedLocalChats()
    }

    var unreadCount: Int {
        chats.filter(\.hasUnreadReply).count
    }

    var attentionCount: Int {
        chats.filter { $0.waiting || $0.hasUnreadReply }.count
    }

    func markChatUnread(_ chat: Conversation) {
        guard chats.contains(where: { $0 === chat }) else { return }
        guard !chat.hasUnreadReply else { return }
        chat.hasUnreadReply = true
        persistUnreadStates()
        onAttentionStateChanged?()
    }

    func markChatRead(_ chat: Conversation) {
        guard chat.hasUnreadReply else { return }
        chat.hasUnreadReply = false
        persistUnreadStates()
        onChatRead?(chat.id)
        onAttentionStateChanged?()
    }

    func markAllChatsRead() {
        var changed = false
        for chat in chats where chat.hasUnreadReply {
            chat.hasUnreadReply = false
            onChatRead?(chat.id)
            changed = true
        }
        guard changed else { return }
        persistUnreadStates()
        onAttentionStateChanged?()
    }

    @discardableResult
    func revealChat(id: UUID) -> Conversation? {
        guard let chat = chats.first(where: { $0.id == id }) else { return nil }
        if let project = chat.project, !expandedProjects.contains(project) {
            expandedProjects.insert(project)
            saveSidebarLayout()
        }
        current = chat
        markChatRead(chat)
        return chat
    }

    private func restoreUnreadStates() {
        guard let saved = unreadDefaults?.stringArray(forKey: Self.unreadStorageKey), !saved.isEmpty else {
            return
        }
        let savedSet = Set(saved)
        var restoredAny = false
        for chat in chats where chat.id != current.id && savedSet.contains(chat.id.uuidString) {
            chat.hasUnreadReply = true
            restoredAny = true
        }
        if restoredAny || !savedSet.isEmpty {
            persistUnreadStates()
        }
    }

    private func persistUnreadStates() {
        guard let unreadDefaults else { return }
        let ids = chats.filter(\.hasUnreadReply).map { $0.id.uuidString }
        if ids.isEmpty {
            unreadDefaults.removeObject(forKey: Self.unreadStorageKey)
        } else {
            unreadDefaults.set(ids, forKey: Self.unreadStorageKey)
        }
    }

    func reloadArchivedLocalChats() {
        guard let database else { return }
        do {
            archivedLocalChats = try database.loadArchivedChats()
        } catch {
            storageError = "无法读取已归档聊天。\(error)"
        }
    }

    private func chatRecord(for chat: Conversation) -> ChatRecord? {
        guard let provider = chat.agent.provider else { return nil }
        // Until ACP accepts the prompt, restore it as editable input after a crash.
        let pending = chat.pendingInput
        let transcript = chat.blocks.dropLast(pending == nil ? 0 : 1)
        return ChatRecord(
            provider: provider,
            id: chat.id.uuidString,
            title: chat.title,
            project: chat.project,
            model: chat.model,
            modelId: chat.modelId,
            thoughtLevel: chat.thoughtLevel,
            speed: chat.speed,
            modeId: chat.modeId,
            canFork: chat.canFork,
            native: chat.native,
            draft: chat.draft.isEmpty ? pending?.text ?? "" : chat.draft,
            files: chat.files.isEmpty ? pending?.files ?? [] : chat.files,
            blocks: transcript.compactMap(\.stored),
            interrupted: chat.running && pending == nil && chat.commandOutput?.isRunning != true,
            syncedAt: chat.syncedAt,
            sourceTitle: chat.sourceTitle,
            lastReplyAt: chat.lastReplyAt,
            usage: chat.usage,
            piBranchStatus: chat.piBranchStatus
        )
    }

    // Archive an independent, read-only transcript before replacing any blocks.
    // No native ID means this cannot hide the live session or overwrite its archive.
    func preservePiBranchSnapshot(_ chat: Conversation) throws {
        guard chat.agent == .pi, chat.piBranchStatus == .awaitingRecovery,
              chats.contains(where: { $0 === chat }), var record = chatRecord(for: chat),
              record.native != nil, !record.blocks.isEmpty else {
            throw HistoryError.Unavailable(message: "无法保存分支快照，已保留原记录。")
        }
        record.id = UUID().uuidString
        record.title = "\(chat.title) · Pi 分支快照"
        record.piBranchStatus = .snapshot
        record.native = nil
        record.canFork = false
        record.sourceTitle = nil
        record.syncedAt = nil
        record.interrupted = false
        // The original chat is still the sole owner of usage, draft and attachments.
        record.usage = []
        record.draft = ""
        record.files = []
        let now = Date().timeIntervalSince1970
        if let database {
            try database.archiveChat(chat: record, archivedAt: now)
        } else if storageError != nil {
            throw HistoryError.Unavailable(message: "工作区存储不可用，无法保存分支快照。已保留原记录。")
        }
        archivedLocalChats.insert(ArchivedChatRecord(chat: record, archivedAt: now), at: 0)
    }

    func persist(_ chat: Conversation) {
        saveUsage(chat)
        guard let database, chats.contains(where: { $0 === chat }), let record = chatRecord(for: chat) else { return }
        do {
            if chat.native == nil && chat.blocks.isEmpty && chat.draft.isEmpty && chat.files.isEmpty {
                try database.removeChat(id: chat.id.uuidString)
                return
            }
            try database.saveChat(chat: record)
        } catch { storageError = "无法保存聊天记录。\(error)" }
    }

    private static func restore(_ record: ChatRecord) -> Conversation? {
        guard let id = UUID(uuidString: record.id) else { return nil }
        let metadataOnly = record.native != nil && record.blocks.isEmpty && record.draft.isEmpty && record.files.isEmpty
        let agent = Agent(provider: record.provider)
        let chat = Conversation(record.title, agent, record.blocks.map(Block.init),
            project: record.project, model: record.model, modelId: record.modelId, thoughtLevel: record.thoughtLevel,
            speed: record.speed, speedName: nil,
            modeId: record.modeId, modeName: nil,
            origin: record.interrupted ? .interrupted : (metadataOnly ? .cliHistory : .active), id: id)
        chat.native = record.native
        if agent == .pi { chat.piBranchStatus = record.piBranchStatus }
        chat.canFork = record.canFork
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
        reloadArchivedLocalChats()
        guard !added.isEmpty else { return }
        // Keep the selected conversation, its draft and all manually sorted rows intact.
        let index = chats.firstIndex { $0.native != nil } ?? chats.endIndex
        chats.insert(contentsOf: added.compactMap { Self.restore($0) }, at: index)
    }

    private func forget(_ chat: Conversation) {
        saveUsage(chat)
        if let native = chat.native { hiddenSessions[chat.agent, default: []].insert(native.sessionId) }
        onRemoveChat?(chat.id)
        let now = Date().timeIntervalSince1970
        if let record = chatRecord(for: chat) {
            let hasContent = record.native != nil
                || !record.blocks.isEmpty
                || !record.draft.isEmpty
                || !record.files.isEmpty
            if let database {
                do {
                    try database.archiveChat(chat: record, archivedAt: now)
                    reloadArchivedLocalChats()
                } catch {
                    storageError = "无法归档聊天记录。\(error)"
                }
            } else if hasContent {
                archivedLocalChats.removeAll { $0.chat.id == record.id }
                archivedLocalChats.insert(ArchivedChatRecord(chat: record, archivedAt: now), at: 0)
            }
        } else {
            do { try database?.removeChat(id: chat.id.uuidString) }
            catch { storageError = "无法移除聊天记录。\(error)" }
        }
    }

    private func removeChatFromMemory(_ chat: Conversation) {
        guard chats.contains(where: { $0.id == chat.id }) else { return }
        let hadUnread = chat.hasUnreadReply
        chat.hasUnreadReply = false
        onChatRead?(chat.id)
        guard chats.count > 1 else {
            chats = [Conversation("新聊天", chat.agent, project: chat.project)]
            current = chats[0]
            if hadUnread {
                persistUnreadStates()
            }
            onAttentionStateChanged?()
            return
        }
        let wasCurrent = current.id == chat.id
        let project = chat.project
        chats.removeAll { $0.id == chat.id }
        if wasCurrent {
            current = chats.first { $0.project == project } ?? chats[0]
        }
        if hadUnread {
            persistUnreadStates()
        }
        onAttentionStateChanged?()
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
        for chat in sidebarChats(matches.filter { $0.isPinned || $0.project == nil }) {
            if chat.isPinned {
                pinned.append(.chat(chat))
            } else {
                regular.append(.chat(chat))
            }
        }
        return (pinned, regular)
    }

    private func sidebarChats(_ conversations: [Conversation]) -> [Conversation] {
        // Keep the new composer visible above approvals until the first prompt is sent.
        conversations.map { chat in
            let composing = chat === current && chat.localCreationTime != nil
                && chat.lastReplyAt == nil && chat.blocks.isEmpty && !chat.running
            let priority = composing ? 2 : (chat.waiting ? 1 : 0)
            let activity = chat.lastReplyAt ?? chat.localCreationTime ?? 0
            return (chat: chat, rank: (priority, activity))
        }
        .sorted { $0.rank > $1.rank }
        .map(\.chat)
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
        sidebarChats(results.filter { $0.project == project && !$0.isPinned })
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
        if chat.agent == .codex, let native = chat.native, let onArchiveNative {
            guard !archivingChatIDs.contains(chat.id) else { return }
            Task { [weak self] in
                await self?.archiveNativeChat(chat, native: native, handler: onArchiveNative)
            }
            return
        }
        forget(chat)
        removeChatFromMemory(chat)
    }

    func archiveChatAsync(_ chat: Conversation) async {
        if chat.agent == .codex, let native = chat.native, let onArchiveNative {
            await archiveNativeChat(chat, native: native, handler: onArchiveNative)
            return
        }
        forget(chat)
        removeChatFromMemory(chat)
    }

    private func archiveNativeChat(
        _ chat: Conversation,
        native: NativeSession,
        handler: (Agent, UUID, NativeSession) async throws -> Void
    ) async {
        guard !archivingChatIDs.contains(chat.id) else { return }
        archivingChatIDs.insert(chat.id)
        defer { archivingChatIDs.remove(chat.id) }
        do {
            try await handler(chat.agent, chat.id, native)
        } catch {
            storageError = "无法原生归档 \(chat.agent.rawValue) 会话「\(chat.title)」：\(error)"
            return
        }
        hiddenSessions[chat.agent]?.remove(native.sessionId)
        onRemoveChat?(chat.id)
        if let provider = chat.agent.provider {
            do {
                try database?.deleteChatWithoutArchive(
                    id: chat.id.uuidString,
                    provider: provider,
                    nativeSessionId: native.sessionId
                )
                reloadArchivedLocalChats()
            } catch {
                storageError = "无法更新本地会话记录。\(error)"
            }
        }
        removeChatFromMemory(chat)
    }

    func archiveAllChats(in project: String) {
        let targets = chats.filter { $0.project == project }
        let nativeTargets: [(Conversation, NativeSession)] = targets.compactMap { chat in
            guard chat.agent == .codex, let native = chat.native, onArchiveNative != nil else { return nil }
            return (chat, native)
        }
        let nativeIDs = Set(nativeTargets.map { $0.0.id })
        let localTargets = targets.filter { !nativeIDs.contains($0.id) }

        for chat in localTargets { forget(chat) }
        if !localTargets.isEmpty {
            for chat in localTargets {
                chat.hasUnreadReply = false
                onChatRead?(chat.id)
            }
            let localIDs = Set(localTargets.map(\.id))
            let remaining = chats.filter { !localIDs.contains($0.id) }
            if remaining.isEmpty {
                let fallback = Conversation("新聊天", current.agent, project: nil)
                chats = [fallback]
                current = fallback
            } else {
                chats = remaining
                if localIDs.contains(current.id) {
                    current = remaining[0]
                }
            }
            persistUnreadStates()
            onAttentionStateChanged?()
        }

        if !nativeTargets.isEmpty, let onArchiveNative {
            Task { [weak self] in
                guard let self else { return }
                for (chat, native) in nativeTargets {
                    await self.archiveNativeChat(chat, native: native, handler: onArchiveNative)
                }
            }
        }
    }

    @discardableResult
    func unarchiveLocalChat(id: String) -> Conversation? {
        let restoredRecord: ChatRecord?
        if let database {
            do {
                restoredRecord = try database.unarchiveChat(id: id)
                reloadArchivedLocalChats()
            } catch {
                storageError = "无法取消归档聊天。\(error)"
                return nil
            }
        } else if let idx = archivedLocalChats.firstIndex(where: { $0.chat.id == id }) {
            restoredRecord = archivedLocalChats.remove(at: idx).chat
        } else {
            restoredRecord = nil
        }
        guard let record = restoredRecord, let chat = Self.restore(record) else { return nil }
        if let native = chat.native {
            hiddenSessions[chat.agent]?.remove(native.sessionId)
            if chat.project == nil {
                let canonical = canonicalPath(native.cwd)
                if let matched = workspaceProjects.first(where: { canonicalPath($0.path) == canonical }) {
                    chat.project = matched.name
                    persist(chat)
                }
            }
        }
        chats.removeAll { existing in
            existing.id == chat.id || (
                existing.agent == chat.agent
                && chat.native != nil
                && existing.native?.sessionId == chat.native?.sessionId
            )
        }
        let insertIndex = chats.firstIndex { $0.native != nil } ?? chats.endIndex
        chats.insert(chat, at: insertIndex)
        return chat
    }

    @discardableResult
    func unarchiveNativeChat(_ entry: HistoryEntry, for agent: Agent) async throws -> Conversation? {
        guard let onUnarchiveNative else {
            throw HistoryError.Unavailable(message: "未连接到 \(agent.rawValue) ACP 引擎。")
        }
        try await onUnarchiveNative(agent, entry.native)
        hiddenSessions[agent]?.remove(entry.native.sessionId)
        if let provider = agent.provider {
            try? database?.unarchiveNativeId(provider: provider, sessionId: entry.native.sessionId)
            reloadArchivedLocalChats()
        }
        try mergeHistory([entry], for: agent)
        return chats.first { $0.agent == agent && $0.native?.sessionId == entry.native.sessionId }
    }

    func removeProject(_ name: String) {
        for chat in chats where chat.project == name {
            chat.hasUnreadReply = false
            onChatRead?(chat.id)
            forget(chat)
        }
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
        persistUnreadStates()
        onAttentionStateChanged?()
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

    func bindWorkspace(_ directory: URL, to chat: Conversation) {
        guard let root = WorkspaceFileLink.canonicalWorkspaceRoot(directory.path) else {
            storageError = "请选择可读取的项目文件夹，不能绑定磁盘根目录。"
            return
        }
        if let name = chat.project, workspaceProjects.contains(where: { $0.name == name }) {
            relocateProject(name, to: root)
        } else {
            let existing = workspaceProjects.first { canonicalPath($0.path) == root.path }
            addProject(existing.map { URL(fileURLWithPath: $0.path) } ?? root)
            guard let match = workspaceProjects.first(where: { canonicalPath($0.path) == root.path }) else { return }
            if match.directoryMissing { relocateProject(match.name, to: root) }
            chat.project = match.name
            sidebarOrder.removeAll { $0 == .chat(chat.id) }
            saveSidebarLayout()
            persist(chat)
        }
    }

    func relocateProject(_ name: String, to directory: URL) {
        guard let idx = workspaceProjects.firstIndex(where: { $0.name == name }) else { return }
        workspaceProjects[idx].path = directory.standardizedFileURL.path
        workspaceProjects[idx].directoryMissing = false
        saveSidebarLayout()
    }

    func updateCatalog(_ input: SessionCatalog, for agent: Agent, isAuthoritative: Bool = true) {
        var catalog = input
        if agent == .pi { catalog.availableCommands = [] }
        guard !catalog.models.isEmpty
            || !catalog.thoughtLevels.isEmpty
            || !catalog.speeds.isEmpty
            || !catalog.modes.isEmpty
            || !catalog.availableCommands.isEmpty else { return }
        catalogErrors[agent] = nil
        let resolved: SessionCatalog
        if isAuthoritative || agentCatalogs[agent] == nil {
            var next = catalog
            if !isAuthoritative,
               let activeId = next.currentModelId,
               let idx = next.models.firstIndex(where: { $0.id == activeId }),
               next.models[idx].effort == nil,
               (!next.thoughtLevels.isEmpty || !next.models.isEmpty) {
                next.models[idx].effort = ModelEffort(
                    current: next.currentThoughtLevel,
                    levels: next.thoughtLevels
                )
            }
            if !isAuthoritative,
               let activeId = next.currentModelId,
               let idx = next.models.firstIndex(where: { $0.id == activeId }),
               next.models[idx].speed == nil,
               (!next.speeds.isEmpty || next.currentSpeed != nil) {
                next.models[idx].speed = ModelEffort(
                    current: next.currentSpeed,
                    levels: next.speeds
                )
            }
            resolved = next
        } else {
            resolved = Self.mergeSessionCatalog(existing: agentCatalogs[agent]!, incoming: catalog)
        }
        agentCatalogs[agent] = resolved
        let preferredModel = preferredDefaultModelId?(agent)
        let preferredThought = preferredDefaultThoughtLevel?(agent)
        let preferredSpeed = preferredDefaultSpeed?(agent)
        let preferredMode = preferredDefaultModeId?(agent)
        for chat in chats where chat.agent == agent {
            if chat.native == nil && chat.blocks.isEmpty {
                chat.applyCatalogDefaults(
                    resolved,
                    preferredModelId: preferredModel,
                    preferredThoughtLevel: preferredThought,
                    preferredSpeed: preferredSpeed,
                    preferredModeId: preferredMode,
                    onlyIfUnset: true
                )
            } else if agent == .agy,
                      chat.model != agent.defaultModel,
                      (chat.modelId == nil || !resolved.models.contains(where: { $0.id == chat.modelId })),
                      let migrated = resolved.resolveAntigravitySelection(
                          modelId: chat.modelId,
                          modelName: chat.model,
                          thoughtLevel: chat.thoughtLevel
                      ) {
                chat.modelId = migrated.modelId
                chat.model = migrated.modelName
                chat.thoughtLevel = migrated.thoughtLevel
                chat.thoughtLevelName = migrated.thoughtLevelName
            }
            if let speedVal = chat.speed {
                let speedLevels = resolved.speedOptions(for: chat.modelId).levels
                if let speedLabel = speedLevels.first(where: { $0.value == speedVal })?.name {
                    chat.speedName = speedLabel
                }
            }
            if let modeId = chat.modeId, let rawName = resolved.modes.first(where: { $0.id == modeId })?.name {
                chat.modeName = rawName
            }
        }
    }

    private static func mergeSessionCatalog(
        existing: SessionCatalog,
        incoming: SessionCatalog
    ) -> SessionCatalog {
        var merged = existing
        if merged.modelConfigId == nil { merged.modelConfigId = incoming.modelConfigId }
        if merged.currentModelId == nil { merged.currentModelId = incoming.currentModelId }
        if merged.thoughtConfigId == nil { merged.thoughtConfigId = incoming.thoughtConfigId }
        if merged.currentThoughtLevel == nil && merged.thoughtLevels.isEmpty {
            merged.currentThoughtLevel = incoming.currentThoughtLevel
            merged.thoughtLevels = incoming.thoughtLevels
        }
        if merged.speedConfigId == nil { merged.speedConfigId = incoming.speedConfigId }
        if merged.currentSpeed == nil && merged.speeds.isEmpty {
            merged.currentSpeed = incoming.currentSpeed
            merged.speeds = incoming.speeds
        }
        if merged.modeConfigId == nil { merged.modeConfigId = incoming.modeConfigId }
        if merged.currentModeId == nil { merged.currentModeId = incoming.currentModeId }
        if merged.modes.isEmpty && !incoming.modes.isEmpty {
            merged.modes = incoming.modes
        }
        if merged.availableCommands.isEmpty && !incoming.availableCommands.isEmpty {
            merged.availableCommands = incoming.availableCommands
        }
        if merged.models.isEmpty {
            merged.models = incoming.models
        } else if !incoming.models.isEmpty {
            let existingIndex = Dictionary(uniqueKeysWithValues: merged.models.enumerated().map { ($1.id, $0) })
            for model in incoming.models {
                if let idx = existingIndex[model.id] {
                    if merged.models[idx].effort == nil, let effort = model.effort {
                        merged.models[idx].effort = effort
                    }
                    if merged.models[idx].speed == nil, let speed = model.speed {
                        merged.models[idx].speed = speed
                    }
                } else {
                    merged.models.append(model)
                }
            }
        }
        if let activeId = incoming.currentModelId,
           let idx = merged.models.firstIndex(where: { $0.id == activeId }),
           merged.models[idx].effort == nil,
           (!incoming.thoughtLevels.isEmpty || !incoming.models.isEmpty) {
            merged.models[idx].effort = ModelEffort(
                current: incoming.currentThoughtLevel,
                levels: incoming.thoughtLevels
            )
        }
        if let activeId = incoming.currentModelId,
           let idx = merged.models.firstIndex(where: { $0.id == activeId }),
           merged.models[idx].speed == nil,
           (!incoming.speeds.isEmpty || incoming.currentSpeed != nil) {
            merged.models[idx].speed = ModelEffort(
                current: incoming.currentSpeed,
                levels: incoming.speeds
            )
        }
        return merged
    }

    func applyPreferredDefaultModel(for agent: Agent, updateModes: Bool = false) {
        guard let catalog = agentCatalogs[agent] else { return }
        let preferredModel = preferredDefaultModelId?(agent)
        let preferredThought = preferredDefaultThoughtLevel?(agent)
        let preferredSpeed = preferredDefaultSpeed?(agent)
        let preferredMode = preferredDefaultModeId?(agent)
        for chat in chats where chat.agent == agent && chat.native == nil && chat.blocks.isEmpty {
            chat.applyCatalogDefaults(
                catalog,
                preferredModelId: preferredModel,
                preferredThoughtLevel: preferredThought,
                preferredSpeed: preferredSpeed,
                preferredModeId: preferredMode,
                onlyIfUnset: false,
                resetMode: updateModes
            )
        }
    }

    func selectAgent(_ agent: Agent) {
        guard !current.running, !current.waiting, agent != current.agent else { return }
        if current.blocks.isEmpty && current.native == nil {
            onChangingAgent?(current)
            current.agent = agent
            current.model = agent.defaultModel
            current.modelId = nil
            current.thoughtLevel = nil
            current.thoughtLevelName = nil
            current.speed = nil
            current.speedName = nil
            current.modeId = nil
            current.modeName = nil
            current.modelFallbackPrompt = nil
            current.availableCommands = []
            current.piCommandScope = nil
            current.piCommandRequest = nil
            current.piNotices = []
            current.piEnvironment = nil
            if let catalog = agentCatalogs[agent] {
                current.applyCatalogDefaults(
                    catalog,
                    preferredModelId: preferredDefaultModelId?(agent),
                    preferredThoughtLevel: preferredDefaultThoughtLevel?(agent),
                    preferredSpeed: preferredDefaultSpeed?(agent),
                    preferredModeId: preferredDefaultModeId?(agent),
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
        createChat(project: nil, agent: agent)
    }

    func newChat(in project: String, agent: Agent? = nil) {
        let isNewProject = !workspaceProjects.contains { $0.name == project }
        if isNewProject { workspaceProjects.append(WorkspaceProject(name: project)) }
        if expandedProjects.insert(project).inserted || isNewProject { saveSidebarLayout() }
        createChat(project: project, agent: agent)
    }

    private func createChat(project: String?, agent: Agent?) {
        let chosenAgent = agent ?? preferredDefaultAgent?() ?? current.agent
        let created = Conversation("新聊天", chosenAgent, project: project)
        created.localCreationTime = Date().timeIntervalSince1970
        if let catalog = agentCatalogs[chosenAgent] {
            created.applyCatalogDefaults(
                catalog,
                preferredModelId: preferredDefaultModelId?(chosenAgent),
                preferredThoughtLevel: preferredDefaultThoughtLevel?(chosenAgent),
                preferredSpeed: preferredDefaultSpeed?(chosenAgent),
                preferredModeId: preferredDefaultModeId?(chosenAgent),
                onlyIfUnset: false
            )
        }
        current = created
        chats.insert(created, at: 0)
        query = ""
    }

    static func forkedTitle(from sourceTitle: String) -> String {
        let trimmed = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "新聊天" : trimmed
        if base.hasSuffix("（分叉）") {
            return base
        }
        return "\(base)（分叉）"
    }

    @discardableResult
    func insertForkedChat(
        from source: Conversation,
        native: NativeSession,
        blocks: [Block],
        draft: String = "",
        files: [String] = [],
        catalog: SessionCatalog? = nil
    ) -> Conversation {
        let title = Self.forkedTitle(from: source.title)
        let forked = Conversation(
            title,
            source.agent,
            blocks,
            project: source.project,
            model: source.model,
            modelId: source.modelId,
            thoughtLevel: source.thoughtLevel,
            thoughtLevelName: source.thoughtLevelName,
            speed: source.speed,
            speedName: source.speedName,
            modeId: source.modeId,
            modeName: source.modeName,
            origin: .active
        )
        forked.native = native
        forked.canFork = true
        forked.localCreationTime = Date().timeIntervalSince1970
        forked.lastReplyAt = blocks.isEmpty ? nil : Date().timeIntervalSince1970
        forked.draft = draft
        forked.files = files
        if source.agent != .pi { forked.availableCommands = source.availableCommands }
        if let catalog {
            updateCatalog(catalog, for: source.agent, isAuthoritative: false)
            forked.applyCatalogDefaults(catalog, onlyIfUnset: true)
        }
        if let project = source.project, expandedProjects.insert(project).inserted {
            saveSidebarLayout()
        }
        chats.insert(forked, at: 0)
        current = forked
        query = ""
        persist(forked)
        return forked
    }
}
