import Foundation
import Testing
@testable import Sololab

@MainActor struct RightSidebarLifecycleTests {
    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<120 where !ready() { try await Task.sleep(for: .milliseconds(25)) }
        try #require(ready())
    }

    @Test func inspectorRefreshesOnlyActiveTabAndStopsOnCloseOrBackground() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        let controller = RightSidebarController()
        defer { controller.close() }
        let context = InspectorWorkspace(chatID: UUID(), path: fixture.root.path, missing: false)
        controller.bind(context, tab: .outline, hidden: false, active: true)
        try await waitUntil { controller.watcher.running }
        #expect(controller.git == .idle)
        #expect(controller.tree.nodes.isEmpty)
        #expect(controller.navigation.tracksViewport)
        controller.selectTab(.files)
        try await waitUntil { controller.tree.nodes.count == 1 }
        try fixture.file("new.swift")
        try await waitUntil { controller.tree.nodes.count == 2 }
        #expect(controller.git == .idle)
        controller.setScope(.git)
        controller.selectTab(.changes)
        try await waitUntil { controller.git.files.count == 2 }
        try fixture.file("another.swift")
        try await waitUntil { controller.git.files.count == 3 }
        #expect(controller.tree.nodes.count == 2)
        controller.select(.init(path: "code.txt", source: .git))
        try await waitUntil { controller.preview != nil }
        #expect(controller.preview?.startLine == 1)
        controller.setActive(false)
        #expect(!controller.watcher.running)
        #expect(!controller.refreshingGit)
        try fixture.file("inactive.md")
        try await Task.sleep(for: .milliseconds(650))
        #expect(controller.git.files.count == 3)
        controller.setActive(true)
        try await waitUntil { controller.git.files.count == 4 }
        controller.refresh()
        controller.close()
        #expect(!controller.watcher.running)
        #expect(controller.git == .idle)
        #expect(controller.selection == nil)
        #expect(!controller.refreshingGit)
        #expect(controller.tree.nodes.isEmpty)
        #expect(controller.tree.loading.isEmpty)
        #expect(!controller.tree.searching)
    }

    @Test func staleWorkspaceResultsNeverReplaceIndependentChatOrHistory() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        let controller = RightSidebarController()
        let prior = InspectorWorkspace(chatID: UUID(), path: fixture.root.path, missing: false)
        controller.bind(prior, tab: .changes, hidden: false, active: true)
        controller.setScope(.git)
        try await waitUntil { controller.git.files.count == 1 }
        controller.select(.init(path: "code.txt", source: .git))
        controller.refresh()
        let chat = Conversation("旧记录", .pi, [
            .prompt("文件仍可审阅", []),
            .tool(ToolItem(title: "编辑", diffs: [.init(path: "old.swift", newText: "内容")]))
        ], project: nil)
        controller.bind(.init(chatID: chat.id, path: nil, missing: false), tab: .changes, hidden: false, active: true)
        await controller.updateSession(chat, key: .init(chat: chat, root: nil))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!controller.watcher.running)
        #expect(controller.preview == nil)
        #expect(controller.git == .idle)
        #expect(controller.session.changes.map(\.path) == ["old.swift"])
        controller.bind(.init(chatID: chat.id, path: fixture.root.path, missing: true), tab: .changes, hidden: false, active: true)
        await controller.updateSession(chat, key: .init(chat: chat, root: fixture.root.path))
        #expect(controller.root == nil)
        #expect(controller.missing)
        #expect(!controller.watcher.running)
        #expect(controller.session.outline.turns.count == 1)
        controller.close()
    }
}
