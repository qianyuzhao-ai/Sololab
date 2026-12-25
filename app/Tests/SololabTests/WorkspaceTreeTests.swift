import Foundation
import Testing
@testable import Sololab

struct WorkspaceTreeTests {
    @Test func directoryFilteringNaturalOrderAndWorkspaceBoundary() async throws {
        let fixture = try InspectorFixture()
        let external = try InspectorFixture()
        defer { fixture.remove(); external.remove() }
        for path in ["node_modules/dep", ".build/temp", "target/debug", ".DS_Store", ".env.example",
                     ".gitignore", "DerivedData/lib", ".env", "src/a2.swift", "src/a10.swift", "code.txt",
                     "Package.app/Contents/data", "bad.command", "__pycache__/cache", ".venv/abc"] {
            try fixture.file(path)
        }
        let manager = FileManager.default
        try manager.createSymbolicLink(at: fixture.root.appendingPathComponent("outside"), withDestinationURL: external.root)
        try manager.createSymbolicLink(at: fixture.root.appendingPathComponent("go"), withDestinationURL: external.file("out"))
        let reader = try #require(WorkspaceDirectoryReader(path: fixture.root.path))
        let all = try await reader.children(of: ["", "src"])
        let top = try #require(all[""])
        let visible = top.filter { $0.visible(showHidden: false) }
        #expect(visible.map(\.name) == ["src", ".env.example", ".gitignore", "code.txt"])
        #expect(top.contains { $0.name == "node_modules" && $0.ignored })
        #expect(!top.contains { ["outside", "go", "Package.app", "bad.command", ".DS_Store"].contains($0.name) })
        #expect(all["src"]?.map(\.name) == ["a2.swift", "a10.swift"])
        let limited = try await reader.index(showHidden: false, limit: 2)
        #expect(limited.truncated)
        #expect(limited.files.count == 2)
    }

    @Test @MainActor func gitIgnoredFoldersAreLazyAndSearchPreservesExpansion() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file(".gitignore", "node_modules/\n**/.build/\ncore/target/\n")
        for path in ["node_modules/dep", "app/.build/tmp", "app/code.swift", "core/target/a",
                     "app/Workbench.swift", "workbench/related.txt", "core/src/test.rs"] {
            try fixture.file(path)
        }
        let reader = try #require(WorkspaceDirectoryReader(path: fixture.root.path))
        #expect(reader.git)
        let tree = WorkspaceFileTreeModel()
        tree.activate(reader, showHidden: false)
        func settle() async throws {
            for _ in 0..<150 where !tree.loading.isEmpty || tree.searching {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(tree.error == nil)
        }
        try await settle()
        #expect(!tree.nodes.contains { $0.path.contains("/") || $0.name == "node_modules" || $0.name == ".git" })
        let app = try #require(tree.nodes.first { $0.name == "app" })
        tree.toggle(app)
        try await settle()
        #expect(!tree.nodes.contains { $0.name == ".build" })
        tree.setHidden(true)
        #expect(tree.nodes.contains { $0.path == "app/.build" && $0.ignored })
        tree.setHidden(false)
        let previous = tree.nodes
        tree.query = "wkb"
        try await settle()
        #expect(tree.matches.map(\.path) == ["app/Workbench.swift", "workbench/related.txt"])
        tree.query = "src/test"
        try await settle()
        #expect(tree.matches.map(\.path) == ["core/src/test.rs"])
        tree.query = ""
        #expect(tree.nodes == previous)
        #expect(tree.expanded.contains("app"))
        tree.toggle(app)
        #expect(!tree.nodes.contains { $0.path.contains("/") })
        tree.reset()
        #expect(tree.nodes.isEmpty)
    }

    @MainActor @Test func eventsDebounceAndStopImmediately() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        let watcher = WorkspaceFileWatcher()
        #expect(WorkspaceFileWatcher.affectedDirectory(".git/objects/abcdef") == nil)
        #expect(WorkspaceFileWatcher.affectedDirectory(".git/logs/HEAD") == nil)
        #expect(WorkspaceFileWatcher.affectedDirectory("a/.DS_Store") == nil)
        #expect(WorkspaceFileWatcher.affectedDirectory("src/file") == "src")
        var received: [ContinuousClock.Instant] = []
        let started = watcher.start(root: fixture.root) { _ in received.append(.now) }
        try #require(started)
        #expect(watcher.running)
        let start = ContinuousClock.now
        for i in 0..<5 { try fixture.file("event-\(i)") }
        for _ in 0..<100 where received.isEmpty { try await Task.sleep(for: .milliseconds(40)) }
        let delivered = try #require(received.first)
        // Measure callback time. On a busy UI actor a 200 ms sleep may resume much later.
        #expect(delivered - start >= .milliseconds(400))
        #expect(received.count == 1)
        try fixture.file("queued")
        try await Task.sleep(for: .milliseconds(180))
        watcher.stop()
        let beforeStop = received
        #expect(!watcher.running)
        try fixture.file("after-stop")
        try await Task.sleep(for: .milliseconds(650))
        #expect(received == beforeStop)
    }
}

extension WorkspaceTreeTests {
    private actor PageCounts {
        private(set) var values: [Int] = []
        func append(_ count: Int) { values.append(count) }
    }

    @Test func singleLargeDirectoryStreamsBeforeLimitAndCancelsBetweenBatches() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        let limit = ProcessInfo.processInfo.environment["SOLOLAB_TEST_LARGE_TREE"] == "1"
            ? WorkspaceDirectoryReader.indexLimit : 2_050
        #expect(WorkspaceDirectoryReader.indexLimit == 20_000)
        for n in 0...limit {
            try Data().write(to: fixture.root.appendingPathComponent("sample-\(n).swift"))
        }
        let reader = try #require(WorkspaceDirectoryReader(path: fixture.root.path))
        let pages = PageCounts()
        let clock = ContinuousClock.now
        let index = try await reader.index(showHidden: false, limit: limit) { partial in
            await pages.append(partial.files.count)
        }
        let counts = await pages.values
        #expect(counts.first.map { $0 < limit } == true)
        #expect(index.truncated)
        #expect(index.files.count == limit)
        #expect(Set(index.files.map(\.path)).count == limit)
        if limit == WorkspaceDirectoryReader.indexLimit {
            print("工作区流式索引 \(limit) 条，首批 \(counts.first ?? 0) 条，耗时 \(ContinuousClock.now - clock)")
        }
        let task = Task {
            try await reader.index(showHidden: false) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            Issue.record("取消后仍然完成了目录索引")
        } catch is CancellationError {}
    }

    @Test func gitIgnoreChecksCanonicalDescendantsOfInternalDirectoryAlias() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file(".gitignore", "src/ignored.txt\n")
        try fixture.file("src/visible.txt")
        try fixture.file("src/ignored.txt")
        try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("alias"),
                                                   withDestinationURL: fixture.root.appendingPathComponent("src"))
        let reader = try #require(WorkspaceDirectoryReader(path: fixture.root.path))
        let loaded = try await reader.children(of: ["", "alias"])
        #expect(loaded["alias"]?.filter { !$0.ignored }.map(\.path) == ["alias/visible.txt"])
        let index = try await reader.index(showHidden: false)
        #expect(index.files.contains { $0.path == "src/visible.txt" })
        #expect(!index.files.contains { $0.path.hasPrefix("alias/") || $0.name == "ignored.txt" })
    }
}
