import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor
struct ArchivedChatListTests {
    private func entries(_ count: Int) -> [HistoryEntry] {
        (0..<count).map { index in
            HistoryEntry(native: NativeSession(sessionId: String(index), cwd: "/project"),
                         title: "聊天 \(index)",
                         updatedAt: "2026-12-23T01:00:00.\(String(format: "%03d", index))Z")
        }
    }

    @Test func sortsMixedTimestamps() {
        var rows = entries(160)
        rows.append(HistoryEntry(native: NativeSession(sessionId: "latest", cwd: "/"),
                                 title: "整秒", updatedAt: "2026-12-23T09:00:01+08:00"))
        rows.append(HistoryEntry(native: NativeSession(sessionId: "unknown", cwd: "/"),
                                 title: "未知", updatedAt: "invalid"))
        let sorted = ArchivedChatSources(nativeEntries: [.codex: rows], local: []).sortedItems()
        #expect(sorted.first?.title == "整秒")
        #expect(sorted[1].title == "聊天 159")
        #expect(sorted.last?.title == "未知")
    }

    @Test func largeListOnlyBuildsNearbyRows() async throws {
        _ = NSApplication.shared
        let items = ArchivedChatSources(nativeEntries: [.codex: entries(160)], local: []).sortedItems()
        var built = Set<String>()
        func row(_ item: ArchivedChatItem) -> some View {
            built.insert(item.id)
            return ArchivedChatRow(item: item, isBusy: false, preview: {}, restore: {})
        }
        var scroll: ScrollViewProxy?
        let host = NSHostingView(rootView: ScrollViewReader { proxy in
            ScrollView {
                VStack { ArchivedChatRows(items: items, row: row) }
            }
            .onAppear { scroll = proxy }
        })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        #expect(built.contains(items[0].id))
        print("Archive rows at first layout:", built.count)
        #expect(built.count < items.count / 2)
        let last = try #require(items.last)
        #expect(!built.contains(last.id))
        for _ in 0..<20 where scroll == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        scroll?.scrollTo(last.id, anchor: .bottom)
        for _ in 0..<20 where !built.contains(last.id) {
            try await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(built.contains(last.id))
    }
}
