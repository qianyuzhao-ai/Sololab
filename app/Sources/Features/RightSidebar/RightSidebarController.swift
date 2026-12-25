import AppKit
import Observation

enum InspectorScope: Hashable, Sendable { case session, git }

struct InspectorWorkspace: Equatable, Sendable {
    let chatID: UUID
    let path: String?
    let missing: Bool
}

enum InspectorSource: Hashable, Sendable { case session, git, files }

struct InspectorSelection: Equatable, Sendable {
    let path: String
    let source: InspectorSource
}

struct CachedTabPreview {
    var preview: WorkspacePreview?
    var id = UUID()
    var mode: WorkspaceFileViewMode
    var byEdit: Bool
}

@Observable @MainActor final class RightSidebarController {
    let navigation = TranscriptNavigation()
    let tree = WorkspaceFileTreeModel()
    let watcher = WorkspaceFileWatcher()

    private(set) var workspace: InspectorWorkspace?
    private(set) var tabs = RightWorkbenchTabStack()
    private(set) var scope = InspectorScope.session
    private(set) var selectedChangePath: String?
    private(set) var changesByEdit = false

    private(set) var git = GitChangesState.idle
    private(set) var gitIndex = InspectorFileIndex()
    private(set) var gitStatuses: [String: GitFileChange.Status] = [:]
    private(set) var dirtyFolders: Set<String> = []
    private(set) var refreshingGit = false

    private(set) var session = SessionInspectorSnapshot()
    private(set) var missing = false
    private(set) var active = false
    private(set) var root: String?
    private(set) var notice: String?
    private(set) var insertionID = UUID()
    var isPanelMaximized = false

    private(set) var filePreviews: [String: CachedTabPreview] = [:]
    private(set) var changesPreview: WorkspacePreview?
    private(set) var changesPreviewID = UUID()

    // Launchpad search & common root files
    private(set) var launchpadMatches: [WorkspaceNode] = []
    private(set) var launchpadSearching = false
    private(set) var launchpadTruncated = false
    private(set) var commonRootFiles: [String] = []
    var launchpadQuery = "" {
        didSet { if oldValue != launchpadQuery { searchLaunchpad() } }
    }

    @ObservationIgnored private var reader: WorkspaceDirectoryReader?
    @ObservationIgnored private var hidden = false
    @ObservationIgnored private var treeVisible = true
    @ObservationIgnored private var cache = SessionInspectorCache()
    @ObservationIgnored private var folderTask: Task<Void, Never>?
    @ObservationIgnored private var gitTask: Task<Void, Never>?
    @ObservationIgnored private var filePreviewTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var changesPreviewTask: Task<Void, Never>?
    @ObservationIgnored private var launchpadIndex: WorkspaceDirectoryReader.Index?
    @ObservationIgnored private var launchpadSearchTask: Task<Void, Never>?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    private var owner: UUID? { workspace?.chatID }

    var workspaceName: String {
        guard let path = root ?? workspace?.path, !path.isEmpty else { return "工作区" }
        return (path as NSString).lastPathComponent
    }

    var count: Int {
        scope == .session ? session.changes.count : git.files.count
    }

    var totalChangeCount: Int {
        let gitCount = git.files.count
        return gitCount > 0 ? gitCount : session.changes.count
    }

    var selectedSessionChange: SessionFileChange? {
        guard scope == .session, let path = resolvedSelectedChangePath else { return nil }
        return sessionChange(for: path)
    }

    var resolvedSelectedChangePath: String? {
        let list = scope == .session ? session.index.paths : gitIndex.paths
        if let selectedChangePath, list.contains(selectedChangePath) {
            return selectedChangePath
        }
        return list.first
    }

    func sessionChange(for path: String) -> SessionFileChange? {
        guard let index = session.index.positions[path] else { return nil }
        return session.changes[index]
    }

    func gitChange(for path: String) -> GitFileChange? {
        guard let index = gitIndex.positions[path] else { return nil }
        return git.files[index]
    }

    func hasDiff(for path: String) -> Bool {
        sessionChange(for: path) != nil || gitChange(for: path) != nil
    }

    // MARK: - Workspace Lifecycle & Binding

    func bind(_ context: InspectorWorkspace, hidden: Bool, treeVisible: Bool = true, active: Bool) {
        if workspace != context {
            let sameChat = owner == context.chatID
            let samePath = workspace?.path != nil && workspace?.path == context.path && !context.missing
            if sameChat, workspace?.path == context.path {
                // Directory became inaccessible for the same chat: retain ACP snapshot, drop local file tabs.
                clearLocalWorkspace(dropFileTabs: context.missing)
            } else if samePath {
                // Different chat sharing the same workspace folder: keep open file tabs, refresh session state.
                navigation.reset()
                selectedChangePath = nil
                changesPreview = nil
                changesByEdit = false
                session = SessionInspectorSnapshot()
                cache = SessionInspectorCache()
            } else {
                clearLocalWorkspace(dropFileTabs: true)
                navigation.reset()
                selectedChangePath = nil
                changesPreview = nil
                changesByEdit = false
                session = SessionInspectorSnapshot()
                cache = SessionInspectorCache()
            }
            workspace = context
            missing = context.missing
        }
        self.hidden = hidden
        let becameTreeVisible = !self.treeVisible && treeVisible
        self.treeVisible = treeVisible
        syncViewportTracking()
        if active != self.active || (active && reader == nil && context.path != nil && !context.missing) {
            setActive(active)
        } else if active && becameTreeVisible, let reader {
            tree.activate(reader, showHidden: hidden)
        }
    }

    func setActive(_ value: Bool) {
        active = value
        watcher.stop()
        folderTask?.cancel()
        stopScans()
        syncViewportTracking()
        guard value, let workspace, let path = workspace.path, !workspace.missing else { return }
        folderTask = Task { [weak self] in
            let next = await Self.directory(path)
            guard !Task.isCancelled, let self, self.workspace == workspace else { return }
            guard let next else {
                clearLocalWorkspace(dropFileTabs: true)
                missing = true
                return
            }
            if let root, root != next.root.path {
                clearLocalWorkspace(dropFileTabs: true)
            }
            reader = next
            root = next.root.path
            missing = false
            commonRootFiles = Self.detectCommonRootFiles(in: next.root)
            let started = watcher.start(root: next.root) { [weak self] folders in
                if let folders { self?.handleDirectoryEvents(folders) }
                else { self?.refresh() }
            }
            if !started { showNotice("无法监听目录，请手动刷新") }
            refreshWorkspaceState()
        }
    }

    nonisolated private static func directory(_ path: String) async -> WorkspaceDirectoryReader? {
        WorkspaceDirectoryReader(path: path)
    }

    nonisolated private static func detectCommonRootFiles(in root: URL) -> [String] {
        let candidates = ["CHANGELOG.md", "README.md", "DESIGN.md", "AGENTS.md", "Package.swift", "Cargo.toml"]
        let fm = FileManager.default
        return candidates.filter { name in
            var isDir: ObjCBool = false
            let full = root.appendingPathComponent(name).path
            return fm.fileExists(atPath: full, isDirectory: &isDir) && !isDir.boolValue
        }
    }

    func setHidden(_ value: Bool) {
        guard hidden != value else { return }
        hidden = value
        launchpadIndex = nil
        if active {
            if treeVisible { tree.setHidden(value) }
            searchLaunchpad()
        }
    }

    func setTreeVisible(_ visible: Bool) {
        guard treeVisible != visible else { return }
        treeVisible = visible
        if visible && active, let reader {
            tree.activate(reader, showHidden: hidden)
        }
    }

    func refresh() {
        if active { setActive(true) }
    }

    private func refreshWorkspaceState(directories: Set<String>? = nil) {
        guard active, let reader, let root else { return }
        launchpadIndex = nil
        if treeVisible {
            if let directories { tree.refresh(directories: directories) }
            else { tree.activate(reader, showHidden: hidden) }
        }
        if !launchpadQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchLaunchpad()
        }
        refreshGitStatus(in: root, affectedDirectories: directories)
        reloadOpenFileTabs(affectedDirectories: directories)
    }

    private func handleDirectoryEvents(_ directories: Set<String>) {
        if let rootURL = reader?.root, directories.contains("") {
            commonRootFiles = Self.detectCommonRootFiles(in: rootURL)
        }
        refreshWorkspaceState(directories: directories)
    }

    nonisolated private static func readGit(_ root: String) async -> (GitChangesState, InspectorFileIndex, [String: GitFileChange.Status], Set<String>) {
        let result = await GitWorkspaceInspector.changes(in: root)
        let files = result.files
        let index = InspectorFileIndex(files.map(\.path))
        var statuses: [String: GitFileChange.Status] = [:]
        var parents: Set<String> = []
        for file in files {
            statuses[file.path] = file.status
            var dir = (file.path as NSString).deletingLastPathComponent
            while !dir.isEmpty && dir != "." {
                parents.insert(dir)
                dir = (dir as NSString).deletingLastPathComponent
            }
        }
        return (result, index, statuses, parents)
    }

    private func refreshGitStatus(in root: String, affectedDirectories: Set<String>? = nil) {
        gitTask?.cancel()
        refreshingGit = true
        gitTask = Task { [weak self] in
            let (next, index, statuses, parents) = await Self.readGit(root)
            guard !Task.isCancelled, let self, self.root == root else { return }
            git = next
            gitIndex = index
            gitStatuses = statuses
            dirtyFolders = parents
            refreshingGit = false
            if tabs.activeTab?.kind == .changes && scope == .git {
                loadChangesPreview(refreshing: affectedDirectories != nil)
            }
            for tab in tabs.tabs where tab.fileViewMode == .diff {
                if let path = tab.filePath {
                    let parent = (path as NSString).deletingLastPathComponent
                    if affectedDirectories?.contains(parent) != false {
                        loadFilePreview(for: tab, refreshing: true)
                    }
                }
            }
        }
    }

    private func stopScans() {
        tree.suspend()
        openTask?.cancel()
        openTask = nil
        gitTask?.cancel()
        gitTask = nil
        refreshingGit = false
        launchpadSearchTask?.cancel()
        launchpadSearchTask = nil
        launchpadSearching = false
        for task in filePreviewTasks.values { task.cancel() }
        filePreviewTasks.removeAll()
        if scope == .git { changesPreviewTask?.cancel() }
    }

    private func clearLocalWorkspace(dropFileTabs: Bool) {
        stopScans()
        if dropFileTabs {
            tabs.removeFileTabs()
            filePreviews.removeAll()
        }
        if scope == .git {
            changesPreview = nil
        }
        reader = nil
        root = nil
        git = .idle
        gitIndex = InspectorFileIndex()
        gitStatuses = [:]
        dirtyFolders = []
        commonRootFiles = []
        launchpadIndex = nil
        launchpadMatches = []
        launchpadTruncated = false
        tree.reset()
    }

    func updateSession(_ chat: Conversation, key: SessionInspectorCache.Key) async {
        let next = await cache.read(chat.blocks, key: key)
        guard !Task.isCancelled, owner == chat.id, next.id != session.id else { return }
        session = next
        if tabs.activeTab?.kind == .changes && scope == .session {
            loadChangesPreview(refreshing: true)
        }
        for tab in tabs.tabs where tab.fileViewMode == .diff {
            if let path = tab.filePath, sessionChange(for: path) != nil {
                loadFilePreview(for: tab, refreshing: true)
            }
        }
    }

    // MARK: - Multi-Tab Operations

    func openNewTab() {
        tabs.openNewTab()
        launchpadQuery = ""
        syncViewportTracking()
    }

    func openFile(_ path: String, pin: Bool = false, mode: WorkspaceFileViewMode? = nil) {
        tabs.openFile(path, pin: pin, mode: mode)
        syncViewportTracking()
        if let activeTab = tabs.activeTab, activeTab.filePath == path {
            loadFilePreview(for: activeTab, refreshing: false)
        }
    }

    func openWorkspaceLink(_ link: WorkspaceFileLink, settings: AppSettings) {
        settings.isRightSidebarPresented = true
        let mode: WorkspaceFileViewMode? = link.startLine != nil ? .raw : nil
        openFile(link.relativePath, pin: true, mode: mode)
    }

    func openChanges(scope targetScope: InspectorScope? = nil, selecting path: String? = nil) {
        if let targetScope { scope = targetScope }
        if let path { selectedChangePath = path }
        changesByEdit = false
        tabs.openChanges()
        syncViewportTracking()
        loadChangesPreview(refreshing: false)
    }

    func openOutline() {
        tabs.openOutline()
        syncViewportTracking()
    }

    func showGitChanges(from summary: SessionSummaryController, chat: Conversation,
                        path: String?, settings: AppSettings) {
        summary.setPresented(false, chat: chat, workspacePath: path)
        settings.isRightSidebarPresented = true
        openChanges(scope: .git)
        if active, let root {
            refreshGitStatus(in: root)
        }
    }

    func activateTab(_ id: String) {
        guard tabs.activeID != id else { return }
        tabs.activate(id)
        syncViewportTracking()
        ensureActiveTabLoaded()
    }

    func pinTab(_ id: String) {
        tabs.pin(id)
    }

    func pinActiveTab() {
        tabs.pinActive()
    }

    func closeTab(_ id: String) {
        if let tab = tabs.tabs.first(where: { $0.id == id }), let path = tab.filePath {
            filePreviewTasks.removeValue(forKey: path)?.cancel()
            filePreviews.removeValue(forKey: path)
        }
        tabs.close(id)
        syncViewportTracking()
        ensureActiveTabLoaded()
    }

    func closeOtherTabs(keeping id: String) {
        let keptPath = tabs.tabs.first(where: { $0.id == id })?.filePath
        for (path, task) in filePreviewTasks where path != keptPath {
            task.cancel()
        }
        filePreviewTasks = filePreviewTasks.filter { $0.key == keptPath }
        filePreviews = filePreviews.filter { $0.key == keptPath }
        tabs.closeOthers(keeping: id)
        syncViewportTracking()
        ensureActiveTabLoaded()
    }

    func closeAllTabs() {
        for task in filePreviewTasks.values { task.cancel() }
        filePreviewTasks.removeAll()
        filePreviews.removeAll()
        tabs.closeAll()
        launchpadQuery = ""
        syncViewportTracking()
    }

    func setActiveFileViewMode(_ mode: WorkspaceFileViewMode) {
        guard let current = tabs.activeTab, current.filePath != nil, current.fileViewMode != mode else { return }
        tabs.updateActive { $0.fileViewMode = mode }
        if let updated = tabs.activeTab {
            loadFilePreview(for: updated, refreshing: false)
        }
    }

    func setActiveTabSplitDiff(_ split: Bool) {
        tabs.updateActive { $0.splitDiff = split }
    }

    func toggleActiveFileByEdit() {
        guard let current = tabs.activeTab, current.filePath != nil else { return }
        tabs.updateActive { $0.byEdit.toggle() }
        if let updated = tabs.activeTab {
            loadFilePreview(for: updated, refreshing: false)
        }
    }

    // MARK: - Changes Tab Controls

    func setScope(_ next: InspectorScope) {
        guard scope != next else { return }
        scope = next
        selectedChangePath = nil
        changesByEdit = false
        if tabs.activeTab?.kind == .changes {
            loadChangesPreview(refreshing: false)
        }
    }

    func selectChangeFile(_ path: String) {
        guard selectedChangePath != path else { return }
        selectedChangePath = path
        changesByEdit = false
        loadChangesPreview(refreshing: false)
    }

    func toggleChangesByEdit() {
        guard scope == .session else { return }
        changesByEdit.toggle()
        loadChangesPreview(refreshing: false)
    }

    func adjacentChange(_ delta: Int) -> String? {
        let list = scope == .session ? session.index : gitIndex
        guard let currentPath = resolvedSelectedChangePath,
              let index = list.positions[currentPath],
              list.paths.indices.contains(index + delta) else { return nil }
        return list.paths[index + delta]
    }

    func jumpToTranscript(_ anchor: TranscriptAnchor) {
        if isPanelMaximized { isPanelMaximized = false }
        navigation.go(to: anchor)
    }

    private func syncViewportTracking() {
        navigation.tracksViewport = active && tabs.activeTab?.kind == .outline
    }

    // MARK: - Preview Loading & Caching

    private func ensureActiveTabLoaded() {
        guard let activeTab = tabs.activeTab else { return }
        switch activeTab.kind {
        case .file:
            loadFilePreview(for: activeTab, refreshing: true)
        case .changes:
            loadChangesPreview(refreshing: true)
        case .newTab, .outline:
            break
        }
    }

    private func reloadOpenFileTabs(affectedDirectories: Set<String>?) {
        for tab in tabs.tabs {
            guard let path = tab.filePath else { continue }
            let parent = (path as NSString).deletingLastPathComponent
            if affectedDirectories?.contains(parent) != false {
                loadFilePreview(for: tab, refreshing: true)
            }
        }
        if tabs.activeTab?.kind == .changes {
            loadChangesPreview(refreshing: true)
        }
    }

    func reloadFileTab(_ path: String) {
        guard let tab = tabs.tabs.first(where: { $0.filePath == path }) else { return }
        loadFilePreview(for: tab, refreshing: false)
    }

    private func loadFilePreview(for tab: RightWorkbenchTab, refreshing: Bool) {
        guard let path = tab.filePath else { return }
        filePreviewTasks[path]?.cancel()
        let existing = filePreviews[path]
        let sameConfig = existing?.mode == tab.fileViewMode && existing?.byEdit == tab.byEdit
        let previous = (refreshing && sameConfig) ? existing?.preview : nil
        if previous == nil {
            filePreviews[path] = CachedTabPreview(preview: nil, id: UUID(), mode: tab.fileViewMode, byEdit: tab.byEdit)
        }
        let mode = tab.fileViewMode
        let byEdit = tab.byEdit
        let sChange = sessionChange(for: path)
        let gChange = gitChange(for: path)
        filePreviewTasks[path] = Task { [weak self, root] in
            let result: WorkspacePreview
            if mode == .diff {
                if let gChange, let root {
                    result = await GitWorkspaceInspector.preview(gChange, in: root)
                } else if let sChange {
                    result = .diff(WorkspaceDiffSection.session(sChange, byEdit: byEdit))
                } else {
                    result = WorkspaceFileLoader.read(path: path, root: root)
                }
            } else {
                result = WorkspaceFileLoader.read(path: path, root: root)
            }
            if let previous, await result.matches(previous) { return }
            guard !Task.isCancelled, let self,
                  let currentTab = self.tabs.tabs.first(where: { $0.filePath == path }),
                  currentTab.fileViewMode == mode, currentTab.byEdit == byEdit else { return }
            var entry = self.filePreviews[path] ?? CachedTabPreview(preview: nil, mode: mode, byEdit: byEdit)
            if previous != nil { entry.id = UUID() }
            entry.preview = result
            self.filePreviews[path] = entry
        }
    }

    private func loadChangesPreview(refreshing: Bool = false) {
        changesPreviewTask?.cancel()
        guard let path = resolvedSelectedChangePath else {
            changesPreview = nil
            return
        }
        let previous = refreshing ? changesPreview : nil
        if previous == nil {
            changesPreview = nil
            changesPreviewID = UUID()
        }
        let currentScope = scope
        let byEdit = changesByEdit
        let sChange = sessionChange(for: path)
        let gChange = gitChange(for: path)
        changesPreviewTask = Task { [weak self, root] in
            let result: WorkspacePreview
            if currentScope == .session {
                if let sChange {
                    result = .diff(WorkspaceDiffSection.session(sChange, byEdit: byEdit))
                } else {
                    result = .unavailable("当前变更已失效")
                }
            } else if let gChange, let root {
                result = await GitWorkspaceInspector.preview(gChange, in: root)
            } else {
                result = .unavailable("当前变更已失效")
            }
            if let previous, await result.matches(previous) { return }
            guard !Task.isCancelled, let self,
                  self.scope == currentScope,
                  self.resolvedSelectedChangePath == path else { return }
            if previous != nil { self.changesPreviewID = UUID() }
            self.changesPreview = result
        }
    }

    // MARK: - Launchpad Search

    private func searchLaunchpad() {
        launchpadSearchTask?.cancel()
        launchpadMatches = []
        launchpadTruncated = false
        let term = launchpadQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, let reader, !term.isEmpty else {
            launchpadSearching = false
            return
        }
        launchpadSearching = true
        launchpadSearchTask = Task { [weak self, term, launchpadIndex, hidden] in
            do {
                let loaded: WorkspaceDirectoryReader.Index
                if let launchpadIndex {
                    loaded = launchpadIndex
                } else {
                    try await Task.sleep(for: .milliseconds(100))
                    loaded = try await reader.index(showHidden: hidden) { [weak self] partial in
                        let partialMatches = try await partial.matches(term)
                        await self?.publishLaunchpadMatches(partialMatches)
                    }
                }
                let finalMatches = try await loaded.matches(term)
                guard !Task.isCancelled, let self else { return }
                self.launchpadIndex = loaded
                self.launchpadTruncated = loaded.truncated
                self.launchpadMatches = finalMatches
            } catch {
                guard !Task.isCancelled else { return }
            }
            self?.launchpadSearching = false
        }
    }

    private func publishLaunchpadMatches(_ results: [WorkspaceNode]) {
        guard !Task.isCancelled else { return }
        launchpadMatches = results
    }

    // MARK: - References, External Editor & Teardown

    func close() {
        changesPreviewTask?.cancel()
        changesPreviewTask = nil
        changesPreview = nil
        selectedChangePath = nil
        changesByEdit = false
        isPanelMaximized = false
        notice = nil
        noticeTask?.cancel()
        navigation.tracksViewport = false
        setActive(false)
        workspace = nil
        clearLocalWorkspace(dropFileTabs: true)
        tabs.closeAll()
        missing = false
        cache = SessionInspectorCache()
        session = SessionInspectorSnapshot()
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
        if lines != nil {
            tabs.pin(RightWorkbenchTab.fileID(item.path))
        }
        ComposerInsertionCenter.shared.focus(chat)
        insertionID = UUID()
    }

    func editorLink(for item: InspectorSelection, line: Int? = nil, reveal: Bool = false) async -> WorkspaceFileLink? {
        guard active, let root, let workspace else { return nil }
        var start = line
        if !reveal, start == nil, item.source != .files {
            let change = item.source == .session ? sessionChange(for: item.path) : nil
            let individual = item.source == .session && selectedChangePath == item.path && changesByEdit
            let content: WorkspacePreview
            if item.source == .session, let change {
                content = .diff(WorkspaceDiffSection.session(change, byEdit: individual))
            } else if item.source == .git, let gFile = gitChange(for: item.path) {
                content = await GitWorkspaceInspector.preview(gFile, in: root)
            } else {
                content = WorkspaceFileLoader.read(path: item.path, root: root)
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
