import AppKit
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct InspectorNavigationTests {
    @Test func jumpingOpensFoldedToolAndPausesFollowUntilManualScroll() async throws {
        _ = NSApplication.shared
        let blocks: [Block] = (0..<8).flatMap { turn -> [Block] in
            [.prompt("第 \(turn) 轮", []), .tool(ToolItem(id: "edit", kind: .edit, title: "编辑文件")),
             .prose(String(repeating: "响应 \(turn)\n", count: 24))]
        }
        let chat = Conversation("导航测试", .codex, blocks, project: nil)
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let navigation = TranscriptNavigation()
        navigation.tracksViewport = true
        let view = ConversationView(chat: chat, engine: engine, selectAgent: store.selectAgent)
            .environment(AppSettings())
            .environment(navigation)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(550))
            host.layoutSubtreeIfNeeded()
        }
        try await settle()
        #expect(navigation.visibleTurn == 7)
        navigation.go(to: .turn(1))
        try await settle()
        #expect(navigation.visibleTurn == 1)
        chat.running = true
        chat.blocks.append(.prose(String(repeating: "新内容\n", count: 10)))
        try await settle()
        #expect(navigation.visibleTurn == 1)
        let step = TurnGrouping.toolStepID(turn: 4, offset: 0, toolID: "edit")
        navigation.go(to: .tool(step))
        try await settle()
        #expect(navigation.revealed?.anchor == .tool(step))
        #expect([3, 4].contains(navigation.visibleTurn ?? -1))
        navigation.go(to: .turn(0))
        try await settle()
        #expect(navigation.visibleTurn == 0)
        func scrollers(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollers)
        }
        let transcript = try #require(scrollers(host).max {
            ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0)
        })
        let document = try #require(transcript.documentView)
        #expect(document.bounds.height > window.frame.height * 4)
        transcript.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.height / 2))
        transcript.reflectScrolledClipView(transcript.contentView)
        try await settle()
        #expect([3, 4, 5].contains(navigation.visibleTurn ?? -1))
        navigation.tracksViewport = false
        try await settle()
        let previous = navigation.visibleTurn
        transcript.contentView.scroll(to: .zero)
        transcript.reflectScrolledClipView(transcript.contentView)
        try await settle()
        #expect(navigation.visibleTurn == previous)
        navigation.tracksViewport = true
        try await settle()
        #expect(navigation.visibleTurn == 0)
    }
}
