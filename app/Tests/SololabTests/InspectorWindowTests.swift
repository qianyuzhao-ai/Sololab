import AppKit
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct InspectorWindowTests {
    @Test func workbenchKeepsInspectorAndComposerAtAllBreakpoints() async throws {
        _ = NSApplication.shared
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file("Sources/Workspace/ReadMe.md")
        try fixture.file("Sources/ImageView.swift")
        let name = "inspector-window.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.isRightSidebarPresented = true
        settings.autoRefreshHistory = false
        let chat = Conversation("代码审阅", .codex, [
            .prompt("帮我检查这个文件", []),
            .tool(ToolItem(id: "first", kind: .edit, title: "编辑文件", diffs: [
                FileDiff(path: "code.txt", oldText: "hello\nworld", newText: "hello\nSololab"),
                FileDiff(path: "Sources/Workspace/ReadMe.md", oldText: "原始文档", newText: "新文档"),
                FileDiff(path: "Sources/ImageView.swift", newText: "struct ImageView: View { }")
            ])),
            .prose("这里有三处文件改动。\n\n请核对文件名及内容。"),
            .prompt("列出后续计划", []),
            .plan(PlanSnapshot(markdown: "# 计划\n\n- 检查文件\n- 运行测试", entries: [
                PlanEntry(content: "检查文件", status: .completed),
                PlanEntry(content: "运行测试", status: .inProgress)
            ])),
            .tool(ToolItem(id: "child", title: "Agent", subagent: SubagentSnapshot(
                sessionId: "a", title: "代码审阅", status: .inProgress, recentSteps: ["检查改动"]
            )))
        ], project: "Inspector")
        let second = Conversation("独立对话", .pi, [.prompt("切换后保留右侧栏", [])], project: nil)
        let store = WorkbenchStore(chats: [chat, second], projects: [WorkspaceProject(name: "Inspector", path: fixture.root.path)])
        store.launch = nil
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let summary = SessionSummaryController()
        let quota = QuotaController(store: store, engine: engine, notchCoordinator: NotchCoordinator())
        let inspector = RightSidebarController()
        defer { quota.stop(); summary.shutdown(); inspector.close() }
        let root = Workbench(store: store, engine: engine, settings: settings,
                             notifications: NotificationCoordinator(store: store, settings: settings),
                             quota: quota, sessionSummary: summary, inspector: inspector)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1260, height: 760),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar()
        window.contentView = host
        defer { window.contentView = nil }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(480))
            host.layoutSubtreeIfNeeded()
        }
        func snapshot(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["SOLOLAB_TEST_SNAPSHOTS"] else { return }
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
        try await settle()
        inspector.setActive(true)
        try await settle()
        #expect(inspector.workspace?.chatID == chat.id)
        #expect(inspector.count == 3)
        inspector.select(.init(path: "code.txt", source: .session))
        try await settle()
        try snapshot("changes")
        let titlebar = window.frame.height - window.contentLayoutRect.height
        for (width, tab) in [(1040, RightSidebarTab.changes), (1039, .files), (840, .outline),
                             (760, .files), (759, .outline), (480, .changes), (1190, .files)] {
            settings.rightSidebarTab = tab
            let size = NSSize(width: CGFloat(width), height: width == 480 ? DS.Size.windowMinHeight + titlebar : 680)
            window.setContentSize(size)
            try await settle()
            if width == 480 {
                inspector.setScope(.git)
                try await settle()
                inspector.select(.init(path: "code.txt", source: .git))
                try await settle()
            }
            try snapshot("width-\(width)")
            let all = views(host)
            let split = try #require(all.compactMap { $0 as? NSSplitView }.first)
            let sidebar = try #require(split.arrangedSubviews.first)
            let editor = try #require(all.compactMap { $0 as? Editor.ComposerTextView }.first?.enclosingScrollView)
            let frame = editor.convert(editor.bounds, to: host)
            #expect(host.bounds.contains(frame), "宽度 \(width) 输入框越界 \(frame)")
            #expect(window.contentMinSize.width <= DS.Size.windowMinWidth + 1)
            #expect(host.bounds.width <= size.width + 1)
            #expect(host.bounds.height <= size.height + 1)
            #expect(settings.isRightSidebarPresented)
            #expect(split.isSubviewCollapsed(sidebar) == (width < 1040), "宽度 \(width) 左栏状态错误")
            if width < 760 {
                #expect(frame.width > size.width / 2, "抽屉不应挤压输入框")
            } else {
                #expect(frame.maxX < size.width - DS.Size.rightSidebarMinWidth, "内嵌侧栏不能遮挡输入框")
            }
        }
        store.current = second
        try await settle()
        #expect(settings.isRightSidebarPresented)
        #expect(settings.rightSidebarTab == .files)
        #expect(inspector.workspace?.chatID == second.id)
        #expect(inspector.selection == nil)
        #expect(inspector.session.changes.isEmpty)
        #expect(!inspector.watcher.running)
        settings.isRightSidebarPresented = false
        try await settle()
        #expect(inspector.workspace == nil)
    }
}
