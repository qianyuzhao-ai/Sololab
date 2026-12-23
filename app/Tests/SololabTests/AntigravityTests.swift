import Foundation
import SololabCore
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

    @Test func warmLinkReusesPIDSwitchesFullAccessSeamlesslyAndHotReloadsEndpoint() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let realProject = root.appendingPathComponent("real_workspace")
        let symlinkProject = root.appendingPathComponent("symlink_workspace")
        try FileManager.default.createDirectory(at: realProject, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkProject, withDestinationURL: realProject)
        defer { try? FileManager.default.removeItem(at: root) }

        let canonicalPath = realProject.resolvingSymlinksInPath().path
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        mode_flag="standard"
        if [ "$#" -eq 2 ] && [ "$1" = "acp" ] && [ "$2" = "--dangerously-skip-permissions" ]; then
            mode_flag="full"
        elif [ "$#" -ne 1 ] || [ "$1" != "acp" ]; then
            exit 64
        fi
        cd "$(dirname "$0")"
        printf '%s:%s\n' "$$" "$mode_flag" >> spawns
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *initialize*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentInfo":{"name":"Antigravity ACP Server","version":"1.6.2"},"agentCapabilities":{"loadSession":true,"promptCapabilities":{"image":true,"audio":true,"embeddedContext":true},"sessionCapabilities":{"list":{},"close":{}}}}}' ;;
            *session/list*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"sym-sess","cwd":"'"\#(canonicalPath)"'","title":"软链接会话"}]}}' ;;
            *session/new*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"probe","configOptions":[{"id":"model","category":"model","currentValue":"gemini-4-neon","options":[{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"mode","category":"mode","currentValue":"default","options":[{"value":"default","name":"Default"},{"value":"plan","name":"Plan"}]}]}}' ;;
            *session/load*)
                if [ -f history_turns ]; then
                    while IFS='|' read -r u_msg a_msg; do
                        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sym-sess","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"'"$u_msg"'"}}}}'
                        echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sym-sess","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"'"$a_msg"'"}}}}'
                    done < history_turns
                fi
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"sym-sess","configOptions":[{"id":"model","category":"model","currentValue":"gemini-4-neon","options":[{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"mode","category":"mode","currentValue":"default","options":[{"value":"default","name":"Default"},{"value":"plan","name":"Plan"}]}]}}' ;;
            *session/set_config_option*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"configOptions":[{"id":"model","category":"model","currentValue":"gemini-4-neon","options":[{"value":"gemini-4-neon","name":"Gemini Neon"}]},{"id":"mode","category":"mode","currentValue":"default","options":[{"value":"default","name":"Default"},{"value":"plan","name":"Plan"}]}]}}' ;;
            *session/prompt*)
                p_text=$(printf '%s' "$line" | sed -E 's/.*"text":"([^"]+)".*/\1/')
                printf '%s|reply-%s\n' "$p_text" "$mode_flag" >> history_turns
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"sym-sess","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"reply-'"$mode_flag"'"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
            *session/close*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        // Start with a missing path, verify MissingBinary/HandshakeFailed probe, then hot-reload without restarting.
        let store = WorkbenchStore(chats: [])
        store.addProject(symlinkProject)
        let engine = RustCoreEngineClient(store: store, endpoints: [.agy: root.appendingPathComponent("missing-agy")])
        defer { engine.shutdown() }

        let initialProbe = await engine.probeEndpoint(for: .agy)
        #expect(initialProbe.health != .ready)

        let reloaded = await engine.reloadEndpoint(executable, for: .agy)
        #expect(!reloaded.deferred)
        #expect(reloaded.probe.health == .ready)
        #expect(reloaded.probe.agentVersion == "1.6.2")
        #expect(store.agentCatalogs[.agy]?.models.first?.id == "gemini-4-neon")

        let chat = try #require(store.chats.first { $0.native?.sessionId == "sym-sess" })
        #expect(chat.project == symlinkProject.lastPathComponent)
        store.current = chat
        chat.modeId = "default"

        // Turn 1 & Turn 2 in standard mode reuse the exact same warm process.
        chat.draft = "first"
        engine.send(chat)
        try await waitUntil { !chat.running }
        #expect(engine.hasWarmLink(for: chat))

        let spawnsAfterFirst = try String(contentsOf: root.appendingPathComponent("spawns"), encoding: .utf8)
            .split(separator: "\n")
        chat.draft = "second"
        engine.send(chat)
        try await waitUntil { !chat.running }
        let spawnsAfterSecond = try String(contentsOf: root.appendingPathComponent("spawns"), encoding: .utf8)
            .split(separator: "\n")
        #expect(spawnsAfterSecond.count == spawnsAfterFirst.count)
        #expect(spawnsAfterSecond.last?.hasSuffix(":standard") == true)

        // Switching to full access mode respawns with --dangerously-skip-permissions and reloads sym-sess seamlessly.
        chat.modeId = Agent.agyFullAccess
        chat.draft = "third"
        engine.send(chat)
        try await waitUntil { !chat.running }
        let spawnsAfterThird = try String(contentsOf: root.appendingPathComponent("spawns"), encoding: .utf8)
            .split(separator: "\n")
        #expect(spawnsAfterThird.count == spawnsAfterSecond.count + 1)
        #expect(spawnsAfterThird.last?.hasSuffix(":full") == true)
        #expect(chat.blocks.last == .prose("reply-full"))

        engine.releaseIdleSessions()
        try await waitUntil { !engine.hasWarmLink(for: chat) }
    }

    @Test func duplicateToolCallIdApprovalsExposeStepProgressAndReplyBothOptions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        cd "$(dirname "$0")"
        prompt_id=""
        perm_answers=0
        while IFS= read -r line; do
            printf '%s\n' "$line" >> frames
            case "$line" in
            *'"method":"initialize"'*)
                id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{}}}' ;;
            *'"method":"session/new"'*)
                id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"dup-tc","configOptions":[{"id":"mode","category":"mode","currentValue":"default","options":[{"value":"default","name":"Default"}]}]}}' ;;
            *'"method":"session/set_config_option"'*|*'"method":"session/set_mode"'*)
                id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *'"method":"session/prompt"'*)
                prompt_id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"dup-tc","update":{"sessionUpdate":"tool_call","toolCallId":"tc-new-page","title":"sololab-browser: new_page","status":"pending"}}}'
                echo '{"jsonrpc":"2.0","method":"session/request_permission","id":"perm-1","params":{"sessionId":"dup-tc","toolCall":{"toolCallId":"tc-new-page","title":"sololab-browser: new_page"},"options":[{"name":"Allow service","optionId":"opt-a","kind":"allow_once"},{"name":"Deny","optionId":"opt-d1","kind":"reject_once"}]}}'
                echo '{"jsonrpc":"2.0","method":"session/request_permission","id":"perm-2","params":{"sessionId":"dup-tc","reason":"Open target tab","toolCall":{"toolCallId":"tc-new-page","title":"sololab-browser: new_page"},"options":[{"name":"Allow tab","optionId":"opt-b","kind":"allow_once"},{"name":"Deny","optionId":"opt-d2","kind":"reject_once"}]}}' ;;
            *'"optionId"'*)
                perm_answers=$((perm_answers + 1))
                if [ "$perm_answers" -eq 2 ]; then
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"dup-tc","update":{"sessionUpdate":"tool_call_update","toolCallId":"tc-new-page","status":"completed"}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"dup-tc","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"done"}}}}'
                    echo '{"jsonrpc":"2.0","id":'"$prompt_id"',"result":{"stopReason":"end_turn"}}'
                fi ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        chat.modeId = "default"
        chat.draft = "open page"
        engine.send(chat)

        try await waitUntil {
            chat.blocks.contains {
                if case let .pendingDecision(d) = $0 { return d.batchTotal == 2 && d.stepIndex == 1 }
                return false
            }
        }
        engine.answer("Allow service", in: chat)

        try await waitUntil {
            chat.blocks.contains {
                if case let .pendingDecision(d) = $0 { return d.stepIndex == 2 && d.batchTotal == 2 }
                return false
            }
        }
        engine.answer("Allow tab", in: chat)

        try await waitUntil { !chat.running }
        #expect(chat.blocks.last == .prose("done"))

        let rawFrames = try String(contentsOf: root.appendingPathComponent("frames"), encoding: .utf8)
        #expect(rawFrames.contains("\"id\":\"perm-1\""))
        #expect(rawFrames.contains("\"optionId\":\"opt-a\""))
        #expect(rawFrames.contains("\"id\":\"perm-2\""))
        #expect(rawFrames.contains("\"optionId\":\"opt-b\""))
    }

    @Test func ephemeralCommandsReconcileCleanlyAndExplicitEmptyCommandsClearStaleList() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let canonicalPath = root.resolvingSymlinksInPath().path
        let executable = root.appendingPathComponent("agy")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")"
        while IFS= read -r line; do
            id=$(printf '%s' "$line" | sed -E 's/.*"id":([0-9]+).*/\1/')
            case "$line" in
            *'"method":"initialize"'*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"sessionCapabilities":{"list":{}}}}}' ;;
            *'"method":"session/list"'*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessions":[{"sessionId":"slash-sess","cwd":"'"\#(canonicalPath)"'","title":"斜杠对账","updatedAt":"v2"}]}}' ;;
            *'"method":"session/new"'*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"slash-sess"}}' ;;
            *'"method":"session/load"'*)
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"hello"}}}}'
                echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"world"}}}}'
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"sessionId":"slash-sess"}}' ;;
            *'"method":"session/set_config_option"'*|*'"method":"session/set_mode"'*)
                echo '{"jsonrpc":"2.0","id":'"$id"',"result":{}}' ;;
            *'"method":"session/prompt"'*)
                case "$line" in
                *'"/status"'*)
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"available_commands_update","availableCommands":[]}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"tool_call","toolCallId":"ctl-1","kind":"think","title":"Inspect status","status":"completed"}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"Status: Ready"}}}}'
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
                *)
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"plan","description":"Plan task","input":{"hint":"<goal>"}}]}}}'
                    echo '{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"slash-sess","update":{"sessionUpdate":"agent_message_chunk","content":{"text":"world"}}}}'
                    echo '{"jsonrpc":"2.0","id":'"$id"',"result":{"stopReason":"end_turn"}}' ;;
                esac ;;
            esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .agy)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        chat.modeId = "default"

        // Turn 1: regular persisted prompt populates availableCommands with input.hint
        chat.draft = "hello"
        engine.send(chat)
        try await waitUntil { !chat.running }
        #expect(chat.availableCommands == [SlashCommandItem(name: "plan", description: "Plan task", inputHint: "<goal>")])
        #expect(chat.blocks.count == 2)

        // Turn 2: ephemeral `/status` with passive control tool stays out of transcript & clears availableCommands via explicit `[]`
        chat.draft = "/status"
        engine.send(chat)
        try await waitUntil { !chat.running }
        #expect(chat.commandOutput?.command == "/status")
        #expect(chat.commandOutput?.text.contains("Status: Ready") == true)
        #expect(chat.availableCommands.isEmpty)
        #expect(chat.blocks.count == 2)

        // Subsequent history sync reconciles cleanly with zero mismatch lockups
        await engine.sync(chat)
        #expect(chat.syncError == nil)
        #expect(!chat.isComposerLocked)
        #expect(chat.blocks.count == 2)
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
