import Foundation
import Observation

@MainActor @Observable final class WorkspaceFileTreeModel {
    private(set) var expanded: Set<String> = []
    private(set) var nodes: [WorkspaceNode] = []
    private(set) var matches: [WorkspaceNode] = []
    private(set) var searching = false
    private(set) var loading: Set<String> = []
    private(set) var truncated = false
    private(set) var error: String?
    var query = "" {
        didSet { if oldValue != query { search() } }
    }
    var filtering: Bool { !term.isEmpty }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ObservationIgnored private var children: [String: [WorkspaceNode]] = [:]
    @ObservationIgnored private var reader: WorkspaceDirectoryReader?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var showHidden = false
    @ObservationIgnored private var index: WorkspaceDirectoryReader.Index?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var loads: [String: Task<Void, Never>] = [:]

    private static func message(for error: Error) -> String {
        switch error {
        case GitReadProcess.Failure.timeout: "读取 Git 忽略规则超时，请重试"
        case GitReadProcess.Failure.oversized: "Git 忽略规则返回的路径过多，请缩小目录范围"
        case GitReadProcess.Failure.unavailable: "无法读取 Git 忽略规则，请检查仓库后重试"
        default: "无法读取目录，请检查访问权限后重试"
        }
    }

    func activate(_ reader: WorkspaceDirectoryReader, showHidden: Bool) {
        if self.reader?.root != reader.root { reset() }
        self.reader = reader
        active = true
        self.showHidden = showHidden
        refresh()
    }

    func setHidden(_ visible: Bool) {
        guard showHidden != visible else { return }
        showHidden = visible
        index = nil
        rebuild()
        search()
    }

    func toggle(_ node: WorkspaceNode) {
        guard active, node.isDirectory else { return }
        if expanded.remove(node.path) != nil {
            expanded = expanded.filter { !$0.hasPrefix(node.path + "/") }
            rebuild()
        } else {
            expanded.insert(node.path)
            expand(node.path)
        }
    }

    func refresh(directories: Set<String>? = nil) {
        guard active else { return }
        error = nil
        index = nil
        var paths = expanded.union([""])
        if let directories { paths.formIntersection(directories) }
        if let reader, !paths.isEmpty {
            // Coalesce repeated refreshes without spawning one Git process per expanded folder.
            refreshTask?.cancel()
            paths.formUnion(loading)
            for path in paths { loads.removeValue(forKey: path)?.cancel() }
            loading.formUnion(paths)
            refreshTask = Task { [weak self, paths] in
                do {
                    let loaded = try await reader.children(of: paths.sorted())
                    guard !Task.isCancelled, let self else { return }
                    for path in paths where self.loads[path] == nil {
                        self.children[path] = loaded[path]
                    }
                    self.rebuild()
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.error = Self.message(for: error)
                }
                self?.loading.subtract(paths)
            }
        }
        search()
    }

    func suspend() {
        active = false
        refreshTask?.cancel()
        refreshTask = nil
        for task in loads.values { task.cancel() }
        loads.removeAll()
        loading.removeAll()
        searchTask?.cancel()
        searchTask = nil
        searching = false
    }

    func reset() {
        suspend()
        reader = nil
        index = nil
        error = nil
        query = ""
        truncated = false
        children = [:]
        nodes = []
        matches = []
        expanded = []
    }

    private func expand(_ path: String) {
        guard let reader else { return }
        error = nil
        loads[path]?.cancel()
        loading.insert(path)
        loads[path] = Task { [weak self] in
            do {
                let loaded = try await reader.children(of: [path])
                guard !Task.isCancelled, let self else { return }
                self.children[path] = loaded[path] ?? []
                self.rebuild()
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = Self.message(for: error)
                self?.expanded.remove(path)
            }
            self?.loading.remove(path)
            self?.loads.removeValue(forKey: path)
        }
    }

    // Cache visibility and ignore results only for expanded levels, including the root.
    private func rebuild() {
        var flat: [WorkspaceNode] = []
        flat.reserveCapacity(nodes.count)
        let open = expanded
        var kept: Set<String> = []
        func visit(_ path: String) {
            for node in children[path] ?? [] where node.visible(showHidden: showHidden) {
                flat.append(node)
                if node.isDirectory && open.contains(node.path) {
                    kept.insert(node.path)
                    visit(node.path)
                }
            }
        }
        visit("")
        for dir in open.union(children.keys).union(loading) where !dir.isEmpty && !kept.contains(dir) {
            children.removeValue(forKey: dir)
            loads.removeValue(forKey: dir)?.cancel()
            loading.remove(dir)
        }
        expanded = kept
        nodes = flat
    }

    private func search() {
        searchTask?.cancel()
        matches = []
        truncated = false
        guard active, let reader, filtering else { searching = false; return }
        searching = true
        searchTask = Task { [weak self, term, index, showHidden] in
            do {
                let loaded: WorkspaceDirectoryReader.Index
                if let index { loaded = index }
                else {
                    try await Task.sleep(for: .milliseconds(120))
                    loaded = try await reader.index(showHidden: showHidden) { [weak self] partial in
                        let results = try await partial.matches(term)
                        await self?.publish(results)
                    }
                }
                let results = try await loaded.matches(term)
                guard !Task.isCancelled, let self else { return }
                self.index = loaded
                self.truncated = loaded.truncated
                self.publish(results)
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = Self.message(for: error)
            }
            self?.searching = false
        }
    }

    private func publish(_ results: [WorkspaceNode]) {
        guard !Task.isCancelled else { return }
        matches = results
    }
}
