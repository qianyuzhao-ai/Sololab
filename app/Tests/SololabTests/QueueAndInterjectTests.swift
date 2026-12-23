import Foundation
import Testing
@testable import Sololab

@MainActor struct QueueAndInterjectTests {
    @Test(arguments: [false, true])
    func browserFailurePausesQueueUntilRecovered(recoversInTurn: Bool) async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let gate = root.appendingPathComponent("release")
        let success = recoversInTurn ? """
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"q","update":{"sessionUpdate":"tool_call","toolCallId":"b","title":"sololab-browser: new_page","status":"completed"}}}'
        """ : ""
        let script = """
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        receive() { IFS= read -r line; }
        receive
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{}}}'
        receive
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"q"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"q","update":{"sessionUpdate":"tool_call","toolCallId":"a","title":"sololab-browser: new_page","status":"failed","rawOutput":{"error":"Navigation timeout of 1000 ms exceeded"}}}}'
        while [ ! -f "\(gate.path)" ]; do sleep 0.02; done
        \(success)
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"q","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"本轮结束"}}}}'
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"q","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"已继续"}}}}'
        echo '{"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn"}}'
        receive || true
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        var results: [Bool] = []
        engine.onReplyCompleted = { _, ok in results.append(ok) }
        chat.draft = "打开网页"
        engine.send(chat)
        try await waitUntil { BrowserTurnReport.inspect(chat.blocks) == .failed(.timeout) }
        chat.draft = "后续操作"
        engine.enqueue(chat)
        chat.draft = "保留编辑"
        try Data().write(to: gate)
        try await waitUntil { !chat.running }
        if !recoversInTurn {
            #expect(results == [false])
            #expect(chat.queuedPrompts.map(\.text) == ["后续操作"])
            #expect(!chat.blocks.contains(.prose("已继续")))
            engine.sendNextQueued(in: chat)
            try await waitUntil { !chat.running }
        }
        #expect(results.last == true)
        #expect(chat.blocks.last == .prose("已继续"))
        #expect(chat.queuedPrompts.isEmpty && chat.draft == "保留编辑")
    }

    @Test func queuedPromptsDrainInFIFOOrderOverACP() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let gate = root.appendingPathComponent("release-turn-1")
        let script = """
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        receive() { IFS= read -r line; printf '%s\\n' "$line" >> frames; }
        receive
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"embeddedContext":true}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"queue-session"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"queue-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"第一轮回复"}}}}'
        while [ ! -f "\(gate.path)" ]; do sleep 0.02; done
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"queue-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"第二轮回复"}}}}'
        echo '{"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"queue-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"第三轮回复"}}}}'
        echo '{"jsonrpc":"2.0","id":5,"result":{"stopReason":"end_turn"}}'
        receive || true
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current

        chat.draft = "第一条"
        engine.send(chat)
        try await waitUntil { chat.blocks.contains(.prose("第一轮回复")) }

        // While running, send() queues automatically and enqueue() also queues in FIFO order.
        chat.draft = "第二条"
        engine.send(chat)
        chat.draft = "第三条"
        engine.enqueue(chat)
        #expect(chat.draft.isEmpty)
        #expect(chat.queuedPrompts.map(\.text) == ["第二条", "第三条"])

        // Release turn 1 so queued turns drain automatically.
        try Data().write(to: gate)
        try await waitUntil { !chat.running && chat.queuedPrompts.isEmpty && chat.blocks.contains(.prose("第三轮回复")) }

        #expect(chat.blocks == [
            .prompt("第一条", []),
            .prose("第一轮回复"),
            .prompt("第二条", []),
            .prose("第二轮回复"),
            .prompt("第三条", []),
            .prose("第三轮回复")
        ])
    }

    @Test func interjectCancelsActiveTurnSendsImmediatelyAndResumesQueue() async throws {
        let root = try makeFolder()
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
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"interject-session"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"interject-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"正在输出第一轮"}}}}'
        # Wait for session/cancel
        receive
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}'
        # Next prompt must be the interjection
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"interject-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"收到插话"}}}}'
        echo '{"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn"}}'
        # Followed by the remaining queued prompt
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"interject-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"收到排队"}}}}'
        echo '{"jsonrpc":"2.0","id":5,"result":{"stopReason":"end_turn"}}'
        receive || true
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current

        chat.draft = "原任务"
        engine.send(chat)
        try await waitUntil { chat.blocks.contains(.prose("正在输出第一轮")) }

        // Queue one follow-up, then interject with a priority prompt.
        chat.draft = "后续排队"
        engine.enqueue(chat)
        chat.draft = "紧急插话"
        engine.interject(chat)
        #expect(chat.draft.isEmpty)
        #expect(chat.pendingInterjection?.text == "紧急插话")
        #expect(chat.queuedPrompts.map(\.text) == ["后续排队"])

        try await waitUntil {
            !chat.running && chat.pendingInterjection == nil && chat.queuedPrompts.isEmpty && chat.blocks.contains(.prose("收到排队"))
        }

        #expect(chat.blocks == [
            .prompt("原任务", []),
            .prose("正在输出第一轮"),
            .note("已停止"),
            .prompt("紧急插话", []),
            .prose("收到插话"),
            .prompt("后续排队", []),
            .prose("收到排队")
        ])

        let log = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        let frames = try log.split(separator: "\n").map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        try #require(frames.count >= 6)
        #expect(frames[3]["method"] as? String == "session/cancel")
        let interjectParams = frames[4]["params"] as? [String: Any]
        let interjectPrompt = interjectParams?["prompt"] as? [[String: Any]]
        #expect(interjectPrompt?.first?["text"] as? String == "紧急插话")
    }

    @Test func explicitStopPausesQueueUntilManuallyResumed() async throws {
        let root = try makeFolder()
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
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"pause-session"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"pause-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"第一轮部分内容"}}}}'
        receive
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"cancelled"}}'
        receive
        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"pause-session","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"手动恢复后的回复"}}}}'
        echo '{"jsonrpc":"2.0","id":4,"result":{"stopReason":"end_turn"}}'
        receive || true
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current

        chat.draft = "第一条"
        engine.send(chat)
        try await waitUntil { chat.blocks.contains(.prose("第一轮部分内容")) }

        chat.draft = "暂停在队列里"
        engine.enqueue(chat)
        #expect(chat.queuedPrompts.map(\.text) == ["暂停在队列里"])

        // User explicitly clicks Stop -> queue must stay paused, not auto-sent.
        engine.stop(chat)
        try await waitUntil { !chat.running }
        try await Task.sleep(for: .milliseconds(80))
        #expect(!chat.running)
        #expect(chat.queuedPrompts.map(\.text) == ["暂停在队列里"])
        #expect(chat.blocks.last == .note("已停止"))

        // Manual resume sends the queued item cleanly.
        engine.sendNextQueued(in: chat)
        try await waitUntil { !chat.running && chat.blocks.contains(.prose("手动恢复后的回复")) }
        #expect(chat.queuedPrompts.isEmpty)
    }

    @Test func queueEditingAndBusyAttachmentsWorkCleanly() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("spec.txt")
        try "hello".write(to: file, atomically: true, encoding: .utf8)

        let chat = Conversation("测试", .agy)
        chat.running = true
        #expect(chat.canAttachFiles)
        #expect(chat.attachFiles([file]).isEmpty)
        chat.draft = "带附件排队"

        let queued = try #require(chat.enqueueDraft())
        #expect(chat.draft.isEmpty)
        #expect(chat.files.isEmpty)
        #expect(chat.queuedPrompts == [queued])
        #expect(queued.files == [file.standardizedFileURL.path])

        chat.loadQueuedPromptForEditing(id: queued.id)
        #expect(chat.queuedPrompts.isEmpty)
        #expect(chat.draft == "带附件排队")
        #expect(chat.files == [file.standardizedFileURL.path])
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<400 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
    }
}
