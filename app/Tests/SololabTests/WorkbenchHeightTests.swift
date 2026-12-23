import AppKit
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct WorkbenchHeightTests {
    // Reproduce the split view's minimum-width probe without taking the user's
    // Chrome lock or requiring a local MCP installation.
    @Test func browserRecoveryFitsBottomInset() async throws {
        _ = NSApplication.shared
        let chat = Conversation("Chrome 测试", .agy, project: nil)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let root = NavigationSplitView {
            Text("侧栏")
        } detail: {
            ScrollView {
                Text(String(repeating: "浏览器操作失败。\n", count: 120))
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if let recovery = chat.browserRecovery {
                        BrowserRecoveryRow(recovery: recovery)
                    }
                    Composer(chat: chat, engine: engine, selectAgent: store.selectAgent)
                }
                .padding(.horizontal, DS.Space.xxxl)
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
        for recovery in [nil, BrowserRecovery.fileAccess, .connection, nil] {
            chat.browserRecovery = recovery
            chat.draft = recovery == .fileAccess ? String(repeating: "多行输入\n", count: 12) : ""
            let size = recovery == .connection ? NSSize(width: 900, height: 672) : NSSize(width: 950, height: 755)
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let views = descendants(host)
            let split = try #require(views.compactMap { $0 as? NSSplitView }.first)
            let editor = try #require(views.compactMap { $0 as? Editor.ComposerTextView }.first?.enclosingScrollView)
            #expect(host.bounds.height <= size.height)
            #expect(host.bounds.contains(split.convert(split.bounds, to: host)))
            #expect(host.bounds.contains(editor.convert(editor.bounds, to: host)))
        }
    }
}
