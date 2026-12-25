import Darwin
import Foundation
import Testing
@testable import Sololab

@MainActor struct RightSidebarLifecycleTests {
    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<140 where !ready() { try await Task.sleep(for: .milliseconds(25)) }
        try #require(ready())
    }

    @Test func workbenchRefreshesTreeGitDotsAndOpenTabsThenStopsOnCloseOrBackground() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        let controller = RightSidebarController()
        defer { controller.close() }
        let context = InspectorWorkspace(chatID: UUID(), path: fixture.root.path, missing: false)
        controller.bind(context, hidden: false, treeVisible: true, active: true)
        controller.openOutline()
        try await waitUntil { controller.watcher.running && controller.tree.nodes.count == 1 && controller.git.files.count == 1 }
        #expect(controller.navigation.tracksViewport)
        #expect(controller.gitStatuses["code.txt"] == .modified)

        try fixture.file("nested/sub/new.swift")
        try await waitUntil { controller.git.files.count == 2 && controller.tree.nodes.count == 2 }
        #expect(controller.gitStatuses["nested/sub/new.swift"] == .untracked)
        #expect(controller.dirtyFolders.contains("nested"))
        #expect(controller.dirtyFolders.contains("nested/sub"))

        controller.openChanges(scope: .git, selecting: "code.txt")
        #expect(!controller.navigation.tracksViewport)
        try await waitUntil { controller.changesPreview != nil }
        #expect(controller.changesPreview?.startLine == 1)

        controller.setActive(false)
        #expect(!controller.watcher.running)
        #expect(!controller.refreshingGit)
        try fixture.file("inactive.md")
        try await Task.sleep(for: .milliseconds(650))
        #expect(controller.git.files.count == 2)

        controller.setActive(true)
        try await waitUntil { controller.git.files.count == 3 }
        controller.close()
        #expect(!controller.watcher.running)
        #expect(controller.git == .idle)
        #expect(controller.gitStatuses.isEmpty)
        #expect(controller.dirtyFolders.isEmpty)
        #expect(controller.tabs.tabs.isEmpty)
        #expect(!controller.refreshingGit)
        #expect(controller.tree.nodes.isEmpty)
        #expect(controller.tree.loading.isEmpty)
        #expect(!controller.tree.searching)
    }

    @Test func sameWorkspaceKeepsFileTabsWhileDifferentOrUnboundWorkspaceClearsThem() async throws {
        let fixture = try InspectorFixture()
        let secondFixture = try InspectorFixture()
        defer { fixture.remove(); secondFixture.remove() }
        try fixture.repository()
        try secondFixture.file("other.md", "# Other")

        let controller = RightSidebarController()
        defer { controller.close() }
        let chatA = UUID()
        let chatB = UUID()
        controller.bind(.init(chatID: chatA, path: fixture.root.path, missing: false), hidden: false, active: true)
        try await waitUntil { controller.git.files.count == 1 }
        controller.openFile("code.txt", pin: true)
        controller.openOutline()
        #expect(controller.tabs.tabs.count == 2)

        // Switching to another chat in the SAME workspace directory keeps open file tabs
        controller.bind(.init(chatID: chatB, path: fixture.root.path, missing: false), hidden: false, active: true)
        #expect(controller.tabs.tabs.contains { $0.filePath == "code.txt" })

        // Switching to a different workspace directory drops previous workspace file tabs
        controller.bind(.init(chatID: UUID(), path: secondFixture.root.path, missing: false), hidden: false, active: true)
        #expect(!controller.tabs.tabs.contains { $0.filePath == "code.txt" })
        #expect(controller.tabs.tabs.map(\.kind) == [.outline])

        // Switching to an unbound standalone chat stops watcher and clears local state while keeping ACP history
        let standalone = Conversation("旧记录", .pi, [
            .prompt("文件仍可审阅", []),
            .tool(ToolItem(title: "编辑", diffs: [.init(path: "old.swift", newText: "内容")]))
        ], project: nil)
        controller.bind(.init(chatID: standalone.id, path: nil, missing: false), hidden: false, active: true)
        await controller.updateSession(standalone, key: .init(chat: standalone, root: nil))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!controller.watcher.running)
        #expect(controller.git == .idle)
        #expect(controller.session.changes.map(\.path) == ["old.swift"])

        controller.bind(.init(chatID: standalone.id, path: fixture.root.path, missing: true), hidden: false, active: true)
        await controller.updateSession(standalone, key: .init(chat: standalone, root: fixture.root.path))
        #expect(controller.root == nil)
        #expect(controller.missing)
        #expect(!controller.watcher.running)
        #expect(controller.session.outline.turns.count == 1)
    }
}

extension RightSidebarLifecycleTests {
    @Test func missingWorkspacePreservesHistoryAndCanRebindAtSamePath() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.file("before.swift")
        let chat = Conversation("历史", .pi, [
            .prompt("修改", []),
            .tool(ToolItem(title: "编辑", diffs: [.init(path: "before.swift", newText: "内容")]))
        ])
        let context = InspectorWorkspace(chatID: chat.id, path: fixture.root.path, missing: false)
        let controller = RightSidebarController()
        defer { controller.close() }
        controller.bind(context, hidden: false, active: true)
        await controller.updateSession(chat, key: .init(chat: chat, root: context.path))
        try await waitUntil { controller.tree.nodes.count == 1 }
        let history = controller.session.id
        controller.openFile("before.swift", pin: true)
        try await waitUntil { controller.filePreviews["before.swift"]?.preview != nil }

        fixture.remove()
        try await waitUntil { controller.missing }
        #expect(!controller.watcher.running)
        #expect(controller.tabs.tabs.isEmpty)
        #expect(controller.tree.nodes.isEmpty)
        #expect(controller.session.id == history)

        try fixture.file("after.swift")
        controller.refresh()
        try await waitUntil { controller.tree.nodes.first?.path == "after.swift" }
        #expect(!controller.missing)
        #expect(controller.watcher.running)

        controller.bind(.init(chatID: chat.id, path: context.path, missing: true), hidden: false, active: true)
        #expect(controller.root == nil)
        #expect(controller.missing)
        #expect(controller.session.id == history)

        controller.bind(context, hidden: false, active: true)
        try await waitUntil { controller.tree.nodes.first?.path == "after.swift" }
        #expect(controller.session.outline.turns.count == 1)
        #expect(controller.session.changes.first?.path == "before.swift")
    }

    @Test func changesToGitMembershipRefreshTheIgnoreRules() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.file(".gitignore", "generated/\n")
        try fixture.file("generated/test.txt")
        let controller = RightSidebarController()
        defer { controller.close() }
        controller.bind(.init(chatID: UUID(), path: fixture.root.path, missing: false), hidden: false, active: true)
        try await waitUntil { controller.tree.nodes.contains { $0.name == "generated" } }
        try fixture.repository()
        try await waitUntil { controller.tree.nodes.map(\.name) == [".gitignore", "code.txt"] }
        controller.setActive(false)
        controller.tree.query = "code"
        controller.refresh()
        #expect(!controller.tree.searching)
        #expect(!controller.watcher.running)
        controller.setActive(true)
        try await waitUntil { controller.tree.matches.first?.name == "code.txt" }
    }
}

extension RightSidebarLifecycleTests {
    nonisolated private static func gitChildren(in root: URL) -> Set<pid_t> {
        var children = [pid_t](repeating: 0, count: 128)
        let count = children.withUnsafeMutableBytes { proc_listchildpids(getpid(), $0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        return Set(children.prefix(Int(count)).filter { pid in
            var name = [UInt8](repeating: 0, count: 64)
            let length = name.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
            guard length > 0, String(decoding: name.prefix(Int(length)), as: UTF8.self) == "git" else { return false }
            var info = proc_vnodepathinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return false }
            let cwd = withUnsafeBytes(of: &info.pvi_cdir.vip_path) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            return URL(fileURLWithPath: cwd).standardizedFileURL.path == root.standardizedFileURL.path
        })
    }

    nonisolated private static func populate(_ fixture: InspectorFixture) async throws {
        try fixture.repository()
        for n in 0..<4_000 {
            try Data().write(to: fixture.root.appendingPathComponent("untracked-\(n)"))
        }
    }

    @Test func closingWithALiveGitChildStopsQueriesAndFurtherFileEvents() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try await Self.populate(fixture)
        let controller = RightSidebarController()
        defer { controller.close() }
        controller.bind(.init(chatID: UUID(), path: fixture.root.path, missing: false), hidden: false, active: true)
        var observed = Set<pid_t>()
        for _ in 0..<6 where observed.isEmpty {
            for _ in 0..<200 {
                observed = Self.gitChildren(in: fixture.root)
                if !observed.isEmpty { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            if observed.isEmpty { controller.refresh() }
        }
        try #require(!observed.isEmpty)
        #expect(controller.watcher.running)
        controller.close()
        #expect(!controller.watcher.running)
        try await waitUntil { Self.gitChildren(in: fixture.root).isEmpty }
        try fixture.file("after-close.swift")
        var residual = Set<pid_t>()
        let until = ContinuousClock.now + .milliseconds(2_200)
        while ContinuousClock.now < until {
            residual.formUnion(Self.gitChildren(in: fixture.root))
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(residual.isEmpty)
        #expect(controller.git == .idle)
        #expect(!controller.watcher.running)
    }
}

extension RightSidebarLifecycleTests {
    @Test func unrelatedWritesDoNotResetOpenFileOrChangesTabButRealEditsReloadIt() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        let controller = RightSidebarController()
        defer { controller.close() }
        controller.bind(.init(chatID: UUID(), path: fixture.root.path, missing: false), hidden: false, active: true)
        try await waitUntil { controller.tree.nodes.count == 1 }

        controller.openFile("code.txt", pin: true)
        try await waitUntil { controller.filePreviews["code.txt"]?.preview != nil }
        let openedID = controller.filePreviews["code.txt"]?.id

        try fixture.file("unrelated.swift")
        try await waitUntil { controller.tree.nodes.count == 2 }
        #expect(controller.filePreviews["code.txt"]?.id == openedID)

        try fixture.file("code.txt", "updated\n")
        try await waitUntil {
            controller.filePreviews["code.txt"]?.id != openedID
                && controller.filePreviews["code.txt"]?.preview != nil
        }
        guard case let .source(lines) = controller.filePreviews["code.txt"]?.preview else {
            Issue.record("文件发生改动后应重载源码标签")
            return
        }
        #expect(lines == ["updated"])

        controller.openChanges(scope: .git, selecting: "code.txt")
        try await waitUntil { controller.changesPreview != nil }
        let diffID = controller.changesPreviewID
        try fixture.file("another.swift")
        try await waitUntil { controller.git.files.count == 3 }
        try await Task.sleep(for: .milliseconds(150))
        #expect(controller.changesPreviewID == diffID)

        try fixture.file("code.txt", "new text\n")
        try await waitUntil { controller.changesPreviewID != diffID && controller.changesPreview != nil }
        guard case let .diff(sections) = controller.changesPreview else {
            Issue.record("Git 文件内容变化后应重载变更对比标签")
            return
        }
        #expect(sections.first?.lines.last?.text == "new text")
    }
}
