import SwiftUI
import Testing
@testable import Sololab

struct ConversationScrollTests {
    private func nearBottom(offset: CGFloat, contentHeight: CGFloat = 1885, inset: CGFloat = 106) -> Bool {
        ConversationView.nearBottom(ScrollGeometry(
            contentOffset: CGPoint(x: 0, y: offset),
            contentSize: CGSize(width: 880, height: contentHeight),
            contentInsets: EdgeInsets(top: 0, leading: 0, bottom: inset, trailing: 0),
            containerSize: CGSize(width: 880, height: 620)
        ))
    }

    @Test @MainActor func switchingChatsStartsAtLatestEvenWithoutAutoFollow() async throws {
        _ = NSApplication.shared
        let first = Conversation("第一条", .agy)
        let history = Array(repeating: Block.prose(String(repeating: "历史消息\n", count: 12)), count: 8)
        let second = Conversation("第二条", .agy, history)
        let store = WorkbenchStore(chats: [first, second])
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let settings = AppSettings()
        var isAtBottom: Bool?
        func detail(_ chat: Conversation) -> some View {
            ConversationView(chat: chat, engine: engine, selectAgent: store.selectAgent, autoFollowOutput: false)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height > geometry.containerSize.height
                        && ConversationView.nearBottom(geometry)
                } action: { _, near in
                    isAtBottom = near
                }
                .environment(settings)
                .id(chat.id)
        }
        let host = NSHostingView(rootView: detail(first))
        let bounds = NSRect(x: 0, y: 0, width: 640, height: 620)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        for chat in [second, first] {
            isAtBottom = nil
            host.rootView = detail(chat)
            host.layoutSubtreeIfNeeded()
            if chat === first {
                try await Task.sleep(for: .milliseconds(50))
                first.blocks = history
            }
            for _ in 0..<30 {
                try await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                if isAtBottom == true { break }
            }
            #expect(isAtBottom == true, "未定位到最新消息，聊天为 \(chat.title)")
        }
    }

    @Test func composerOcclusionCountsAsUnreadDistance() {
        // At this offset the last 90 points sit behind the composer.
        #expect(!nearBottom(offset: 1281))
        #expect(nearBottom(offset: 1341))
        #expect(!nearBottom(offset: 1341, inset: 190))
    }

    @Test func bottomBounceAndShortConversationsStayNearBottom() {
        #expect(nearBottom(offset: 1371))
        #expect(nearBottom(offset: 1461))
        #expect(nearBottom(offset: -100, contentHeight: 500))
    }
}
