import AppKit
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

@MainActor struct SessionFallbackTests {
    @Test func missingPiDirectoryDoesNotMutateMessagesOrDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let chat = Conversation("还未加载的会话", .pi, project: nil)
        chat.native = NativeSession(sessionId: "missing", cwd: directory.path)
        chat.draft = "待发送"
        chat.files = ["draft.txt"]
        let other = Conversation("另一条会话", .codex, [.prompt("first", []), .prose("last")])
        let store = WorkbenchStore(chats: [chat, other])
        let engine = RustCoreEngineClient(store: store, endpoints: [.pi: directory.appendingPathComponent("pi-acp")])
        defer { engine.shutdown() }

        await engine.sync(chat, checkAccess: true)
        #expect(chat.syncError == "原工作目录不可访问。")
        store.current = other
        await engine.sync(chat, checkAccess: true)
        engine.send(chat)
        #expect(!chat.running && !chat.syncing && chat.blocks.isEmpty)
        #expect(chat.draft == "待发送" && chat.files == ["draft.txt"])
        #expect(store.current === other && other.syncError == nil)
        #expect(other.blocks == [.prompt("first", []), .prose("last")])
    }

    @Test func piFailureCannotExpandWindowBeyondWorkbenchMinimum() async throws {
        _ = NSApplication.shared
        let chat = Conversation(String(repeating: "很长的标题 ", count: 100), .pi, project: nil)
        chat.native = NativeSession(sessionId: "example", cwd: "/example")
        let store = WorkbenchStore(chats: [chat])
        let engine = RustCoreEngineClient(store: store, endpoints: [:])
        defer { engine.shutdown() }
        let host = NSHostingView(rootView:
            ConversationView(chat: chat, engine: engine, selectAgent: store.selectAgent)
                .environment(AppSettings())
        )
        let bounds = NSRect(x: 0, y: 0, width: 640, height: 620)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        for reason in [nil, "原工作目录不可访问。", String(repeating: "offline\n", count: 1500)] {
            chat.syncError = reason
            for _ in 0..<25 {
                try await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                if window.contentMinSize.height > 0 { break }
            }
            #expect(window.contentMinSize.height > 0)
            #expect(window.contentMinSize.height <= bounds.height)
            #expect(host.bounds.height <= bounds.height)
        }
    }
}
