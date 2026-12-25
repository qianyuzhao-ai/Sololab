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
        func shortcut(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil,
                                                     characters: characters, charactersIgnoringModifiers: characters,
                                                     isARepeat: false, keyCode: keyCode))
            return window.performKeyEquivalent(with: event)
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
        func mouse(_ type: NSEvent.EventType, on view: NSView, at point: NSPoint) throws {
            let hostWindow = try #require(view.window)
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hostWindow.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            hostWindow.sendEvent(event)
        }
        func click(_ view: NSView, at point: NSPoint) throws {
            try #require(view.hitTest(view.convert(point, to: view.superview)) != nil)
            try mouse(.leftMouseDown, on: view, at: point)
            try mouse(.leftMouseUp, on: view, at: point)
        }
        func drag(_ start: NSPoint, dx: CGFloat = 0, dy: CGFloat = 0) async throws {
            let location = host.convert(start, to: host.superview)
            let target = host.hitTest(location)
            let grips = views(host).compactMap { $0 as? InspectorResizeTarget.Grip }
            let frames = grips.map { $0.convert($0.bounds, to: host) }
            try #require(target is InspectorResizeTarget.Grip, "未命中分隔条 \(start) 实际位置 \(frames)")
            try mouse(.leftMouseDown, on: host, at: start)
            for progress: CGFloat in [0.25, 0.5, 1] {
                try await Task.sleep(for: .milliseconds(30))
                let point = NSPoint(x: start.x + dx * progress, y: start.y + dy * progress)
                try mouse(.leftMouseDragged, on: host, at: point)
            }
            try mouse(.leftMouseUp, on: host, at: NSPoint(x: start.x + dx, y: start.y + dy))
            try await settle()
        }
        // SwiftUI gesture recognizers need an ordered window to dispatch mouse events.
        // Keep it transparent and offscreen, and never activate the test application.
        func prepare(_ window: NSWindow) {
            window.alphaValue = 0
            window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
            window.orderFront(nil)
        }
        prepare(window)
        defer { window.orderOut(nil) }
        try await settle()
        let handle = DS.Size.resizeHandleWidth / 2
        let start = NSPoint(x: host.bounds.width - settings.rightSidebarWidth + handle, y: host.bounds.midY)
        try await drag(start, dx: -60)
        #expect(abs(settings.rightSidebarWidth - 340) < 1)
        #expect(AppSettings(defaults: defaults).rightSidebarWidth == settings.rightSidebarWidth)
        settings.rightSidebarTab = .changes
        inspector.setScope(.session)
        try await settle()
        inspector.select(.init(path: "code.txt", source: .session))
        try await settle()
        let vertical = NSPoint(x: host.bounds.width - settings.rightSidebarWidth / 2,
                               y: host.bounds.height - inspector.previewHeight + handle)
        try await drag(vertical, dy: -32)
        #expect(abs(inspector.previewHeight - (DS.Size.rightSidebarInlinePreviewHeight + 32)) < 1)
        settings.rightSidebarTab = .files
        window.setContentSize(NSSize(width: 800, height: 680))
        try await settle()
        try click(host, at: NSPoint(x: host.bounds.width - DS.Size.rightSidebarMinWidth + handle, y: host.bounds.midY))
        try await settle()
        #expect(abs(settings.rightSidebarWidth - 340) < 1)
        settings.rightSidebarWidth = DS.Size.rightSidebarWidth
        let toolbar = try #require(window.toolbar)
        #expect(toolbar.items.contains { $0.toolTip == "隐藏右侧栏  ⌥⌘I" })
        let toggle = try shortcut("i", keyCode: 34, modifiers: [.option, .command])
        try await settle()
        #expect(toggle && !settings.isRightSidebarPresented)
        #expect(inspector.workspace == nil && !inspector.watcher.running)
        let buttonView = try #require(toolbar.items.first { $0.label == "显示右侧栏" }?.view)
        try click(buttonView, at: NSPoint(x: buttonView.bounds.midX, y: buttonView.bounds.midY))
        try await settle()
        #expect(settings.isRightSidebarPresented)
        window.setContentSize(NSSize(width: 660, height: 680))
        try await settle()
        let escape = try shortcut("\u{1b}", keyCode: 53)
        try await settle()
        #expect(escape && !settings.isRightSidebarPresented)
        let custom = ShortcutBinding(key: "i", keyCode: 34, modifiers: [.command, .shift])
        try settings.shortcuts.setBinding(custom, for: .toggleRightSidebar).get()
        try await settle()
        #expect(toolbar.items.contains { $0.toolTip == "显示右侧栏  ⇧⌘I" })
        let rebound = try shortcut("i", keyCode: 34, modifiers: [.shift, .command])
        try await settle()
        #expect(rebound && settings.isRightSidebarPresented)
        try click(host, at: NSPoint(x: DS.Space.lg, y: host.bounds.midY))
        try await settle()
        #expect(!settings.isRightSidebarPresented)
        window.setContentSize(NSSize(width: 840, height: 680))
        settings.isRightSidebarPresented = true
        try await settle()
        let left = try shortcut("s", keyCode: 1, modifiers: [.command, .control])
        try await settle()
        #expect(left && !settings.isRightSidebarPresented)
        let popover = SessionSummaryController()
        defer { popover.shutdown() }
        popover.setPresented(true, chat: chat, workspacePath: fixture.root.path)
        let content = SessionSummaryPopoverView(chat: chat, store: store, projectInfo: store.workspaceProjects.first,
                                                controller: popover, showGitChanges: {
            inspector.showGitChanges(from: popover, chat: chat, path: fixture.root.path, settings: settings)
        })
        let popoverHost = NSHostingView(rootView: content)
        let popoverWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 620),
                                     styleMask: .borderless, backing: .buffered, defer: false)
        popoverWindow.contentView = popoverHost
        prepare(popoverWindow)
        defer { popoverWindow.orderOut(nil); popoverWindow.contentView = nil }
        try await settle()
        popoverHost.layoutSubtreeIfNeeded()
        guard case let .repository(status) = popover.gitState else {
            Issue.record("摘要未载入测试仓库")
            return
        }
        #expect(status.dirtyFileCount == 3)
        // Center of the count in this fixture's two-line workspace card.
        try click(popoverHost, at: NSPoint(x: popoverHost.bounds.width - 44,
                                            y: popoverHost.isFlipped ? 126 : popoverHost.bounds.height - 126))
        try await settle()
        #expect(!popover.isPresented)
        #expect(settings.isRightSidebarPresented && settings.rightSidebarTab == .changes)
        #expect(inspector.scope == .git)
        inspector.setActive(true)
        try await settle()
        #expect(inspector.git.files.count == 3)
        settings.rightSidebarTab = .files
        try await settle()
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
