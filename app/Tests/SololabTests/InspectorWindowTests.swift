import AppKit
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct InspectorWindowTests {
    @Test func workbenchKeepsDockedRightPanelTabsAndComposerAcrossAllTiers() async throws {
        _ = NSApplication.shared
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file("CHANGELOG.md", "# 更新日志\n\n## 0.2.4\n\n- 多标签固定右侧工作台\n")
        try fixture.file("Sources/Workspace/ReadMe.md", "# ReadMe\n")
        try fixture.file("Sources/ImageView.swift", "import SwiftUI\nstruct ImageView: View { var body: some View { EmptyView() } }\n")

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
        let second = Conversation("独立对话", .pi, [.prompt("切换后保留右侧面板与功能标签", [])], project: nil)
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 780),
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

        try await settle()
        inspector.setActive(true)
        try await settle()
        #expect(inspector.workspace?.chatID == chat.id)
        #expect(inspector.session.changes.count == 3)

        // Open Markdown file tab (rendered preview), Changes tab, and Outline tab side-by-side
        inspector.openFile("CHANGELOG.md", pin: true)
        inspector.openChanges(scope: .session)
        inspector.openOutline()
        inspector.activateTab(RightWorkbenchTab.fileID("CHANGELOG.md"))
        try await settle()
        #expect(inspector.tabs.tabs.count == 3)

        let titlebar = window.frame.height - window.contentLayoutRect.height
        for width in [1440, 1439, 1180, 960, 959, 720, 600, 599, 480, 1280] {
            let size = NSSize(width: CGFloat(width), height: width == 480 ? DS.Size.windowMinHeight + titlebar : 720)
            window.setContentSize(size)
            try await settle()
            let all = views(host)
            let split = try #require(all.compactMap { $0 as? NSSplitView }.first)
            let sidebar = try #require(split.arrangedSubviews.first)
            #expect(window.contentMinSize.width <= DS.Size.windowMinWidth + 1)
            #expect(host.bounds.width <= size.width + 1)
            #expect(host.bounds.height <= size.height + 1)
            #expect(settings.isRightSidebarPresented)
            #expect(split.isSubviewCollapsed(sidebar) == (width < 1440), "宽度 \(width) 左历史会话栏折叠状态错误")

            if width >= Int(DS.Size.rightPanelMaximizeThreshold) {
                let editor = try #require(all.compactMap { $0 as? Editor.ComposerTextView }.first?.enclosingScrollView)
                let frame = editor.convert(editor.bounds, to: host)
                #expect(host.bounds.contains(frame), "宽度 \(width) 输入框越界 \(frame)")
                #expect(frame.maxX <= size.width - DS.Size.rightPanelMinWidth + 1, "宽度 \(width) 右侧面板与对话区冲突")
            } else {
                // Below 600pt, right workbench maximizes inline without crushing the composer off-bounds
                let editors = all.compactMap { $0 as? Editor.ComposerTextView }
                #expect(editors.isEmpty, "宽度 \(width) 下右侧面板应内嵌最大化展示")
            }
        }

        // Closing all tabs keeps the right workbench docked on the Browser-Style Launchpad
        inspector.closeAllTabs()
        try await settle()
        #expect(settings.isRightSidebarPresented)
        #expect(inspector.tabs.tabs.isEmpty)
        inspector.openNewTab()
        inspector.openFile("CHANGELOG.md", pin: false)
        #expect(inspector.tabs.tabs.count == 1 && inspector.tabs.activeTab?.isPinned == true)
        try await settle()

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
        func dragGrip(_ grip: InspectorResizeTarget.Grip, dx: CGFloat) async throws {
            let rect = grip.convert(grip.bounds, to: host)
            let start = NSPoint(x: rect.midX, y: rect.midY)
            try mouse(.leftMouseDown, on: host, at: start)
            for progress: CGFloat in [0.25, 0.5, 1] {
                try await Task.sleep(for: .milliseconds(30))
                try mouse(.leftMouseDragged, on: host, at: NSPoint(x: start.x + dx * progress, y: start.y))
            }
            try mouse(.leftMouseUp, on: host, at: NSPoint(x: start.x + dx, y: start.y))
            try await settle()
        }
        func prepare(_ window: NSWindow) {
            window.alphaValue = 0
            window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
            window.orderFront(nil)
        }

        func snapshot(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["SOLOLAB_TEST_SNAPSHOTS"] else { return }
            let target = window.contentView?.superview ?? host
            let rep = try #require(target.bitmapImageRepForCachingDisplay(in: target.bounds))
            target.cacheDisplay(in: target.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }

        prepare(window)
        defer { window.orderOut(nil) }
        window.setContentSize(NSSize(width: 1280, height: 720))
        try await settle()

        // Full-height split verification: titlebar is transparent/hidden and primary divider spans full height to y=0
        #expect(window.titleVisibility == .hidden && window.titlebarAppearsTransparent)
        let grips = views(host)
            .compactMap { $0 as? InspectorResizeTarget.Grip }
            .sorted { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }
        try #require(grips.count == 2, "应同时存在对话分隔条与内嵌目录树分隔条，实际 \(grips.count)")
        let primaryDividerRect = grips[0].convert(grips[0].bounds, to: host)
        #expect(primaryDividerRect.height >= host.bounds.height - 2, "主分屏分隔线应直通窗口顶边，实际 \(primaryDividerRect)")
        try snapshot("split-workbench-1280")

        // Drag primary Conversation <-> RightWorkbench divider all the way rightward (+650pt -> clamped to 1280 - 260 - 6 = 1014pt),
        // shrinking RightWorkbench down to 260pt and verifying the embedded directory tree auto-collapses out of the way!
        try await dragGrip(grips[0], dx: 650)
        #expect(abs(settings.conversationSplitWidth - 1014) < 2, "主分屏应能一路拖至右侧最小 260pt，实际 chatWidth=\(settings.conversationSplitWidth)")
        let collapsedGrips = views(host)
            .compactMap { $0 as? InspectorResizeTarget.Grip }
            .sorted { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }
        #expect(collapsedGrips.count == 1, "右侧面板缩至 260pt 时内嵌目录树应自动折叠，实际分隔条数 \(collapsedGrips.count)")
        #expect(host.bounds.width <= 1281, "缩至 260pt 紧凑宽度时不应撑大宿主视图最小宽度")

        // Drag primary divider back leftward (-564pt -> 450pt), verifying the embedded directory tree automatically restores!
        try await dragGrip(collapsedGrips[0], dx: -564)
        #expect(abs(settings.conversationSplitWidth - 450) < 2)
        #expect(AppSettings(defaults: defaults).conversationSplitWidth == settings.conversationSplitWidth)

        // Drag internal Stage <-> EmbeddedTree divider leftward by -32pt (widening tree by +32pt)
        let refreshedGrips = views(host)
            .compactMap { $0 as? InspectorResizeTarget.Grip }
            .sorted { $0.convert($0.bounds, to: host).minX < $1.convert($1.bounds, to: host).minX }
        #expect(refreshedGrips.count == 2, "右侧面板拉宽回 >= 434pt 后内嵌目录树应自动恢复")
        try await dragGrip(try #require(refreshedGrips.last), dx: -32)
        #expect(abs(settings.embeddedTreeWidth - 280) < 2)
        #expect(AppSettings(defaults: defaults).embeddedTreeWidth == settings.embeddedTreeWidth)

        // Verify top 52pt band of right panel delivers mouse hit-testing directly to NSHostingView (never blocked by NSToolbarView)
        let rightTopPoint = NSPoint(x: settings.conversationSplitWidth + 190,
                                    y: host.isFlipped ? 26 : host.bounds.height - 26)
        let hitView = try #require(window.contentView?.superview?.hitTest(host.convert(rightTopPoint, to: nil)))
        #expect(!String(describing: type(of: hitView)).contains("NSToolbar"))

        // ⌥⌘I shortcut, Conversation top-bar toggle button (left of split line!), and custom shortcut rebinding
        let toggle = try shortcut("i", keyCode: 34, modifiers: [.option, .command])
        try await settle()
        #expect(toggle && !settings.isRightSidebarPresented)
        #expect(inspector.workspace == nil && !inspector.watcher.running)

        // When closed, toggle-right-sidebar sits at the top-right of the full-width conversation top bar
        let openClickPoint = NSPoint(x: host.bounds.width - 26,
                                     y: host.isFlipped ? 26 : host.bounds.height - 26)
        try click(host, at: openClickPoint)
        try await settle()
        #expect(settings.isRightSidebarPresented)

        // When open, toggle-right-sidebar moves to the top-right of the LEFT conversation pane (before the split line!)
        let closeClickInLeftPane = NSPoint(x: settings.conversationSplitWidth - 26,
                                           y: host.isFlipped ? 26 : host.bounds.height - 26)
        try click(host, at: closeClickInLeftPane)
        try await settle()
        #expect(!settings.isRightSidebarPresented)

        let custom = ShortcutBinding(key: "i", keyCode: 34, modifiers: [.command, .shift])
        try settings.shortcuts.setBinding(custom, for: .toggleRightSidebar).get()
        try await settle()
        let rebound = try shortcut("i", keyCode: 34, modifiers: [.shift, .command])
        try await settle()
        #expect(rebound && settings.isRightSidebarPresented)

        // Session Summary dirty count linkage -> opens Right Workbench directly on ± 变更对比 (Git 未提交)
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
        #expect(status.dirtyFileCount == 4)
        try click(popoverHost, at: NSPoint(x: popoverHost.bounds.width - 44,
                                            y: popoverHost.isFlipped ? 126 : popoverHost.bounds.height - 126))
        try await settle()
        #expect(!popover.isPresented)
        #expect(settings.isRightSidebarPresented)
        #expect(inspector.tabs.activeTab?.kind == .changes)
        #expect(inspector.scope == .git)
        inspector.setActive(true)
        try await settle()
        #expect(inspector.git.files.count == 4)

        // Switching to standalone chat keeps Right Workbench docked, prunes workspace file tabs, retains functional tabs
        inspector.openFile("CHANGELOG.md", pin: true)
        inspector.openOutline()
        try await settle()
        store.current = second
        try await settle()
        #expect(settings.isRightSidebarPresented)
        #expect(inspector.workspace?.chatID == second.id)
        #expect(!inspector.tabs.tabs.contains { $0.filePath != nil })
        #expect(inspector.tabs.tabs.contains { $0.kind == .outline })
        #expect(!inspector.watcher.running)

        settings.isRightSidebarPresented = false
        try await settle()
        #expect(inspector.workspace == nil)
    }
}
