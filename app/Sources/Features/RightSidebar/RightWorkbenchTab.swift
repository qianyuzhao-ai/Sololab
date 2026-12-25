import Foundation

enum WorkspaceFileViewMode: String, Equatable, Sendable {
    case rendered
    case raw
    case diff
}

enum RightWorkbenchTabKind: Hashable, Sendable {
    case newTab(UUID)
    case file(String)
    case changes
    case outline
}

struct RightWorkbenchTab: Identifiable, Equatable, Sendable {
    let id: String
    let kind: RightWorkbenchTabKind
    var isPinned: Bool
    var fileViewMode: WorkspaceFileViewMode
    var splitDiff: Bool = false
    var byEdit: Bool = false

    static func newTab(id: UUID = UUID()) -> Self {
        Self(id: "newtab:\(id.uuidString)", kind: .newTab(id), isPinned: true, fileViewMode: .rendered)
    }

    static func file(_ path: String, pinned: Bool, mode: WorkspaceFileViewMode? = nil) -> Self {
        let resolvedMode = mode ?? (Self.isMarkdownPath(path) ? .rendered : .raw)
        return Self(id: Self.fileID(path), kind: .file(path), isPinned: pinned, fileViewMode: resolvedMode)
    }

    static var changes: Self {
        Self(id: "func:changes", kind: .changes, isPinned: true, fileViewMode: .diff)
    }

    static var outline: Self {
        Self(id: "func:outline", kind: .outline, isPinned: true, fileViewMode: .rendered)
    }

    static func fileID(_ path: String) -> String { "file:\(path)" }

    static func isMarkdownPath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext == "md" || ext == "markdown" || ext == "mdx"
    }

    var filePath: String? {
        guard case let .file(path) = kind else { return nil }
        return path
    }

    var isNewTab: Bool {
        if case .newTab = kind { return true }
        return false
    }

    var isMarkdownFile: Bool {
        guard let filePath else { return false }
        return Self.isMarkdownPath(filePath)
    }

    func displayTitle(duplicates: Set<String>) -> String {
        switch kind {
        case .newTab:
            return "新标签页"
        case let .file(path):
            return InspectorLabel.file(path, duplicates: duplicates)
        case .changes:
            return "变更对比"
        case .outline:
            return "会话大纲"
        }
    }
}

/// Manages open tabs inside the docked right workbench panel:
/// - Single-click on a file reuses the unique transient (italic) file tab;
/// - Double-click (or explicit pin / line reference / search) pins the tab permanently;
/// - Picking any target while on a `.newTab` replaces that start tab in-place;
/// - Closing all tabs leaves `tabs` empty while the right panel remains docked on the start page.
struct RightWorkbenchTabStack: Equatable, Sendable {
    private(set) var tabs: [RightWorkbenchTab] = []
    private(set) var activeID: String?

    var activeTab: RightWorkbenchTab? {
        guard let activeID, let index = tabs.firstIndex(where: { $0.id == activeID }) else { return nil }
        return tabs[index]
    }

    var activeIndex: Int? {
        guard let activeID else { return nil }
        return tabs.firstIndex(where: { $0.id == activeID })
    }

    var activeFilePath: String? {
        activeTab?.filePath
    }

    var duplicateFileNames: Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for path in tabs.compactMap(\.filePath) {
            let name = (path as NSString).lastPathComponent
            if !seen.insert(name).inserted { duplicates.insert(name) }
        }
        return duplicates
    }

    mutating func openNewTab() {
        if let current = activeTab, current.isNewTab { return }
        let tab = RightWorkbenchTab.newTab()
        tabs.append(tab)
        activeID = tab.id
    }

    mutating func openFile(_ path: String, pin: Bool = false, mode: WorkspaceFileViewMode? = nil) {
        let targetID = RightWorkbenchTab.fileID(path)
        if let existingIndex = tabs.firstIndex(where: { $0.id == targetID }) {
            if pin { tabs[existingIndex].isPinned = true }
            if let mode { tabs[existingIndex].fileViewMode = mode }
            activeID = targetID
            return
        }

        if let currentIndex = activeIndex, tabs[currentIndex].isNewTab {
            let replacement = RightWorkbenchTab.file(path, pinned: true, mode: mode)
            tabs[currentIndex] = replacement
            activeID = replacement.id
            return
        }

        if !pin, let transientIndex = tabs.firstIndex(where: { !$0.isPinned && $0.filePath != nil }) {
            let replacement = RightWorkbenchTab.file(path, pinned: false, mode: mode)
            tabs[transientIndex] = replacement
            activeID = replacement.id
            return
        }

        let created = RightWorkbenchTab.file(path, pinned: pin, mode: mode)
        tabs.append(created)
        activeID = created.id
    }

    mutating func openChanges(splitDiff: Bool? = nil) {
        openSingleton(.changes) { tab in
            if let splitDiff { tab.splitDiff = splitDiff }
        }
    }

    mutating func openOutline() {
        openSingleton(.outline)
    }

    private mutating func openSingleton(_ prototype: RightWorkbenchTab, update: (inout RightWorkbenchTab) -> Void = { _ in }) {
        let currentNewTabIndex = activeIndex.flatMap { tabs[$0].isNewTab ? $0 : nil }
        if let existingIndex = tabs.firstIndex(where: { $0.id == prototype.id }) {
            update(&tabs[existingIndex])
            activeID = prototype.id
            if let newIndex = currentNewTabIndex, newIndex != existingIndex {
                tabs.remove(at: newIndex)
            }
            return
        }
        var created = prototype
        update(&created)
        if let newIndex = currentNewTabIndex {
            tabs[newIndex] = created
        } else {
            tabs.append(created)
        }
        activeID = created.id
    }

    mutating func activate(_ id: String) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeID = id
    }

    mutating func pin(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].isPinned = true
    }

    mutating func pinActive() {
        guard let activeID else { return }
        pin(activeID)
    }

    mutating func updateActive(_ transform: (inout RightWorkbenchTab) -> Void) {
        guard let index = activeIndex else { return }
        transform(&tabs[index])
    }

    mutating func updateTab(id: String, _ transform: (inout RightWorkbenchTab) -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        transform(&tabs[index])
    }

    mutating func close(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = activeID == id
        tabs.remove(at: index)
        if tabs.isEmpty {
            activeID = nil
        } else if wasActive {
            let nextIndex = min(index, tabs.count - 1)
            activeID = tabs[nextIndex].id
        }
    }

    mutating func closeOthers(keeping id: String) {
        guard let kept = tabs.first(where: { $0.id == id }) else { return }
        tabs = [kept]
        activeID = kept.id
    }

    mutating func closeAll() {
        tabs.removeAll()
        activeID = nil
    }

    mutating func removeFileTabs() {
        tabs.removeAll { $0.filePath != nil }
        if let activeID, !tabs.contains(where: { $0.id == activeID }) {
            self.activeID = tabs.last?.id
        }
    }
}
