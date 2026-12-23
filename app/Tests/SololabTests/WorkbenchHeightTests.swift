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
}
