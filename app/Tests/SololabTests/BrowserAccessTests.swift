import Foundation
import SololabCore
import Testing
@testable import Sololab

@Suite(.serialized) @MainActor struct BrowserAccessTests {
    @Test func cancelledBrowserCallStopsSpinningAndDoesNotLookSuccessful() throws {
        let call = #"{"method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"tool_call","toolCallId":"b","title":"sololab-browser: new_page","status":"in_progress"}}}"#
        let cancelled = #"{"result":{"stopReason":"cancelled"}}"#
        func group(_ frames: [String], history: Bool = false) throws -> ProcessGroup {
            let view = replayAcpFrames(sessionId: "s", lines: frames, asHistory: history)
            let turns = TurnGrouping.build(blocks: view.blocks.map(Block.init), isSessionRunning: view.running)
            return try #require(turns.first?.items.compactMap { item -> ProcessGroup? in
                guard case let .processGroup(group) = item else { return nil }
                return group
            }.first)
        }
        let running = try group([call])
        #expect(running.isLiveFrontier && running.hasActiveTool)
        for stopped in [try group([call, cancelled]), try group([call], history: true)] {
            #expect(!stopped.isLiveFrontier && !stopped.hasActiveTool)
            #expect(stopped.hasInterruption && !stopped.hasFailure)
            #expect(stopped.summaryTitle.contains("1 项已中断"))
            #expect(!stopped.summaryTitle.contains("已完成"))
        }
    }

    @Test func recoveryRequiresCurrentBrowserFailure() {
        let response = Block.prose("EPERM DevToolsActivePort")
        let failure = Block.tool(ToolItem(kind: .mcp, title: "Chrome · 浏览器操作", status: .failed))
        let success = Block.tool(ToolItem(kind: .mcp, title: "Chrome · 浏览器操作"))
        #expect(BrowserRecovery.detect(in: [response]) == nil)
        #expect(BrowserRecovery.detect(in: [failure]) == .operation)
        #expect(BrowserRecovery.detect(in: [failure, response]) == .fileAccess)
        #expect(BrowserRecovery.detect(in: [response, failure]) == .operation)
        #expect(BrowserRecovery.detect(in: [failure, .prompt("下一轮", []), response]) == nil)
        #expect(BrowserRecovery.detect(in: [failure, response, success]) == nil)
        let timeout = Block.tool(ToolItem(kind: .mcp, title: "Chrome · 浏览器操作", status: .failed, browserFailure: .timeout))
        #expect(BrowserRecovery.detect(in: [failure, timeout, response]) == .timeout)
        let interrupted = Block.tool(ToolItem(kind: .mcp, title: "Chrome · 浏览器操作", status: .interrupted))
        #expect(BrowserRecovery.detect(in: [interrupted]) == .interrupted)
    }

    @Test func browserScreenshotsStayOutOfSnapshotsAndReconciledHistory() throws {
        let screenshot = MediaPayload(kind: .image, mimeType: "image/png", name: nil, uri: nil,
                                      dataBase64: String(repeating: "A", count: 256 * 1024),
                                      textPreview: nil, byteSize: 192 * 1024)
        let prompt = Block.prompt("查看测试页面", [])
        let item = ToolItem(id: "capture", kind: .mcp, title: "Chrome · 浏览器操作",
                            media: [screenshot], detail: "仅供实时显示")
        let live = Block.tool(item)
        let expected = Block.tool(ToolItem(id: "capture", kind: .mcp, title: item.title))
        let local = [prompt, live].compactMap(\.stored)
        let remote = [prompt, expected].compactMap(\.stored)
        let merged = try reconcileHistory(local: local, remote: remote).map(Block.init)
        #expect(local == remote)
        #expect(merged == [prompt, expected])
        #expect(item.media.count == 1)
        let other = Block.tool(ToolItem(kind: .mcp, title: "其他工具", media: [screenshot]))
        #expect(try Block(#require(other.stored)) == other)
    }

    @Test func authorizationFollowsChatAndProviderWithoutSending() async {
        let chat = Conversation("浏览器测试", .codex, project: nil)
        chat.draft = "保留草稿"
        let other = Conversation("其他对话", .agy, project: nil)
        let store = WorkbenchStore(chats: [chat, other])
        let engine = RustCoreEngineClient(store: store, endpoints: [
            .agy: URL(fileURLWithPath: "/missing/agy"),
            .codex: URL(fileURLWithPath: "/missing/codex-acp")
        ])
        defer { engine.shutdown() }
        let access = engine.browser
        #expect(!access.supports(.grok) && !access.supports(.pi))
        chat.running = true
        let busy = await access.authorize(chat)
        #expect(busy != nil && !access.owns(chat))
        chat.running = false
        let error = await access.authorize(chat)
        #expect(chat.draft == "保留草稿" && !chat.requestingBrowser && !chat.running)
        if let error {
            #expect(error.contains("install-browser-mcp.sh") && !access.owns(chat))
            return
        }
        #expect(access.owns(chat))
        store.current = other
        #expect(access.owns(chat) && !access.owns(other))
        let blocked = await access.authorize(other)
        #expect(blocked != nil && access.owns(chat))
        store.current = chat
        store.selectAgent(.agy)
        #expect(access.status == .available)
        let second = await access.authorize(other)
        #expect(second == nil && access.owns(other))
        access.revoke(other)
        #expect(access.status == .available && chat.draft == "保留草稿")
    }

    @Test func unsupportedACPVersionRestoresInputBeforeSubmitting() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("codex-acp")
        let script = """
        #!/bin/sh
        read -r hello
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentInfo":{"name":"@agentclientprotocol/codex-acp","version":"unknown"},"agentCapabilities":{"loadSession":true}}}'
        if read -r unexpected; then touch unexpected; fi
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent, agent: .codex)
        let engine = RustCoreEngineClient(store: store, endpoints: [.codex: executable])
        defer { engine.shutdown() }
        let chat = store.current
        let original = "  打开测试页\n"
        chat.draft = original
        if let error = await engine.browser.authorize(chat) {
            #expect(error.contains("install-browser-mcp.sh") && chat.draft == original)
            return
        }
        engine.send(chat)
        chat.draft = "新输入"
        for _ in 0..<300 where chat.running {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!chat.running && chat.native == nil)
        #expect(chat.draft.contains(original) && chat.draft.contains("新输入"))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("unexpected").path))
        #expect(chat.blocks.contains { if case let .note(text) = $0 { text.contains("未通过浏览器验证") } else { false } })
        #expect(engine.browser.owns(chat) && chat.browserRecovery == nil)
    }
}
