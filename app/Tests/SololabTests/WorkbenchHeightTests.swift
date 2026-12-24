import AppKit
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct WorkbenchHeightTests {
    // Reproduce the split view's minimum-width probe without taking the user's
    // Chrome lock or requiring a local MCP installation.
    @Test func browserRecoveryFitsBottomInset() async throws {
        _ = NSApplication.shared
        let chat = Conversation("Chrome 测试", .agy, project: nil)
        chat.blocks = (0..<8).flatMap { index -> [Block] in
            [
                .prompt("Chrome 本地验收测试 \(index)", []),
                .tool(ToolItem(id: "browser-\(index)", kind: .mcp, title: "Chrome · 浏览器操作",
                               status: index.isMultiple(of: 2) ? .failed : .interrupted)),
                .prose(String(repeating: "请核对网页状态，避免重复提交。\n", count: 14))
            ]
        }
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let root = NavigationSplitView {
            Sidebar(store: store, theme: .constant(nil))
                .navigationSplitViewColumnWidth(
                    min: DS.Size.sidebarMinWidth, ideal: DS.Size.sidebarWidth, max: DS.Size.sidebarMaxWidth
                )
        } detail: {
            ConversationView(chat: chat, engine: engine, selectAgent: store.selectAgent)
                .navigationTitle(chat.title)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // No grant is acquired, so inject only the notice alongside
                    // the real transcript, composer, and queue in this host.
                    if let recovery = chat.browserReport?.failure {
                        BrowserRecoveryRow(recovery: recovery)
                            .padding(.horizontal, DS.Space.xxxl)
                    }
                }
        }
        .environment(AppSettings())
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 950, height: 755),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbar = NSToolbar()
        window.contentView = host
        defer { window.contentView = nil }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        let cases: [BrowserFailure?] = [
            nil, .fileAccess, .connection, .timeout, .pageUnavailable,
            .elementChanged, .dialog, .operation, .interrupted, nil
        ]
        for (index, recovery) in cases.enumerated() {
            chat.browserReport = recovery.map(BrowserTurnReport.failed)
            chat.draft = recovery == nil ? "" : String(repeating: "多行输入\n", count: 12)
            chat.queuedPrompts = recovery == nil ? [] : [QueuedPrompt(text: "核对后继续")]
            let size = index.isMultiple(of: 2) ? NSSize(width: 950, height: 755) : NSSize(width: 900, height: 620)
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let views = descendants(host)
            let split = try #require(views.compactMap { $0 as? NSSplitView }.first)
            let editor = try #require(views.compactMap { $0 as? Editor.ComposerTextView }.first?.enclosingScrollView)
            #expect(host.bounds.height <= size.height)
            #expect(host.bounds.contains(split.convert(split.bounds, to: host)))
            #expect(host.bounds.contains(editor.convert(editor.bounds, to: host)))
            #expect(editor.bounds.height >= DS.Size.editorMinHeight)
        }
    }

    @Test func splitScreenAndMinimumWindowSizesFitWithoutHorizontalOverflow() async throws {
        _ = NSApplication.shared
        let chat = Conversation("半屏分屏尺寸验收测试标题", .agy, project: "Sololab-Swift")
        chat.model = "Gemini 2.5 Pro Preview"
        chat.thoughtLevel = "high"
        chat.thoughtLevelName = "High"
        chat.modeId = "agent-full-access"
        chat.modeName = "完全访问权限"
        chat.contextUsage = ContextUsage(used: 48_000, size: 128_000)
        chat.blocks = [
            .prompt("验证半屏与最小尺寸下的对话区和输入栏布局", []),
            .prose("这是一段用于检查窄宽与半屏布局的正文内容，确认侧栏与主阅读区在分屏下不会撑宽窗口。")
        ]
        let store = WorkbenchStore(chats: [chat])
        store.launch = nil
        let settings = AppSettings()
        settings.screenshotShowComposerButton = true
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let notifications = NotificationCoordinator(store: store, settings: settings)
        let notch = NotchCoordinator()
        let quota = QuotaController(store: store, engine: engine, notchCoordinator: notch)
        let summary = SessionSummaryController()
        defer {
            quota.stop()
            summary.shutdown()
        }

        let root = Workbench(
            store: store,
            engine: engine,
            settings: settings,
            notifications: notifications,
            quota: quota,
            sessionSummary: summary,
            onTriggerScreenshot: {}
        )
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.minSize]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 852, height: 900),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.toolbar = NSToolbar()
        window.contentView = host
        defer { window.contentView = nil }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }

        // Trigger initial layout to read the unified toolbar inset for fullSizeContentView.
        host.layoutSubtreeIfNeeded()
        let titlebarInset = max(0, window.frame.height - window.contentLayoutRect.height)
        let minContentHeight = DS.Size.windowMinHeight + titlebarInset

        // Cover 16"/14"/13" standard macOS half-screen widths, minimum size, and busy-draft composer state.
        let testSizes: [(NSSize, Bool)] = [
            (NSSize(width: 852, height: 860), false), // 16" MBP half-screen
            (NSSize(width: 744, height: 820), true),  // 14" MBP half-screen (busy + draft)
            (NSSize(width: 628, height: 740), true),  // 13" 1280pt half-screen (auto-collapses sidebar)
            (NSSize(width: DS.Size.windowMinWidth, height: minContentHeight), false),
            (NSSize(width: DS.Size.windowMinWidth, height: minContentHeight), true)
        ]

        for (size, busyWithDraft) in testSizes {
            chat.running = busyWithDraft
            chat.draft = busyWithDraft ? "分屏状态下边运行边输入插话与排队草稿" : ""
            window.setContentSize(size)
            // Apply the resize in the off-screen host before waiting for
            // the geometry-driven sidebar transition to finish.
            host.layoutSubtreeIfNeeded()
            let settleMs = size.width < DS.Size.sidebarAutoCollapseWidth ? 420 : 150
            try await Task.sleep(for: .milliseconds(settleMs))
            host.layoutSubtreeIfNeeded()
            let views = descendants(host)
            let split = try #require(views.compactMap { $0 as? NSSplitView }.first)
            let editor = try #require(views.compactMap { $0 as? Editor.ComposerTextView }.first?.enclosingScrollView)
            #expect(window.contentLayoutRect.width <= size.width + 1)
            #expect(window.contentMinSize.width <= DS.Size.windowMinWidth + 1)
            #expect(window.contentMinSize.height <= minContentHeight + 1)
            #expect(host.bounds.width <= size.width + 1)
            #expect(host.bounds.height <= size.height + 1)
            #expect(host.bounds.contains(split.convert(split.bounds, to: host)))
            #expect(host.bounds.contains(editor.convert(editor.bounds, to: host)))
            #expect(editor.bounds.height >= DS.Size.editorMinHeight)
        }
    }
}
