import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor struct BrowserAccessTests {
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
        if !FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/.local/share/sololab/browser/1.17.0/chrome-devtools-mcp") {
            #expect(error != nil && !access.owns(chat))
            return
        }
        #expect(error == nil && access.owns(chat))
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
}
