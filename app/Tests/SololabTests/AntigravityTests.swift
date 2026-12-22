import Foundation
import Testing
@testable import Sololab

@MainActor struct AntigravityTests {
    @Test func cleanLaunchAndMissingCLI() async throws {
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, executable: URL(fileURLWithPath: "/missing/agy"))
        let chat = store.current
        #expect(store.chats.count == 1 && store.projects.isEmpty)
        #expect(chat.agent == .agy && chat.blocks.isEmpty && chat.project == nil)
        chat.draft = "  "
        engine.send(chat)
        #expect(chat.blocks.isEmpty)
        chat.draft = "保留草稿"
        engine.send(chat)
        try await waitUntil { !chat.running }
        #expect(chat.draft == "保留草稿" && !chat.running)
        #expect(chat.blocks.count == 1)
    }

    @Test func protocolRoundTripAndCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        receive() { IFS= read -r line; printf '%s\n' "$line" >> frames; }
        receive
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"embeddedContext":true}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"example","models":{"currentModelId":"example-model"}}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"other","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"wrong chat"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"example","update":{"sessionUpdate":"tool_call","toolCallId":"t","title":"Read"}}}'
        echo '{"jsonrpc":"2.0","method":"session/request_permission","id":"approval","params":{"sessionId":"example","toolCall":{"title":"Read"},"options":[{"name":"Once","optionId":"once-42"},{"name":"No","optionId":"deny-13"}]}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"example","update":{"sessionUpdate":"tool_call_update","toolCallId":"t","status":"completed"}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"example","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"你"}}}}'
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"example","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"好"}}}}'
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"example","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"partial"}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":4,"result":{"stopReason":"cancelled"}}'
        receive
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        let attachment = root.appendingPathComponent("context.txt")
        try "hello".write(to: attachment, atomically: true, encoding: .utf8)
        chat.files = [attachment.path]
        chat.draft = "read"
        engine.send(chat)
        try await waitUntil { chat.waiting || !chat.running }
        try #require(chat.waiting && chat.running)
        #expect(chat.model == "example-model")
        #expect(chat.lastReplyAt == nil)
        engine.answer("unknown", in: chat)
        #expect(chat.waiting)
        engine.answer("Once", in: chat)
        engine.answer("No", in: chat)
        try await waitUntil { !chat.running }
        #expect(chat.blocks == [
            .prompt("read", ["context.txt"], localPaths: [attachment.path]),
            .tool(ToolItem(id: "t", kind: .other, title: "Read", status: .completed)),
            .decisionRecord(DecisionReceipt(category: .permission, title: "Read", choice: "Once", outcome: .selected)),
            .prose("你好")
        ])
        let completedAt = try #require(chat.lastReplyAt)
        chat.draft = "next"
        engine.send(chat)
        try await waitUntil { chat.blocks.last == .prose("partial") }
        #expect(chat.lastReplyAt == completedAt)
        engine.stop(chat)
        try await waitUntil { !chat.running }
        #expect(chat.lastReplyAt == completedAt)
        #expect(chat.blocks.last == .note("已停止"))
        let log = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        let frames = try log.split(separator: "\n").map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        try #require(frames.count == 6)
        let params = frames[2]["params"] as? [String: Any]
        let prompt = params?["prompt"] as? [[String: Any]]
        let resource = prompt?.last?["resource"] as? [String: String]
        #expect(resource?["text"] == "hello")
        let result = frames[3]["result"] as? [String: [String: String]]
        #expect(result?["outcome"]?["optionId"] == "once-42")
        #expect(frames[5]["method"] as? String == "session/cancel")
        store.archiveChat(chat)
        #expect(store.chats.count == 1 && store.current !== chat)
    }

    @Test func cancelDuringHandshakeRestoresDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        read -r hello
        touch handshake
        if read -r unexpected; then touch unexpected; fi
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        chat.draft = "尚未提交"
        engine.send(chat)
        try await waitUntil { FileManager.default.fileExists(atPath: root.appendingPathComponent("handshake").path) }
        engine.stop(chat)
        try await waitUntil { !chat.running }
        #expect(chat.draft == "尚未提交")
        #expect(chat.blocks == [.note("已停止")])
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<200 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOLOLAB_LIVE_AGY"] == "1"))
    func liveAntigravity() async throws {
        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store)
        defer { engine.shutdown() }
        let chat = store.current
        for prompt in ["Do not use tools. Reply with exactly SOLOLAB-7186.", "Do not use tools. Repeat the exact previous reply."] {
            chat.draft = prompt
            engine.send(chat)
            for _ in 0..<600 {
                if !chat.running { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(!chat.running)
            guard case let .prose(text) = chat.blocks.last else {
                Issue.record("Unexpected response: \(String(describing: chat.blocks.last))")
                return
            }
            #expect(text.contains("SOLOLAB-7186"))
        }
    }
}
