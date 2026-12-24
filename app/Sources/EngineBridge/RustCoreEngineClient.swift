import Foundation
import SololabCore

/// Routes by conversation owner, never by the currently visible picker.
@MainActor final class RustCoreEngineClient: CoreEngineClient {
    let browser: BrowserAccess
    private var clients: [Agent: AgentConnection]
    private var pendingEndpointReloads: [Agent: URL?] = [:]
    var configuredAgents: [Agent] { Agent.allCases.filter { clients[$0] != nil } }
    var onTurnWillStart: ((Conversation) -> Void)?
    var onReplyCompleted: ((Conversation, Bool) -> Void)?
    var onActionRequired: ((Conversation, PendingDecision) -> Void)?
    var onDecisionResolved: ((Conversation, UInt64) -> Void)?
    private var starting = false
    private weak var store: WorkbenchStore?

    convenience init(store: WorkbenchStore, executable: URL? = nil) {
        if let executable {
            self.init(store: store, endpoints: [.agy: executable])
        } else {
            self.init(store: store, endpoints: Dictionary(uniqueKeysWithValues: Agent.allCases.map { ($0, nil) }))
        }
    }

    init(store: WorkbenchStore, endpoints: [Agent: URL?]) {
        self.store = store
        var connections: [Agent: AgentConnection] = [:]
        for (agent, url) in endpoints {
            guard let provider = agent.provider else { continue }
            let connection = AgentConnection(store: store, agent: agent,
                core: Engine(executable: url?.path, provider: provider))
            connections[agent] = connection
        }
        clients = connections
        browser = BrowserAccess(store: store, engines: connections.mapValues { $0.core })
        store.onChangingAgent = { [weak browser] chat in
            chat.attachmentCheckID = nil
            chat.attachmentConfirmation = nil
            chat.composerNotice = nil
            browser?.revoke(chat)
        }
        for connection in connections.values {
            wireCallbacks(for: connection)
        }
        store.onRemoveChat = { [weak self] id in
            self?.clients.values.forEach { $0.close(id) }
            self?.browser.refresh()
        }
        store.onArchiveNative = { [weak self] agent, chatID, native in
            guard let self else {
                throw HistoryError.Unavailable(message: "ACP 引擎已释放。")
            }
            try await self.archiveNativeSession(chatID: chatID, native: native, for: agent)
        }
        store.onUnarchiveNative = { [weak self] agent, native in
            guard let self else {
                throw HistoryError.Unavailable(message: "ACP 引擎已释放。")
            }
            try await self.unarchiveNativeSession(native, for: agent)
        }
    }

    func loadPiCommands(in chat: Conversation) async {
        guard chat.agent == .pi, chat.native == nil, !chat.running,
              let connection = clients[.pi], let store else { return }
        let path = chat.project.flatMap { name in store.workspaceProjects.first { $0.name == name }?.path }
        guard chat.project == nil || path != nil else { return }
        let scope = path ?? ""
        guard chat.piCommandScope != scope else { return }
        chat.availableCommands = []
        let request = UUID()
        chat.piCommandRequest = request
        defer { if chat.piCommandRequest == request { chat.piCommandRequest = nil } }
        let result = await Task.detached(priority: .userInitiated) { [core = connection.core] in
            Result { try core.discoverPiCommands(cwd: path.map { ($0 as NSString).expandingTildeInPath }) }
        }.value
        guard !Task.isCancelled, clients[.pi] === connection, chat.piCommandRequest == request,
              chat.agent == .pi, !chat.running, chat.native == nil,
              store.chats.contains(where: { $0 === chat }) else { return }
        switch result {
        case .success(let commands):
            chat.availableCommands = commands
            chat.piCommandScope = scope
        case .failure(let error):
            if case HistoryError.Unavailable(let message) = error {
                chat.composerNotice = "未能读取 Pi 命令。\(message)"
            }
        }
    }

    func resolveModel(_ id: String, for agent: Agent) async throws -> ModelOption {
        guard let connection = clients[agent], let store,
              let model = store.agentCatalogs[agent]?.models.first(where: { $0.id == id }) else {
            throw HistoryError.Unavailable(message: "模型目录已更改，请重新选择。")
        }
        if model.effort != nil { return model }
        let resolved = try await Task.detached(priority: .userInitiated) { [core = connection.core] in
            try core.discoverModel(modelId: id)
        }.value
        guard clients[agent] === connection,
              let index = store.agentCatalogs[agent]?.models.firstIndex(where: { $0.id == id }) else {
            throw HistoryError.Unavailable(message: "连接已更新，请重新选择模型。")
        }
        store.agentCatalogs[agent]?.models[index] = resolved
        return resolved
    }

    private func wireCallbacks(for connection: AgentConnection) {
        connection.refreshBrowser = { [weak browser] in browser?.refresh() }
        connection.onTurnWillStart = { [weak self] chat in
            self?.onTurnWillStart?(chat)
        }
        connection.onReplyCompleted = { [weak self] chat, succeeded in
            self?.onReplyCompleted?(chat, succeeded)
            self?.applyDeferredReloadIfIdle(for: chat.agent)
        }
        connection.onActionRequired = { [weak self] chat, decision in
            self?.onActionRequired?(chat, decision)
        }
        connection.onDecisionResolved = { [weak self] chat, token in
            self?.onDecisionResolved?(chat, token)
        }
    }

    private func isAgentBusy(_ agent: Agent) -> Bool {
        store?.chats.contains { $0.agent == agent && ($0.running || $0.waiting || $0.syncing) } == true
    }

    private func applyDeferredReloadIfIdle(for agent: Agent) {
        guard let pendingURL = pendingEndpointReloads[agent], !isAgentBusy(agent) else { return }
        pendingEndpointReloads.removeValue(forKey: agent)
        Task { [weak self] in
            _ = await self?.reloadEndpoint(pendingURL, for: agent)
        }
    }

    func hasWarmLink(for chat: Conversation) -> Bool {
        clients[chat.agent]?.hasWarmLink(id: chat.id) ?? false
    }

    func releaseSession(_ chat: Conversation) {
        clients[chat.agent]?.releaseSession(id: chat.id)
    }

    func releaseIdleSessions() {
        clients.values.forEach { $0.releaseIdleSessions() }
    }

    func canSteer(for chat: Conversation) -> Bool {
        clients[chat.agent]?.canSteer(id: chat.id) ?? false
    }

    func cancelSubagent(_ childSessionID: String, in chat: Conversation) {
        clients[chat.agent]?.cancelSubagent(childSessionID, in: chat)
    }

    func activeBackgroundTasks(for chat: Conversation) -> [AcpBackgroundTask] {
        clients[chat.agent]?.activeBackgroundTasks(id: chat.id) ?? []
    }

    func stopBackgroundTask(_ taskID: String, in chat: Conversation) async -> Bool {
        await clients[chat.agent]?.stopBackgroundTask(taskID, id: chat.id) ?? false
    }

    func rewindAndEdit(
        fromPromptBlockAt blockIndex: Int,
        cursorID: String,
        in chat: Conversation
    ) async -> String? {
        guard let client = clients[chat.agent] else {
            return "当前会话没有可用的 ACP 连接。"
        }
        return await client.rewindAndEdit(fromPromptBlockAt: blockIndex, cursorID: cursorID, in: chat)
    }

    func forkSession(
        from chat: Conversation,
        upToBlockCount: Int,
        cursorID: String?,
        prefillDraft: (text: String, files: [String])?
    ) async -> String? {
        guard let client = clients[chat.agent] else {
            return "当前会话没有可用的 ACP 连接。"
        }
        return await client.forkSession(
            from: chat,
            upToBlockCount: upToBlockCount,
            cursorID: cursorID,
            prefillDraft: prefillDraft
        )
    }

    func probeEndpoint(for agent: Agent) async -> EndpointProbe {
        guard let client = clients[agent] else {
            return EndpointProbe(
                health: .missingBinary,
                executablePath: nil,
                agentName: nil,
                agentVersion: nil,
                capabilities: [],
                detail: "尚未接入 ACP"
            )
        }
        return await client.probeEndpoint()
    }

    @discardableResult
    func reloadEndpoint(_ executableURL: URL?, for agent: Agent) async -> (probe: EndpointProbe, deferred: Bool) {
        guard let store, let provider = agent.provider else {
            return (
                EndpointProbe(
                    health: .missingBinary,
                    executablePath: nil,
                    agentName: nil,
                    agentVersion: nil,
                    capabilities: [],
                    detail: "尚未接入 ACP"
                ),
                false
            )
        }
        if isAgentBusy(agent) {
            pendingEndpointReloads[agent] = executableURL
            let path = executableURL?.path
            let previewProbe = await Task.detached(priority: .userInitiated) {
                Engine(executable: path, provider: provider).probeEndpoint()
            }.value
            return (previewProbe, true)
        }

        pendingEndpointReloads.removeValue(forKey: agent)
        for chat in store.chats where chat.agent == agent && browser.owns(chat) {
            browser.revoke(chat)
        }
        clients[agent]?.shutdown()

        let nextCore = Engine(executable: executableURL?.path, provider: provider)
        let connection = AgentConnection(store: store, agent: agent, core: nextCore)
        wireCallbacks(for: connection)
        clients[agent] = connection
        browser.updateEngine(nextCore, for: agent)

        if agent == .pi {
            for chat in store.chats where chat.agent == .pi {
                chat.piCommandRequest = nil
                chat.piCommandScope = nil
                chat.availableCommands = []
                chat.piEnvironment = nil
                chat.piNotices = []
                chat.syncedAt = nil
            }
        }
        store.agentCatalogs.removeValue(forKey: agent)
        store.catalogErrors.removeValue(forKey: agent)
        store.historyErrors.removeValue(forKey: agent)

        let probe = await connection.probeEndpoint()
        if probe.health == .ready {
            await connection.reloadCatalogAndHistory()
        } else if let detail = probe.detail, !detail.isEmpty {
            store.historyErrors[agent] = detail
        }
        return (probe, false)
    }

    func send(_ chat: Conversation) { clients[chat.agent]?.handleDraft(.send, in: chat) }
    func confirmPiAttachments(_ confirmation: PiAttachmentConfirmation, in chat: Conversation) {
        guard chat.attachmentConfirmation?.id == confirmation.id else { return }
        chat.attachmentConfirmation = nil
        guard chat.agent == .pi, let client = clients[.pi], client.id == confirmation.connectionID,
              chat.draft == confirmation.draft, chat.files == confirmation.files,
              !chat.isComposerLocked, !chat.syncing, !chat.requestingBrowser else {
            chat.composerNotice = "草稿或连接已变化，请重新确认附件。"
            return
        }
        // Send the exact preview. Never read text files again after consent.
        chat.draft = confirmation.review.text
        chat.files = confirmation.review.imagePaths
        client.performDraft(confirmation.action, in: chat)
    }
    func submitAnswers(_ text: String, in chat: Conversation) {
        guard let connection = clients[chat.agent] else {
            chat.blocks.append(.note("当前会话没有可用的 ACP 连接。"))
            return
        }
        connection.submitAnswers(text, in: chat)
    }
    func enqueue(_ chat: Conversation) { clients[chat.agent]?.handleDraft(.enqueue, in: chat) }
    func interject(_ chat: Conversation) { clients[chat.agent]?.handleDraft(.interject, in: chat) }
    func interjectQueued(_ promptID: UUID, in chat: Conversation) {
        clients[chat.agent]?.interjectQueued(promptID, in: chat)
    }
    func sendQueuedNow(_ promptID: UUID, in chat: Conversation) {
        clients[chat.agent]?.sendQueuedNow(promptID, in: chat)
    }
    func sendNextQueued(in chat: Conversation) {
        clients[chat.agent]?.sendNextQueued(in: chat)
    }
    func stop(_ chat: Conversation) { clients[chat.agent]?.stop(chat) }
    func answer(_ reply: DecisionReply, in chat: Conversation) { clients[chat.agent]?.answer(reply, in: chat) }
    func answer(_ choice: String, in chat: Conversation) {
        guard case let .pendingDecision(pending) = chat.blocks.last,
              let option = pending.options.first(where: { $0.label == choice }) else { return }
        answer(DecisionReply(token: pending.token, optionId: option.optionId), in: chat)
    }
    func sync(_ chat: Conversation, checkAccess: Bool = false) async {
        let agent = chat.agent
        await clients[agent]?.sync(chat, checkAccess: checkAccess)
        applyDeferredReloadIfIdle(for: agent)
    }

    func start(
        autoSync: Bool,
        onCatalogReady: (@MainActor (Agent) async -> Void)? = nil,
        onAgentUnavailable: (@MainActor (Agent, String) -> Void)? = nil,
        beforeFinish: (@MainActor () async -> Void)? = nil
    ) async {
        guard let store, store.launchStatus != nil, !starting else { return }
        starting = true
        store.launch = LaunchProgress(
            agents: Set(clients.keys),
            autoSync: autoSync,
            prefetchQuota: onCatalogReady != nil
        )
        defer {
            starting = false
            store.launch = nil
        }
        let tasks = clients.values.map { client in
            Task {
                await client.start(
                    autoSync: autoSync,
                    onCatalogReady: onCatalogReady,
                    onAgentUnavailable: onAgentUnavailable
                )
            }
        }
        for task in tasks { await task.value }
        await beforeFinish?()
    }

    func synchronizeRecent() async {
        let tasks = clients.values.map { client in
            Task { await client.synchronizeRecent() }
        }
        for task in tasks { await task.value }
    }

    func accountQuota(for agent: Agent) async throws -> [QuotaPool] {
        guard let client = clients[agent] else {
            throw HistoryError.Unavailable(message: "尚未接入 ACP")
        }
        return try await client.accountQuota()
    }

    func history(for agent: Agent = .agy) async throws -> [HistoryEntry] {
        try await clients[agent]?.history() ?? []
    }

    func archivedHistory(for agent: Agent) async throws -> [HistoryEntry] {
        guard let client = clients[agent] else {
            throw HistoryError.Unavailable(message: "尚未接入 ACP")
        }
        return try await client.archivedHistory()
    }

    func archiveNativeSession(chatID: UUID, native: NativeSession, for agent: Agent) async throws {
        guard let client = clients[agent] else {
            throw HistoryError.Unavailable(message: "尚未接入 ACP")
        }
        try await client.archiveSession(chatID: chatID, sessionID: native.sessionId)
    }

    func unarchiveNativeSession(_ native: NativeSession, for agent: Agent) async throws {
        guard let client = clients[agent] else {
            throw HistoryError.Unavailable(message: "尚未接入 ACP")
        }
        try await client.unarchiveSession(sessionID: native.sessionId)
    }

    func readArchivedHistory(_ native: NativeSession, for agent: Agent) async throws -> [Block] {
        guard let client = clients[agent] else {
            throw HistoryError.Unavailable(message: "尚未接入 ACP")
        }
        return try await client.readArchived(native)
    }

    func recoverOriginalPiSession(_ chat: Conversation) async {
        guard chat.agent == .pi, chat.piBranchStatus == .awaitingRecovery else { return }
        await clients[.pi]?.sync(chat, recoverPiBranch: true)
        applyDeferredReloadIfIdle(for: .pi)
    }

    func refreshPiBranches(in chat: Conversation) async {
        guard chat.agent == .pi, chat.piBranchStatus == .awaitingRecovery, !chat.syncing,
              !chat.running, let native = chat.native, let store, let client = clients[.pi] else { return }
        chat.syncing = true
        defer {
            chat.syncing = false
            applyDeferredReloadIfIdle(for: .pi)
        }
        let entries = await client.refreshSidebar()
        guard !Task.isCancelled, clients[.pi] === client, chat.native == native else { return }
        chat.syncError = nil
        if let reason = store.historyErrors[.pi] {
            chat.piBranchNotice = reason
            return
        }
        if let project = chat.project, !store.isProjectExpanded(project) { store.toggleProject(project) }
        chat.piBranchNotice = entries.contains { $0.native.cwd == native.cwd && $0.native.sessionId != native.sessionId }
            ? "侧栏已刷新。请选择需要继续的会话，当前记录仍保留在这里。"
            : "未找到同目录的其他会话。树内切换可能沿用原 ID，可从原分支同步。"
    }

    func refreshSidebar(for agent: Agent = .agy) async {
        await clients[agent]?.refreshSidebar()
    }

    func shutdown() {
        if let store {
            for chat in store.chats where chat.running || chat === store.current { store.persist(chat) }
        }
        browser.shutdown()
        clients.values.forEach { $0.shutdown() }
    }
}

/// The provider owns its ACP catalog, revision cache, turn observers and approval tokens.
@MainActor private final class AgentConnection {
    let id = UUID()
    private let agent: Agent
    private var refreshing = false
    let core: Engine
    var refreshBrowser: (() -> Void)?
    private weak var store: WorkbenchStore?
    private var observers: [UUID: Task<Void, Never>] = [:]
    private var versions: [String: HistoryEntry] = [:]
    private var synchronizing = false
    private var closed = false
    private var decisions: [UUID: UInt64] = [:]
    private var stoppedByUser: Set<UUID> = []
    var onTurnWillStart: ((Conversation) -> Void)?
    var onReplyCompleted: ((Conversation, Bool) -> Void)?
    var onActionRequired: ((Conversation, PendingDecision) -> Void)?
    var onDecisionResolved: ((Conversation, UInt64) -> Void)?

    init(store: WorkbenchStore, agent: Agent, core: Engine) {
        self.store = store
        self.agent = agent
        self.core = core
    }

    func accountQuota() async throws -> [QuotaPool] {
        try await Task.detached(priority: .userInitiated) { [core] in
            try core.accountQuota()
        }.value
    }

    func close(_ id: UUID) {
        observers.removeValue(forKey: id)?.cancel()
        decisions[id] = nil
        stoppedByUser.remove(id)
        core.close(id: id.uuidString)
    }

    func hasWarmLink(id: UUID) -> Bool {
        core.hasWarmLink(id: id.uuidString)
    }

    func releaseSession(id: UUID) {
        core.releaseSession(id: id.uuidString)
    }

    func releaseIdleSessions() {
        core.releaseIdleSessions()
    }

    func canSteer(id: UUID) -> Bool {
        core.canSteer(id: id.uuidString)
    }

    func cancelSubagent(_ childSessionID: String, in chat: Conversation) {
        guard chat.agent == agent, chat.running else { return }
        _ = core.cancelSubagent(id: chat.id.uuidString, childSessionId: childSessionID)
    }

    func activeBackgroundTasks(id: UUID) -> [AcpBackgroundTask] {
        core.activeBackgroundTasks(id: id.uuidString)
    }

    func stopBackgroundTask(_ taskID: String, id: UUID) async -> Bool {
        let chatID = id.uuidString
        return await Task.detached(priority: .userInitiated) { [core] in
            core.stopBackgroundTask(id: chatID, taskId: taskID)
        }.value
    }

    func rewindAndEdit(
        fromPromptBlockAt blockIndex: Int,
        cursorID: String,
        in chat: Conversation
    ) async -> String? {
        guard !closed, chat.agent == agent else { return "会话连接不可用。" }
        guard !chat.running, !chat.waiting, !chat.syncing, !chat.isComposerLocked else {
            return "请先等待当前会话空闲后再执行回退。"
        }
        guard let native = chat.native else {
            return "该会话尚未建立远端记录，无需回退。"
        }
        guard blockIndex >= 0, blockIndex < chat.blocks.count,
              case let .prompt(promptText, _, localPaths, _) = chat.blocks[blockIndex] else {
            return "未定位到需要回退的历史提问。"
        }
        let chatID = chat.id.uuidString
        do {
            try await Task.detached(priority: .userInitiated) { [core] in
                try core.rewindSession(id: chatID, native: native, cursorId: cursorID)
            }.value
        } catch {
            return Self.historyFailureReason(error)
        }
        guard !closed, chat.native == native, !chat.running else {
            return "会话状态已变更，请刷新后重试。"
        }
        if blockIndex < chat.blocks.count {
            chat.blocks.removeSubrange(blockIndex...)
        }
        chat.draft = promptText
        if !localPaths.isEmpty {
            chat.files = localPaths
        }
        chat.syncedAt = nil
        chat.syncError = nil
        versions[native.sessionId] = nil
        chat.bumpRevision()
        store?.persist(chat)
        return nil
    }

    func forkSession(
        from chat: Conversation,
        upToBlockCount: Int,
        cursorID: String?,
        prefillDraft: (text: String, files: [String])?
    ) async -> String? {
        guard !closed, chat.agent == agent else { return "会话连接不可用。" }
        guard !chat.running, !chat.waiting, !chat.syncing else {
            return "请先等待当前会话空闲后再执行分叉。"
        }
        guard let native = chat.native else {
            return "该会话尚未建立远端记录，无法分叉。"
        }
        let forked: ForkedSession
        do {
            forked = try await Task.detached(priority: .userInitiated) { [core] in
                try core.forkSession(native: native, cursorId: cursorID)
            }.value
        } catch {
            return Self.historyFailureReason(error)
        }
        guard !closed else { return "引擎已关闭。" }
        let safeLimit = max(0, min(upToBlockCount, chat.blocks.count))
        let prefixBlocks = chat.blocks.prefix(safeLimit).compactMap { block -> Block? in
            if case .pendingDecision = block { return nil }
            if case var .tool(item) = block {
                item.browserFailure = nil
                if var sub = item.subagent {
                    sub.canCancel = false
                    item.subagent = sub
                }
                return .tool(item)
            }
            return block
        }
        store?.insertForkedChat(
            from: chat,
            native: forked.native,
            blocks: prefixBlocks,
            draft: prefillDraft?.text ?? "",
            files: prefillDraft?.files ?? [],
            catalog: forked.catalog
        )
        return nil
    }

    func probeEndpoint() async -> EndpointProbe {
        await Task.detached(priority: .userInitiated) { [core] in
            core.probeEndpoint()
        }.value
    }

    func reloadCatalogAndHistory() async {
        guard !closed else { return }
        _ = await refreshSidebar()
        guard !closed else { return }
        await discoverModels()
    }

    func submitAnswers(_ text: String, in chat: Conversation) {
        if chat.running, !chat.waiting, core.steer(id: chat.id.uuidString, text: text, files: []) {
            stoppedByUser.remove(chat.id)
            store?.markChatRead(chat)
            return
        }
        if submit(text: text, rawDraft: text, files: [], in: chat, clearsDraft: false) {
            stoppedByUser.remove(chat.id)
        }
    }

    func handleDraft(_ action: DraftAction, in chat: Conversation) {
        guard !closed, !chat.syncing, !chat.isComposerLocked, chat.agent == agent,
              chat.attachmentCheckID == nil, chat.attachmentConfirmation == nil else { return }
        chat.composerNotice = nil
        if agent == .pi, let tip = SkillCatalog.piGuidance(chat.draft, commands: chat.availableCommands) {
            chat.composerNotice = tip
            return
        }
        guard agent == .pi, !chat.files.isEmpty else {
            performDraft(action, in: chat)
            return
        }
        let check = UUID()
        let draft = chat.draft
        let files = chat.files
        chat.attachmentCheckID = check
        Task { [weak self, weak chat, core] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try core.reviewPiAttachments(text: draft, files: files) }
            }.value
            guard let chat, chat.attachmentCheckID == check else { return }
            chat.attachmentCheckID = nil
            guard let self, !closed, chat.agent == agent, store?.chats.contains(where: { $0 === chat }) == true,
                  chat.draft == draft, chat.files == files else { return }
            switch result {
            case .success(.none):
                performDraft(action, in: chat)
            case .success(.some(let review)):
                chat.attachmentConfirmation = PiAttachmentConfirmation(
                    id: check, connectionID: id, draft: draft, files: files, action: action, review: review
                )
            case .failure(let error):
                chat.composerNotice = Self.historyFailureReason(error)
            }
        }
    }

    func performDraft(_ action: DraftAction, in chat: Conversation) {
        switch action {
        case .send: send(chat)
        case .enqueue: enqueue(chat)
        case .interject: interject(chat)
        }
    }

    func send(_ chat: Conversation) {
        guard !chat.syncing, !chat.isComposerLocked, chat.agent == agent else { return }
        if chat.running || chat.waiting {
            enqueue(chat)
            return
        }
        let rawDraft = chat.draft
        let text = rawDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = chat.files
        guard !text.isEmpty || !files.isEmpty else { return }
        if submit(text: text, rawDraft: rawDraft, files: files, in: chat, clearsDraft: true) {
            stoppedByUser.remove(chat.id)
        }
    }

    func enqueue(_ chat: Conversation) {
        guard !chat.syncing, !chat.isComposerLocked, chat.agent == agent, chat.hasDraftInput else { return }
        if !chat.running && !chat.waiting && chat.pendingInterjection == nil {
            send(chat)
            return
        }
        if chat.enqueueDraft() != nil {
            chat.bumpRevision()
            store?.persist(chat)
        }
    }

    func interject(_ chat: Conversation) {
        guard !chat.syncing, !chat.isComposerLocked, chat.agent == agent, chat.hasDraftInput else { return }
        if !chat.running && !chat.waiting {
            send(chat)
            return
        }
        let text = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = chat.files
        guard !text.isEmpty || !files.isEmpty else { return }
        chat.draft = ""
        chat.files = []
        scheduleInterjection(QueuedPrompt(text: text, files: files), in: chat)
    }

    func interjectQueued(_ promptID: UUID, in chat: Conversation) {
        guard !chat.syncing, !chat.isComposerLocked, chat.agent == agent,
              let index = chat.queuedPrompts.firstIndex(where: { $0.id == promptID }) else { return }
        let item = chat.queuedPrompts.remove(at: index)
        if !chat.running && !chat.waiting {
            if !submit(text: item.text, rawDraft: item.text, files: item.files, in: chat, clearsDraft: false) {
                chat.queuedPrompts.insert(item, at: 0)
            }
            return
        }
        scheduleInterjection(item, in: chat)
    }

    func sendQueuedNow(_ promptID: UUID, in chat: Conversation) {
        if chat.running || chat.waiting {
            interjectQueued(promptID, in: chat)
            return
        }
        guard !chat.syncing, !chat.isComposerLocked, chat.agent == agent,
              let index = chat.queuedPrompts.firstIndex(where: { $0.id == promptID }) else { return }
        let item = chat.queuedPrompts.remove(at: index)
        if !submit(text: item.text, rawDraft: item.text, files: item.files, in: chat, clearsDraft: false) {
            chat.queuedPrompts.insert(item, at: 0)
        }
    }

    func sendNextQueued(in chat: Conversation) {
        guard !chat.running, !chat.waiting, !chat.syncing, !chat.isComposerLocked,
              chat.agent == agent, !chat.queuedPrompts.isEmpty else { return }
        let item = chat.queuedPrompts.removeFirst()
        if !submit(text: item.text, rawDraft: item.text, files: item.files, in: chat, clearsDraft: false) {
            chat.queuedPrompts.insert(item, at: 0)
        }
    }

    private func scheduleInterjection(_ item: QueuedPrompt, in chat: Conversation) {
        if chat.running, !chat.waiting,
           core.steer(id: chat.id.uuidString, text: item.text, files: item.files) {
            stoppedByUser.remove(chat.id)
            store?.markChatRead(chat)
            chat.bumpRevision()
            store?.persist(chat)
            return
        }
        if let existing = chat.pendingInterjection {
            chat.queuedPrompts.insert(existing, at: 0)
        }
        chat.pendingInterjection = item
        stoppedByUser.remove(chat.id)
        chat.bumpRevision()
        store?.persist(chat)
        if chat.running && agent != .pi {
            core.cancel(id: chat.id.uuidString)
        } else if chat.running {
            chat.composerNotice = "当前无法注入插话，已安排在本轮结束后发送。"
        }
    }

    @discardableResult
    private func submit(
        text: String,
        rawDraft: String,
        files: [String],
        in chat: Conversation,
        clearsDraft: Bool
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !files.isEmpty, !chat.running, !chat.syncing, !chat.isComposerLocked,
              !chat.requestingBrowser, !chat.waiting, chat.agent == agent else { return false }
        var directory: String?
        if let project = chat.project {
            guard let folder = store?.workspaceProjects.first(where: { $0.name == project }) else {
                chat.blocks.append(.note("找不到项目目录，请重新选择。"))
                return false
            }
            directory = (folder.path as NSString).expandingTildeInPath
        }
        let id = chat.id
        chat.modelFallbackPrompt = nil
        let activeCatalog = store?.agentCatalogs[agent]
        if agent == .agy, let activeCatalog, !activeCatalog.models.isEmpty {
            if chat.modelId == nil && chat.model == agent.defaultModel {
                chat.fallbackToCatalogDefaultModel(activeCatalog)
            } else if let resolved = activeCatalog.resolveAntigravitySelection(
                modelId: chat.modelId,
                modelName: chat.model,
                thoughtLevel: chat.thoughtLevel
            ) {
                chat.modelId = resolved.modelId
                chat.model = resolved.modelName
                chat.thoughtLevel = resolved.thoughtLevel
                chat.thoughtLevelName = resolved.thoughtLevelName
            } else {
                let fallbackName = activeCatalog.currentModelId.flatMap { id in
                    activeCatalog.models.first { $0.id == id }?.name
                } ?? "默认模型"
                chat.modelFallbackPrompt = "无法确认模型「\(chat.model)」，可一键切回 \(fallbackName) 继续发送。"
                chat.blocks.append(.note("无法确认原会话的模型，请重新选择模型后发送。"))
                if !clearsDraft {
                    chat.restoreInputToDraft(text: rawDraft, files: files)
                }
                chat.bumpRevision()
                store?.persist(chat)
                return false
            }
        } else if agent == .agy, chat.modelId == nil, chat.model != agent.defaultModel {
            chat.modelFallbackPrompt = "无法确认模型「\(chat.model)」，请重新选择模型后发送。"
            chat.blocks.append(.note("无法确认原会话的模型，请重新选择模型后发送。"))
            if !clearsDraft {
                chat.restoreInputToDraft(text: rawDraft, files: files)
            }
            chat.bumpRevision()
            store?.persist(chat)
            return false
        }
        let submittedModel = chat.modelId ?? chat.model
        let level = chat.thoughtLevel.flatMap { value -> String? in
            guard let activeCatalog else { return value }
            let effort = activeCatalog.effort(for: chat.modelId, agent: agent)
            if !effort.levels.isEmpty {
                return effort.levels.contains { $0.value == value } ? value : nil
            }
            if activeCatalog.models.first(where: { $0.id == chat.modelId })?.effort != nil || agent == .agy {
                return nil
            }
            return value
        }
        let speedVal = chat.speed.flatMap { value -> String? in
            guard let activeCatalog else { return value }
            let spec = activeCatalog.speedOptions(for: chat.modelId)
            if !spec.levels.isEmpty {
                return spec.levels.contains { $0.value == value } ? value : nil
            }
            if activeCatalog.models.first(where: { $0.id == chat.modelId })?.speed != nil {
                return nil
            }
            return value
        }
        let turnConfig: TurnConfig? = (chat.modelId != nil || chat.thoughtLevel != nil || speedVal != nil || chat.modeId != nil)
            ? TurnConfig(
                modelConfigId: activeCatalog?.modelConfigId,
                modelId: chat.modelId,
                thoughtConfigId: activeCatalog?.thoughtConfigId,
                thoughtLevel: level,
                speedConfigId: activeCatalog?.speedConfigId,
                speed: speedVal,
                modeConfigId: activeCatalog?.modeConfigId,
                modeId: chat.modeId
            )
            : nil
        onTurnWillStart?(chat)
        if let error = core.submit(id: id.uuidString, directory: directory, text: trimmed, files: files,
            native: chat.native, cached: chat.native == nil ? [] : chat.blocks.compactMap(\.stored),
            config: turnConfig) {
            chat.blocks.append(.note(error))
            return false
        }
        chat.browserReport = nil
        chat.browserBlankPageWarning = false
        var start = chat.blocks.count
        var isEphemeral = files.isEmpty && SkillCatalog.isEphemeralSlashCommand(trimmed, for: agent)
        let names = files.map { URL(fileURLWithPath: $0).lastPathComponent }
        let prompt = Block.prompt(trimmed, names, localPaths: files)
        let suggestedTitle = String((trimmed.isEmpty ? names.first ?? "新聊天" : trimmed).prefix(32))
        chat.origin = .active
        chat.syncedAt = nil
        if let native = chat.native { versions[native.sessionId] = nil }
        if isEphemeral {
            chat.pendingInput = nil
            chat.commandOutput = EphemeralCommandOutput(command: trimmed, text: "", isRunning: true, isError: false)
        } else {
            chat.commandOutput = nil
            chat.pendingInput = (trimmed, files)
            chat.blocks.append(prompt)
        }
        if clearsDraft {
            chat.draft = ""
            chat.files = []
        }
        chat.running = true
        chat.piCommandRequest = nil
        chat.piNotices = []
        chat.lastDiagnostic = nil
        store?.markChatRead(chat)
        chat.bumpRevision()
        store?.persist(chat)
        observers[id] = Task { [weak self, weak chat] in
            var checkpoint = Date.distantPast
            var submitted = false
            var holdQueue = false
            while !Task.isCancelled, let self, let chat {
                if let view = core.takeUpdate(id: id.uuidString) {
                    let changed = view.native != nil && chat.native == nil || submitted != view.submitted
                    submitted = view.submitted
                    if submitted || !view.running { chat.pendingInput = nil }
                    if let native = view.native { chat.native = native }
                    if agent == .pi { chat.piNotices = view.piNotices }
                    if let environment = view.piEnvironment { chat.piEnvironment = environment }
                    if let replay = view.replay {
                        chat.blocks = replay.map(Block.init)
                        start = chat.blocks.count
                    }
                    if var catalog = view.catalog {
                        // A process flag belongs to this chat, never to new chats.
                        if agent == .agy, catalog.currentModeId == Agent.agyFullAccess {
                            catalog.currentModeId = catalog.modes.first { $0.id == "default" }?.id
                        }
                        store?.updateCatalog(catalog, for: agent, isAuthoritative: false)
                    }
                    // A late ACP configuration update must not select a different model for the next turn.
                    if agent != .agy || chat.modelId == nil || chat.modelId == view.modelId {
                        if let model = view.model { chat.model = model }
                        if let modelId = view.modelId { chat.modelId = modelId }
                        if view.thoughtLevel != nil || view.catalog != nil {
                            let levels = (view.catalog?.thoughtLevels.isEmpty == false)
                                ? (view.catalog?.thoughtLevels ?? [])
                                : (store?.agentCatalogs[agent]?.effort(for: chat.modelId, agent: agent).levels ?? [])
                            chat.thoughtLevel = view.thoughtLevel
                            chat.thoughtLevelName = levels.first { $0.value == view.thoughtLevel }?.name ?? view.thoughtLevel
                        }
                        if view.speed != nil || view.catalog != nil {
                            let speedLevels = (view.catalog?.speeds.isEmpty == false)
                                ? (view.catalog?.speeds ?? [])
                                : (store?.agentCatalogs[agent]?.speedOptions(for: chat.modelId).levels ?? [])
                            if let updatedSpeed = view.speed {
                                chat.speed = updatedSpeed
                                chat.speedName = speedLevels.first { $0.value == updatedSpeed }?.name ?? updatedSpeed
                            } else if speedLevels.isEmpty, view.catalog?.currentModelId != nil {
                                chat.speed = nil
                                chat.speedName = nil
                            }
                        }
                    }
                    if let modeId = view.modeId {
                        let modes = view.catalog?.modes ?? store?.agentCatalogs[agent]?.modes ?? []
                        chat.modeId = modeId
                        chat.modeName = modes.first { $0.id == modeId }?.name ?? modeId
                    }
                    if view.canFork {
                        chat.canFork = true
                    }
                    if let usage = view.contextUsage {
                        chat.contextUsage = usage
                    }
                    if view.hasAvailableCommands || !view.availableCommands.isEmpty {
                        chat.availableCommands = view.availableCommands
                    }
                    if let diag = view.diagnostic, !diag.isEmpty {
                        chat.lastDiagnostic = diag
                    }
                    if !view.uninjectedSteers.isEmpty {
                        for uninjected in view.uninjectedSteers.reversed() {
                            let fallbackItem = QueuedPrompt(text: uninjected.text, files: uninjected.files)
                            if !uninjected.retryWhenIdle || stoppedByUser.contains(id) {
                                holdQueue = true
                                chat.queuedPrompts.insert(fallbackItem, at: 0)
                                chat.composerNotice = "未能确认插话是否送达，已暂停队列。请核对回复后再发送。"
                                continue
                            }
                            if let existing = chat.pendingInterjection {
                                chat.queuedPrompts.insert(existing, at: 0)
                            }
                            chat.pendingInterjection = fallbackItem
                        }
                    }
                    if !view.running && view.piBranchChanged {
                        holdQueue = true
                        chat.markPiBranchChange()
                    }
                    // A Pi extension can rename a different branch before the
                    // final ACP history check resolves the active session.
                    if !view.piBranchChanged, agent != .pi || !view.running,
                       let remoteTitle = view.sessionTitle, !remoteTitle.isEmpty {
                        let followsRemote = chat.title == "新聊天"
                            || chat.title == chat.sourceTitle
                            || (!isEphemeral && chat.title == suggestedTitle)
                        chat.sourceTitle = remoteTitle
                        if followsRemote {
                            chat.title = remoteTitle
                        }
                    }

                    let ephemeralCommand = isEphemeral ? SkillCatalog.leadingSlashCommandName(in: trimmed) : nil
                    let requiresTranscript = view.decision != nil || view.blocks.contains { output in
                        Self.outputRequiresTranscript(output, ephemeralCommand: ephemeralCommand)
                    }
                    if isEphemeral && requiresTranscript {
                        isEphemeral = false
                        chat.commandOutput = nil
                    }

                    var blocks = view.blocks.map(Block.init)
                    if view.sessionInUse { chat.isExternallyLocked = true }
                    if isEphemeral {
                        let rendered = Self.renderEphemeralOutput(view.blocks)
                        let endedWithNote: Bool = {
                            if case .note = blocks.last { return true }
                            return false
                        }()
                        let endedWithToolFailure = view.blocks.contains { output in
                            if case let .tool(_, _, _, status, _, _, _, _, _, _, _, _, _) = output {
                                return status == .failed
                            }
                            return false
                        }
                        let isError = !view.running && (endedWithNote || endedWithToolFailure)
                        if view.sessionInUse {
                            chat.commandOutput = nil
                            chat.restoreInputToDraft(text: rawDraft, files: files)
                        } else if !view.running && !view.submitted {
                            chat.restoreInputToDraft(text: rawDraft, files: files)
                            chat.commandOutput = EphemeralCommandOutput(
                                command: trimmed,
                                text: rendered.isEmpty ? "命令未能执行。" : rendered,
                                isRunning: false,
                                isError: true
                            )
                        } else {
                            let fallback = isError ? "命令执行失败。" : "命令已执行。"
                            let body = (!view.running && rendered.isEmpty) ? fallback : rendered
                            chat.commandOutput = EphemeralCommandOutput(
                                command: trimmed,
                                text: body,
                                isRunning: view.running,
                                isError: isError
                            )
                        }
                        if !view.running && view.piCompacted { chat.rememberPiCompaction() }
                        chat.running = view.running
                        chat.bumpRevision()
                        if changed || !view.running || Date().timeIntervalSince(checkpoint) >= 1 {
                            store?.persist(chat)
                            checkpoint = Date()
                        }
                    } else {
                        // The terminal snapshot is consumed once. Replay and streaming updates never add turns.
                        if !view.running, var usage = view.turnUsage {
                            usage.model = usage.model ?? submittedModel
                            chat.usage.append(usage)
                        }
                        if view.running || view.submitted {
                            let livePrompt = Block.prompt(
                                trimmed,
                                names,
                                localPaths: files,
                                cursor: view.turnCursor
                            )
                            blocks.insert(livePrompt, at: 0)
                        } else {
                            // A failed preflight must preserve both the original input and any new edits.
                            chat.restoreInputToDraft(text: rawDraft, files: files)
                            if agent == .agy,
                               blocks.contains(where: {
                                   if case let .note(msg) = $0 { return msg.contains("ACP 未确认所选模型") }
                                   return false
                               }) {
                                let fallbackName = (store?.agentCatalogs[.agy]).flatMap { cat in
                                    cat.currentModelId.flatMap { id in cat.models.first { $0.id == id }?.name }
                                } ?? "默认模型"
                                chat.modelFallbackPrompt = "未能切换到模型「\(chat.model)」，草稿已保留，可改用 \(fallbackName) 发送。"
                            }
                        }
                        if view.submitted && chat.title == "新聊天" { chat.title = suggestedTitle }
                        let previousDecisionToken = decisions[id]
                        decisions[id] = view.decision?.token
                        var newlyArrivedDecision: PendingDecision?
                        if let decision = view.decision {
                            let pending = PendingDecision(
                                token: decision.token,
                                category: decision.category,
                                title: decision.title,
                                toolKind: decision.toolKind,
                                toolCallId: decision.toolCallId,
                                stepIndex: decision.stepIndex,
                                batchTotal: decision.batchTotal,
                                detail: decision.detail,
                                diffs: decision.diffs,
                                options: decision.options
                            )
                            blocks.append(.pendingDecision(pending))
                            if previousDecisionToken != decision.token {
                                newlyArrivedDecision = pending
                            }
                        }
                        chat.blocks.replaceSubrange(start..., with: blocks)
                        if !view.running && view.turnCursor?.piLocalCommand == true && !view.piNotices.isEmpty {
                            // The extension produced no replayable messages. Keep
                            // its local reply with the decision, outside Markdown.
                            chat.blocks.append(.note(view.piNotices.joined(separator: "\n")))
                            chat.piNotices = []
                        }
                        if !view.running && view.piCompacted { chat.rememberPiCompaction() }
                        chat.running = view.running
                        chat.bumpRevision()
                        if let completedAt = view.replyCompletedAt { chat.lastReplyAt = completedAt }
                        if changed || !view.running || Date().timeIntervalSince(checkpoint) >= 1 {
                            store?.persist(chat)
                            checkpoint = Date()
                        }
                        if let previousDecisionToken, previousDecisionToken != view.decision?.token {
                            onDecisionResolved?(chat, previousDecisionToken)
                        }
                        if let newlyArrivedDecision {
                            onActionRequired?(chat, newlyArrivedDecision)
                        }
                    }
                    if !view.running {
                        let report = BrowserTurnReport.inspect(blocks)
                        if case let .authorized(owner, provider) = core.browserStatus(),
                           owner == id.uuidString, provider == agent.provider, !stoppedByUser.contains(id),
                           view.submitted, !isEphemeral {
                            chat.browserReport = report
                            chat.browserBlankPageWarning = view.browserBlankPage && report.failure == nil
                        }
                        if chat.isComposerLocked || core.browserStatus() == .unconfirmed {
                            core.revokeBrowser(id: id.uuidString)
                        }
                        refreshBrowser?()
                        observers[id] = nil
                        let wasStoppedByUser = stoppedByUser.remove(id) != nil
                        let endedWithNote: Bool = {
                            if case .note = blocks.last { return true }
                            return false
                        }()
                        let completedNormally = view.submitted
                            && report.failure == nil
                            && !view.sessionInUse
                            && !chat.isComposerLocked
                            && view.diagnostic == nil
                            && !endedWithNote

                        var continuedToNextTurn = false
                        if let interjection = chat.pendingInterjection {
                            chat.pendingInterjection = nil
                            if !closed && !wasStoppedByUser && !holdQueue && !chat.isExternallyLocked && !view.sessionInUse {
                                if submit(text: interjection.text, rawDraft: interjection.text, files: interjection.files, in: chat, clearsDraft: false) {
                                    continuedToNextTurn = true
                                } else {
                                    chat.queuedPrompts.insert(interjection, at: 0)
                                }
                            } else {
                                chat.queuedPrompts.insert(interjection, at: 0)
                            }
                        } else if !holdQueue && !wasStoppedByUser && completedNormally && !closed && !chat.queuedPrompts.isEmpty {
                            let next = chat.queuedPrompts.removeFirst()
                            if submit(text: next.text, rawDraft: next.text, files: next.files, in: chat, clearsDraft: false) {
                                continuedToNextTurn = true
                            } else {
                                chat.queuedPrompts.insert(next, at: 0)
                            }
                        }
                        if !isEphemeral && !continuedToNextTurn && !wasStoppedByUser && !closed && view.submitted {
                            onReplyCompleted?(chat, completedNormally)
                        }
                        return
                    }
                }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
        return true
    }

    private static func outputRequiresTranscript(
        _ output: SololabCore.Output,
        ephemeralCommand: String?
    ) -> Bool {
        switch output {
        case let .tool(_, kind, _, _, locations, diffs, terminalOutput, media, subagent, _, _, browserFailure, _):
            if subagent != nil {
                return true
            }
            // Built-in ephemeral inspection/control commands (such as `/compact` or `/status`)
            // may emit a passive control tool_call without persisting a `user_message_chunk`
            // on replay. Keep it ephemeral unless real side-effectful work occurs.
            if ephemeralCommand != nil
                && kind == .other
                && locations.isEmpty
                && diffs.isEmpty
                && terminalOutput == nil
                && media.isEmpty
                && browserFailure == nil {
                return false
            }
            return true
        case let .media(payload):
            return ephemeralCommand != "export" || payload.kind != .resourceLink
        case .plan, .questionSummary, .decisionRecord:
            return true
        case .prompt, .thought, .code, .text, .note:
            return false
        }
    }

    private static func renderEphemeralOutput(_ outputs: [SololabCore.Output]) -> String {
        var parts: [String] = []
        for output in outputs {
            switch output {
            case let .text(text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            case let .code(language, source):
                let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    parts.append("```\(language)\n\(trimmed)\n```")
                }
            case let .media(payload) where payload.kind == .resourceLink:
                if let uri = payload.uri { parts.append(uri) }
            case let .note(text):
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { parts.append(trimmed) }
            case let .tool(_, _, title, status, _, _, _, _, _, _, _, _, detail):
                let trimmedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedDetail.isEmpty {
                    parts.append(trimmedDetail)
                } else if status == .failed {
                    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    parts.append(trimmedTitle.isEmpty ? "命令执行失败。" : "\(trimmedTitle) 失败。")
                }
            default:
                break
            }
        }
        return parts.joined(separator: "\n\n")
    }

    func stop(_ chat: Conversation) {
        chat.attachmentCheckID = nil
        chat.attachmentConfirmation = nil
        if let interjection = chat.pendingInterjection {
            chat.pendingInterjection = nil
            chat.queuedPrompts.insert(interjection, at: 0)
            chat.bumpRevision()
        }
        if chat.running {
            stoppedByUser.insert(chat.id)
            core.cancel(id: chat.id.uuidString)
        }
    }

    func answer(_ reply: DecisionReply, in chat: Conversation) {
        guard !closed, chat.agent == agent, chat.running, decisions[chat.id] == reply.token,
              core.answerOption(id: chat.id.uuidString, token: reply.token, optionId: reply.optionId) else { return }
        decisions[chat.id] = nil
        store?.markChatRead(chat)
        onDecisionResolved?(chat, reply.token)
    }

    func history() async throws -> [HistoryEntry] {
        try await Task.detached { [core] in try core.listHistory() }.value
    }

    func archivedHistory() async throws -> [HistoryEntry] {
        try await Task.detached(priority: .userInitiated) { [core] in
            try core.listArchivedHistory()
        }.value
    }

    func archiveSession(chatID: UUID, sessionID: String) async throws {
        observers.removeValue(forKey: chatID)?.cancel()
        decisions[chatID] = nil
        stoppedByUser.remove(chatID)
        try await Task.detached(priority: .userInitiated) { [core] in
            try core.archiveSession(chatId: chatID.uuidString, sessionId: sessionID)
        }.value
        versions[sessionID] = nil
    }

    func unarchiveSession(sessionID: String) async throws {
        try await Task.detached(priority: .userInitiated) { [core] in
            try core.unarchiveSession(sessionId: sessionID)
        }.value
    }

    func readArchived(_ native: NativeSession) async throws -> [Block] {
        let replay = try await Task.detached(priority: .userInitiated) { [core] in
            try core.readArchivedHistory(native: native)
        }.value
        return replay.blocks.map(Block.init)
    }

    private func read(
        _ native: NativeSession,
        local: [SololabCore.Output],
        verifyWritable: Bool = false
    ) async throws -> (blocks: [Block], model: String?, modelId: String?, thoughtLevel: String?, speed: String?, modeId: String?, canFork: Bool, catalog: SessionCatalog?) {
        guard let provider = agent.provider else { throw HistoryError.Unavailable(message: "此 Agent 未接入 ACP。") }
        let replay = try await Task.detached { [core] in
            let remote = try core.readHistoryChecked(native: native, verifyWritable: verifyWritable)
            let blocks = try reconcileForProvider(provider: provider, local: local, remote: remote.blocks)
            return (blocks, remote.model, remote.modelId, remote.thoughtLevel, remote.speed, remote.modeId, remote.canFork, remote.catalog)
        }.value
        try Task.checkCancellation()
        return (replay.0.map(Block.init), replay.1, replay.2, replay.3, replay.4, replay.5, replay.6, replay.7)
    }

    func sync(_ chat: Conversation, checkAccess: Bool = false, recoverPiBranch: Bool = false) async {
        guard !closed, chat.agent == agent, let native = chat.native, !chat.running, !chat.syncing else { return }
        if recoverPiBranch {
            guard agent == .pi, chat.piBranchStatus == .awaitingRecovery else { return }
        } else if chat.piBranchStatus != nil { return }
        let item = versions[native.sessionId]
        let version = item?.native == native ? item?.updatedAt : nil
        // Codex can acquire a writer without changing the transcript timestamp.
        if !recoverPiBranch, !(checkAccess && agent == .codex), !chat.isExternallyLocked,
           let version, !version.isEmpty, version == chat.syncedAt,
           chat.origin != .interrupted, chat.syncError == nil { return }

        chat.syncing = true
        defer {
            chat.syncing = false
            if chat.isComposerLocked {
                core.revokeBrowser(id: chat.id.uuidString)
                refreshBrowser?()
            }
        }
        do {
            let result = try await read(
                native,
                local: recoverPiBranch ? [] : chat.blocks.compactMap(\.stored),
                verifyWritable: chat.isExternallyLocked
            )
            guard !closed, chat.native == native, !chat.running else { return }
            if recoverPiBranch {
                guard let store, result.blocks.contains(where: { if case .prompt = $0 { true } else { false } }) else {
                    throw HistoryError.Unavailable(message: "原会话没有可核对的提问，已保留本地记录。")
                }
                try store.preservePiBranchSnapshot(chat)
                chat.piBranchStatus = nil
                chat.piBranchNotice = nil
                chat.piNotices = []
                chat.commandOutput = nil
                chat.composerNotice = "已从原会话同步。切换前的完整记录可在「设置」的「已归档聊天」中查看。"
            }
            if agent == .pi { chat.availableCommands = result.catalog?.availableCommands ?? [] }
            if let catalog = result.catalog, store?.launchStatus == nil, store?.agentCatalogs[agent] == nil {
                store?.updateCatalog(catalog, for: agent, isAuthoritative: false)
            }
            // Antigravity history runs in a separate process whose default can differ from this chat.
            let adoptModel = agent != .agy || (chat.modelId == nil && chat.model == agent.defaultModel)
            let modelChanged = adoptModel && result.model != nil && chat.model != result.model
            if let model = result.model, modelChanged { chat.model = model }
            if adoptModel, let modelId = result.modelId { chat.modelId = modelId }
            if adoptModel, result.thoughtLevel != nil || result.catalog != nil {
                let levels = (result.catalog?.thoughtLevels.isEmpty == false)
                    ? (result.catalog?.thoughtLevels ?? [])
                    : (store?.agentCatalogs[agent]?.effort(for: chat.modelId, agent: agent).levels ?? [])
                chat.thoughtLevel = result.thoughtLevel
                chat.thoughtLevelName = levels.first { $0.value == result.thoughtLevel }?.name ?? result.thoughtLevel
            }
            if adoptModel, let remoteSpeed = result.speed {
                let speedLevels = (result.catalog?.speeds.isEmpty == false)
                    ? (result.catalog?.speeds ?? [])
                    : (store?.agentCatalogs[agent]?.speedOptions(for: chat.modelId).levels ?? [])
                chat.speed = remoteSpeed
                chat.speedName = speedLevels.first { $0.value == remoteSpeed }?.name ?? remoteSpeed
            }
            // Adopt remote mode on initial discovery (`chat.modeId == nil`) or when the
            // remote session explicitly reports a non-default mode (such as `plan`).
            if let modeId = result.modeId, !(agent == .agy && chat.modeId == Agent.agyFullAccess) {
                let modes = result.catalog?.modes ?? store?.agentCatalogs[agent]?.modes ?? []
                let adoptRemoteMode = agent != .agy || chat.modeId == nil || modeId != "default"
                if adoptRemoteMode {
                    chat.modeId = modeId
                    chat.modeName = modes.first { $0.id == modeId }?.name ?? modeId
                }
            }
            if result.canFork {
                chat.canFork = true
            }
            let changed = chat.blocks != result.blocks
            if changed {
                // A separate session/load observed work unknown to the resident Pi process.
                if agent == .pi { core.releaseSession(id: chat.id.uuidString) }
                chat.blocks = result.blocks
                chat.bumpRevision()
            }
            let checkpoint = version?.isEmpty == false ? version : nil
            let shouldSave = recoverPiBranch || changed || modelChanged || chat.syncedAt != checkpoint || chat.origin == .interrupted
            chat.syncedAt = checkpoint
            chat.origin = .active
            chat.isExternallyLocked = false
            chat.syncError = nil
            if shouldSave { store?.persist(chat) }
        } catch is CancellationError {
        } catch HistoryError.PiBranchChanged {
            guard !closed, chat.native == native, !chat.running else { return }
            core.releaseSession(id: chat.id.uuidString)
            chat.markPiBranchChange()
            store?.persist(chat)
        } catch HistoryError.InUse {
            guard !closed, chat.native == native, !chat.running else { return }
            chat.isExternallyLocked = true
            chat.syncError = nil
        } catch {
            guard !closed, chat.native == native, !chat.running else { return }
            chat.syncError = Self.historyFailureReason(error)
        }
    }

    private static func historyFailureReason(_ error: Error) -> String {
        guard case HistoryError.Unavailable(let message) = error else {
            return "无法读取会话记录，请检查连接后重试。"
        }
        let reason = message.prefix(320).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return reason.isEmpty ? "无法读取会话记录，请检查连接后重试。" : reason
    }

    func start(
        autoSync: Bool,
        onCatalogReady: (@MainActor (Agent) async -> Void)? = nil,
        onAgentUnavailable: (@MainActor (Agent, String) -> Void)? = nil
    ) async {
        guard let store, !closed else { return }
        defer { store.launch?.finishAll(for: agent) }
        do {
            try await Task.detached { [core] in try core.prepareCli() }.value
            guard !closed else { return }
        } catch {
            guard !closed else { return }
            let reason = Self.historyFailureReason(error)
            store.historyErrors[agent] = reason
            onAgentUnavailable?(agent, reason)
            let chat = store.current
            if autoSync, chat.agent == agent, chat.native != nil, !chat.running, !chat.syncing {
                chat.syncError = reason
            }
            return
        }
        store.launch?.finish(.connecting, for: agent)
        // Replay uses independent links. Pi listing also stays separate from
        // catalog probes because they scope this adapter's subsequent lists.
        let entries = autoSync ? await refreshSidebar() : []
        guard !closed else { return }
        async let discoveryAndQuota: Void = discoverModelsAndQuota(onCatalogReady: onCatalogReady)
        if autoSync {
            await replayRecent(entries, in: store)
        }
        store.launch?.finish(.history, for: agent)
        await discoveryAndQuota
    }

    private func discoverModelsAndQuota(onCatalogReady: (@MainActor (Agent) async -> Void)?) async {
        defer { store?.launch?.finish(.quota, for: agent) }
        await discoverModels()
        if let onCatalogReady, !closed {
            await onCatalogReady(agent)
        }
    }

    private func discoverModels() async {
        guard let store, !closed else { return }
        defer { store.launch?.finish(.models, for: agent) }
        do {
            let catalog = try await Task.detached { [core] in try core.discoverCatalog() }.value
            guard !closed else { return }
            store.updateCatalog(catalog, for: agent)
        } catch {
            store.catalogErrors[agent] = "读取模型失败：\(error)"
        }
    }

    // Give the selected chat priority. Limit speculative loads to the three
    // newest entries, even if the rest of the catalog has never been opened.
    func synchronizeRecent() async {
        guard let store, !closed, !synchronizing else { return }
        synchronizing = true
        defer { synchronizing = false }
        let entries = await refreshSidebar()
        guard !closed, !Task.isCancelled else { return }
        await replayRecent(entries, in: store)
    }

    private func replayRecent(_ entries: [HistoryEntry], in store: WorkbenchStore) async {
        // A failed list request does not tell us whether the selected session can load.
        let selected = store.current
        await sync(selected)
        let chats = Dictionary(store.chats.filter { $0.agent == agent }.compactMap { chat in
            chat.native.map { ($0.sessionId, chat) }
        }, uniquingKeysWith: { first, _ in first })
        for entry in entries.prefix(3) {
            guard !closed, !Task.isCancelled else { break }
            guard let chat = chats[entry.native.sessionId], chat !== selected, chat.native == entry.native,
                  store.chats.contains(where: { $0 === chat }),
                  !entry.updatedAt.isEmpty || chat.blocks.isEmpty else { continue }
            await sync(chat)
        }
    }

    @discardableResult
    func refreshSidebar() async -> [HistoryEntry] {
        guard let store, !closed, !refreshing else { return [] }
        refreshing = true
        defer { refreshing = false }
        do {
            let entries = try await history()
            try Task.checkCancellation()
            guard !closed else { return [] }
            try store.mergeHistory(entries, for: agent)
            versions = Dictionary(entries.map { ($0.native.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            store.historyErrors[agent] = nil
            return entries
        } catch is CancellationError {
        } catch {
            versions.removeAll()
            store.historyErrors[agent] = Self.historyFailureReason(error)
        }
        return []
    }

    func shutdown() {
        closed = true
        observers.values.forEach { $0.cancel() }
        observers.removeAll()
        decisions.removeAll()
        core.shutdown()
    }
}

extension Block {
    var stored: SololabCore.Output? {
        switch self {
        case let .prompt(text, files, localPaths, cursor):
            .prompt(text: text, files: files, localPaths: localPaths, cursor: cursor)
        case let .thought(text):
            .thought(text: text)
        case let .plan(snapshot):
            .plan(planId: snapshot.planId, markdown: snapshot.markdown, entries: snapshot.entries)
        case let .media(payload):
            .media(payload: payload)
        case let .questionSummary(summary):
            .questionSummary(
                id: summary.id,
                title: summary.title,
                status: summary.status,
                items: summary.items
            )
        case let .code(language, source):
            .code(language: language, source: source)
        case let .prose(text):
            .text(text: text)
        case let .tool(item) where item.isBrowserOperation:
            // The same snapshot is sent to history reconciliation before the
            // next prompt. Keep live screenshots out of that path as well.
            .tool(id: item.id, kind: item.kind, title: item.title, status: item.status)
        case let .tool(item):
            .tool(
                id: item.id,
                kind: item.kind,
                title: item.title,
                status: item.status,
                locations: item.locations,
                diffs: item.diffs,
                terminalOutput: item.terminalOutput,
                media: item.media,
                subagent: item.subagent,
                rawInputJson: item.rawInputJSON,
                rawOutputJson: item.rawOutputJSON,
                detail: item.detail
            )
        case let .decisionRecord(receipt):
            .decisionRecord(
                category: receipt.category,
                title: receipt.title,
                choice: receipt.choice,
                outcome: receipt.outcome
            )
        case let .note(text):
            .note(text: text)
        case .pendingDecision:
            nil
        }
    }

    init(_ output: SololabCore.Output) {
        switch output {
        case let .prompt(text, files, localPaths, cursor):
            self = .prompt(text, files, localPaths: localPaths, cursor: cursor)
        case let .thought(text):
            self = .thought(text)
        case let .plan(planId, markdown, entries):
            self = .plan(PlanSnapshot(planId: planId, markdown: markdown, entries: entries))
        case let .media(payload):
            self = .media(payload)
        case let .questionSummary(id, title, status, items):
            self = .questionSummary(QuestionSummarySnapshot(
                id: id,
                title: title,
                status: status,
                items: items
            ))
        case let .code(language, source):
            self = .code(language, source)
        case let .text(text):
            self = .prose(text)
        case let .tool(id, kind, title, status, locations, diffs, terminalOutput, media, subagent, rawInputJson, rawOutputJson, browserFailure, detail):
            self = .tool(ToolItem(
                id: id,
                kind: kind,
                title: title,
                status: status,
                locations: locations,
                diffs: diffs,
                terminalOutput: terminalOutput,
                media: media,
                subagent: subagent,
                rawInputJSON: rawInputJson,
                rawOutputJSON: rawOutputJson,
                browserFailure: browserFailure,
                detail: detail
            ))
        case let .decisionRecord(category, title, choice, outcome):
            self = .decisionRecord(DecisionReceipt(
                category: category,
                title: title,
                choice: choice,
                outcome: outcome
            ))
        case let .note(text):
            self = .note(text)
        }
    }
}
