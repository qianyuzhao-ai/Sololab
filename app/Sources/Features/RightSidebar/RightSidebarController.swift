import AppKit
import Observation

enum InspectorScope: Hashable { case session, git }

struct InspectorWorkspace: Equatable {
    let chatID: UUID
    let path: String?
    let missing: Bool
}

enum InspectorSource: Hashable { case session, git, files }

struct InspectorSelection: Equatable, Sendable {
    let path: String
    let source: InspectorSource
}

@Observable @MainActor final class RightSidebarController {
    let navigation = TranscriptNavigation()
    let tree = WorkspaceFileTreeModel()
    let watcher = WorkspaceFileWatcher()
    private(set) var workspace: InspectorWorkspace?
    private(set) var scope = InspectorScope.session
    private(set) var git = GitChangesState.idle
    private(set) var gitIndex = InspectorFileIndex()
    private(set) var refreshingGit = false
    private(set) var missing = false
    private(set) var active = false
    @ObservationIgnored private var reader: WorkspaceDirectoryReader?
    @ObservationIgnored private var folderTask: Task<Void, Never>?
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    @ObservationIgnored private var tab = RightSidebarTab.changes
    @ObservationIgnored private var hidden = false
    private(set) var session = SessionInspectorSnapshot()
    private(set) var selection: InspectorSelection?
    private(set) var preview: WorkspacePreview?
    private(set) var previewID = UUID()
    @ObservationIgnored private var focusAfterDismissal: UUID?
    private(set) var byEdit = false
    private(set) var root: String?
    private(set) var notice: String?
    private(set) var insertionID = UUID()
    var planMarkdown: String?
    var showingReader = false
    var previewHeight = DS.Size.rightSidebarInlinePreviewHeight

    @ObservationIgnored private var cache = SessionInspectorCache()
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    private var owner: UUID? { workspace?.chatID }

    var selectedChange: SessionFileChange? {
        selection.flatMap(sessionChange)
    }

    private func sessionChange(_ item: InspectorSelection) -> SessionFileChange? {
        guard item.source == .session, let index = session.index.positions[item.path] else { return nil }
        return session.changes[index]
    }

    private func gitChange(_ item: InspectorSelection) -> GitFileChange? {
        guard item.source == .git, let index = gitIndex.positions[item.path] else { return nil }
        return git.files[index]
    }

    var count: Int { scope == .session ? session.changes.count : git.files.count }

    func bind(_ context: InspectorWorkspace, tab: RightSidebarTab, hidden: Bool, active: Bool) {
        if workspace != context {
            if owner == context.chatID, workspace?.path == context.path {
                // Losing access to a directory does not invalidate the ACP snapshot or its anchors.
                clearLocalWorkspace()
            } else {
                close()
                navigation.reset()
            }
            workspace = context
            missing = context.missing
        }
        self.tab = tab
        self.hidden = hidden
        navigation.tracksViewport = tab == .outline
        setActive(active)
    }

    func setActive(_ value: Bool) {
        active = value
        watcher.stop()
        folderTask?.cancel()
        stopScans()
        guard value, let workspace, let path = workspace.path, !workspace.missing else { return }
        folderTask = Task { [weak self] in
            let next = await Self.directory(path)
            guard !Task.isCancelled, let self, self.workspace == workspace else { return }
            guard let next else {
                clearLocalWorkspace()
                missing = true
                return
            }
            if let root, root != next.root.path { clearLocalWorkspace() }
            reader = next
            root = next.root.path
            missing = false
            let started = watcher.start(root: next.root) { [weak self] folders in
                if let folders { self?.refreshTab(directories: folders) }
                else { self?.refresh() }
            }
            if !started { showNotice("无法监听目录，请手动刷新") }
            refreshTab()
        }
    }

    nonisolated private static func directory(_ path: String) async -> WorkspaceDirectoryReader? {
        WorkspaceDirectoryReader(path: path)
    }

    func selectTab(_ next: RightSidebarTab) {
        guard next != tab else { return }
        stopScans()
        closePreview()
        tab = next
        navigation.tracksViewport = tab == .outline
        refreshTab()
    }

    func showGitChanges(from summary: SessionSummaryController, chat: Conversation,
                        path: String?, settings: AppSettings) {
        summary.setPresented(false, chat: chat, workspacePath: path)
        settings.rightSidebarTab = .changes
        if scope == .git && tab == .changes {
            refreshTab()
        } else {
            setScope(.git)
        }
        settings.isRightSidebarPresented = true
    }

    func setScope(_ next: InspectorScope) {
        guard scope != next else { return }
        scope = next
        guard tab == .changes else { return }
        stopScans()
        closePreview()
        refreshTab()
    }

    func setHidden(_ value: Bool) {
        hidden = value
        if tab == .files && active { tree.setHidden(value) }
    }

    private func stopScans() {
        tree.suspend()
        openTask?.cancel()
        openTask = nil
        gitTask?.cancel()
        gitTask = nil
        refreshingGit = false
        if selection?.source != .session { previewTask?.cancel() }
    }

    private func clearLocalWorkspace() {
        stopScans()
        if selection?.source != .session && selection != nil { closePreview() }
        reader = nil
        root = nil
        git = .idle
        gitIndex = InspectorFileIndex()
        tree.reset()
    }

    // Revalidate both the root and repository membership after a move, a Git metadata
    // change, a completed turn or a manual retry. Ordinary writes refresh just their parent.
    func refresh() {
        if active { setActive(true) }
    }

    nonisolated private static func readGit(_ root: String) async -> (GitChangesState, InspectorFileIndex) {
        let result = await GitWorkspaceInspector.changes(in: root)
        return (result, InspectorFileIndex(result.files.map(\.path)))
    }

    private func refreshTab(directories: Set<String>? = nil) {
        guard active, let reader, let root else { return }
        switch tab {
        case .changes where scope == .git:
            gitTask?.cancel()
            refreshingGit = true
            gitTask = Task { [weak self] in
                let (next, index) = await Self.readGit(root)
                guard !Task.isCancelled, let self else { return }
                git = next
                gitIndex = index
                refreshingGit = false
                if let selection, selection.source == .git {
                    if index.positions[selection.path] != nil { loadPreview(selection, refreshing: true) }
                    else { closePreview() }
                }
            }
        case .files:
            if let directories { tree.refresh(directories: directories) }
            else { tree.activate(reader, showHidden: hidden) }
            if let selection, selection.source == .files,
               directories?.contains((selection.path as NSString).deletingLastPathComponent) != false {
                loadPreview(selection, refreshing: true)
            }
        default: break
        }
    }

    func updateSession(_ chat: Conversation, key: SessionInspectorCache.Key) async {
        let next = await cache.read(chat.blocks, key: key)
        guard !Task.isCancelled, owner == chat.id, next.id != session.id else { return }
        let previous = selectedChange
        session = next
        if previous !== selectedChange, let selection {
            guard selectedChange != nil else { closePreview(); return }
            loadPreview(selection)
        }
    }

    func select(_ item: InspectorSelection, wide: Bool = false) {
        if selection == item {
            if wide { showingReader = true } else { closePreview() }
            return
        }
        selection = item
        byEdit = false
        planMarkdown = nil
        loadPreview(item)
        if wide { showingReader = true }
    }

    func adjacent(_ delta: Int) -> InspectorSelection? {
        guard let selection, selection.source != .files else { return nil }
        let list = selection.source == .git ? gitIndex : session.index
        guard let index = list.positions[selection.path], list.paths.indices.contains(index + delta) else { return nil }
        return InspectorSelection(path: list.paths[index + delta], source: selection.source)
    }

    func toggleEdits() {
        guard let selection, selection.source == .session else { return }
        byEdit.toggle()
        loadPreview(selection)
    }

    func showPlan(_ markdown: String) {
        closePreview()
        planMarkdown = markdown
        showingReader = true
    }

    func closePreview() {
        previewTask?.cancel()
        previewTask = nil
        selection = nil
        preview = nil
        byEdit = false
        showingReader = false
        planMarkdown = nil
        notice = nil
        noticeTask?.cancel()
    }

    func close() {
        closePreview()
        navigation.tracksViewport = false
        setActive(false)
        workspace = nil
        clearLocalWorkspace()
        missing = false
        cache = SessionInspectorCache()
        session = SessionInspectorSnapshot()
    }

    private func loadPreview(_ item: InspectorSelection, refreshing: Bool = false) {
        previewTask?.cancel()
        let previous = refreshing ? preview : nil
        if previous == nil {
            preview = nil
            previewID = UUID()
        }
        let change = selectedChange
        let gitFile = gitChange(item)
        previewTask = Task { [weak self, root, byEdit] in
            let result = await Self.load(item, root: root, change: change, gitFile: gitFile, byEdit: byEdit)
            if let previous, await result.matches(previous) { return }
            guard !Task.isCancelled, let self, selection == item else { return }
            if previous != nil { previewID = UUID() }
            preview = result
        }
    }

    nonisolated private static func load(_ item: InspectorSelection, root: String?,
                                         change: SessionFileChange?, gitFile: GitFileChange?, byEdit: Bool) async -> WorkspacePreview {
        if let change { return .diff(WorkspaceDiffSection.session(change, byEdit: byEdit)) }
        if let gitFile, let root { return await GitWorkspaceInspector.preview(gitFile, in: root) }
        guard item.source == .files else { return .unavailable("当前变更已失效") }
        return WorkspaceFileLoader.read(path: item.path, root: root)
    }

    func showNotice(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.notice = nil
        }
    }

    func reference(_ item: InspectorSelection, in chat: Conversation, lines: ClosedRange<Int>? = nil, attach: Bool = false) {
        guard chat.id == owner, WorkspaceReference.insert(item.path, root: root, into: chat, lines: lines, attach: attach) else {
            showNotice("无法引用，请检查文件路径和会话状态")
            return
        }
        if showingReader {
            focusAfterDismissal = chat.id
            showingReader = false
        } else {
            insertionID = UUID()
        }
    }

    func readerDismissed(chat: Conversation) {
        defer { focusAfterDismissal = nil }
        guard focusAfterDismissal == chat.id, owner == chat.id else { return }
        ComposerInsertionCenter.shared.focus(chat)
        insertionID = UUID()
    }

    /// Context-menu actions also work on a row that has never been selected. Load only its
    /// own diff without replacing the inline preview or navigating away from the current file.
    func editorLink(for item: InspectorSelection, line: Int? = nil, reveal: Bool = false) async -> WorkspaceFileLink? {
        guard active, let root, let workspace else { return nil }
        var start = line
        if !reveal, start == nil, item.source != .files {
            let change = sessionChange(item)
            let individual = item == selection && byEdit
            let content: WorkspacePreview
            if item == selection, let preview {
                content = preview
            } else {
                content = await Self.load(item, root: root, change: change, gitFile: gitChange(item), byEdit: individual)
            }
            start = content.startLine
            if let fragment = change?.fragment(at: 0, byEdit: individual) {
                let origin = await WorkspaceLineOrigin.locate(fragment, path: item.path, root: root)
                let local = start ?? 1
                start = origin.resolve(local...local)?.lowerBound
            }
        }
        guard active, !Task.isCancelled, self.workspace == workspace, self.root == root else { return nil }
        return WorkspaceFileLink.resolveFile(item.path, root: root, lines: start.map { $0...$0 })
    }

    func open(_ item: InspectorSelection, line: Int? = nil, reveal: Bool = false) {
        openTask?.cancel()
        openTask = Task { [weak self] in
            let link = await self?.editorLink(for: item, line: line, reveal: reveal)
            guard !Task.isCancelled else { return }
            guard let link else {
                self?.showNotice("文件不存在或不在可访问的工作区内")
                return
            }
            if reveal { link.revealInFinder() } else { link.openInDefaultEditor() }
        }
    }
}
