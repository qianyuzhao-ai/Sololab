import Foundation
import SololabCore
import Testing
@testable import Sololab

@MainActor
final class PiWorkspace {
    let root: URL
    let store: WorkbenchStore
    let engine: RustCoreEngineClient
    var chat: Conversation { store.current }

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("core/crates/sololab-core/src/session/pi_fixture.py")
        let endpoint = root.appendingPathComponent("pi-acp")
        try FileManager.default.copyItem(at: fixture, to: endpoint)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: endpoint.path)
        let project = WorkspaceProject(name: "Test", path: root.path)
        store = WorkbenchStore(chats: [Conversation("测试", .pi, project: project.name)], projects: [project])
        engine = RustCoreEngineClient(store: store, endpoints: [.pi: endpoint])
    }

    func close() {
        engine.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func write(_ name: String, _ text: String = "") throws -> String {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    var trace: String { (try? String(contentsOf: root.appendingPathComponent("trace"), encoding: .utf8)) ?? "" }

    func wait(until complete: () -> Bool) async throws {
        for _ in 0..<600 {
            if complete() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(complete())
    }
}

@MainActor struct PiFlowTests {
    @Test func conversionRequiresConsentAndSendsOnlyWhatWasPreviewed() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        let path = try workspace.write("demo.swift", "let a = 1")
        let picture = try workspace.write("image.png", "mock png")
        chat.draft = "  看一下 "
        chat.files = [path, picture]
        workspace.engine.send(chat)
        try await workspace.wait { chat.attachmentConfirmation != nil }
        #expect(!chat.running && chat.blocks.isEmpty && !workspace.trace.contains("new"))
        chat.attachmentConfirmation = nil
        #expect(chat.files == [path, picture] && chat.draft == "  看一下 ")
        workspace.engine.send(chat)
        try await workspace.wait { chat.attachmentConfirmation != nil }
        let confirmation = try #require(chat.attachmentConfirmation)
        #expect(confirmation.review.textFiles == ["demo.swift"] && confirmation.review.imagePaths == [picture])
        #expect(confirmation.review.text.contains("let a = 1"))
        try workspace.write("demo.swift", "changed after preview")
        workspace.engine.confirmPiAttachments(confirmation, in: chat)
        try await workspace.wait { !chat.running }
        #expect(workspace.trace.contains(confirmation.review.text))
        #expect(!workspace.trace.contains("changed after preview"))
        #expect(chat.blocks.first == .prompt(confirmation.review.text, ["image.png"], localPaths: [picture]))
        #expect(chat.draft.isEmpty && chat.files.isEmpty)
    }

    @Test func mixedResourcesReplayOnlyMatchesTheSentSnapshot() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        try workspace.write("resources")
        let chat = workspace.chat
        let files = try [workspace.write("测试 file.swift", "let a = 1\r\n"), workspace.write("image.png", "image"),
                         workspace.write("more.md", "[Embedded Context] not a path\n")]
        chat.draft = "inspect"
        chat.files = files
        workspace.engine.send(chat)
        try await workspace.wait { chat.attachmentCheckID == nil && !chat.running }
        let native = try #require(chat.native)
        let original = try #require(chat.blocks.first)
        #expect(chat.attachmentConfirmation == nil)
        try FileManager.default.removeItem(atPath: files[0])
        try workspace.write("more.md", "changed")
        workspace.engine.releaseSession(chat)
        await workspace.engine.sync(chat)
        #expect(chat.syncError == nil && chat.blocks.first == original && chat.native == native)
        let replay = workspace.root.appendingPathComponent("replay")
        let sent = try String(contentsOf: replay, encoding: .utf8)
        try workspace.write("replay", sent.replacingOccurrences(of: "let a = 1", with: "let a = 2"))
        chat.draft = "保留"
        await workspace.engine.sync(chat)
        #expect(chat.syncError != nil && chat.blocks.first == original && chat.draft == "保留")
    }

    @Test(arguments: ["demo.mp3", "archive.bin", "large.txt", "test.png"])
    func unsupportedInputsAreNamedAndKept(file: String) async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        try workspace.write("no-image")
        let content = file == "large.txt" ? String(repeating: "x", count: 262145) : "x\0"
        let path = try workspace.write(file, content)
        let chat = workspace.chat
        chat.draft = "check"
        chat.files = [path]
        workspace.engine.send(chat)
        try await workspace.wait { chat.attachmentCheckID == nil }
        #expect(chat.composerNotice?.contains(file) == true)
        #expect(chat.files == [path] && chat.draft == "check" && !chat.running && chat.blocks.isEmpty)
        #expect(!workspace.trace.contains("new"))
    }

    @Test(arguments: ["injected", "late", "promptRequired", "failed"])
    func piSteeringNeverCancelsOrDuplicates(outcome: String) async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        chat.draft = "hold"
        workspace.engine.send(chat)
        try await workspace.wait { chat.blocks.contains(.prose("working")) }
        #expect(workspace.engine.canSteer(for: chat))
        chat.draft = outcome
        workspace.engine.interject(chat)
        try await workspace.wait { !chat.running }
        let frames = workspace.trace.components(separatedBy: "\n")
        #expect(!frames.contains("cancel"))
        #expect(frames.filter { $0 == "initialize" }.count == 1)
        #expect(frames.filter { $0 == "steering" }.count == 1)
        #expect(frames.filter { $0 == outcome }.count == (outcome == "promptRequired" ? 1 : 0))
        if outcome == "failed" {
            #expect(chat.queuedPrompts.map(\.text) == ["failed"])
        } else {
            #expect(chat.blocks.filter { $0 == .prompt(outcome, []) }.count == 1)
        }
    }

    @Test func explicitStopKeepsTheQueue() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        chat.draft = "hold"
        workspace.engine.send(chat)
        try await workspace.wait { chat.blocks.contains(.prose("working")) }
        chat.draft = "next"
        workspace.engine.enqueue(chat)
        workspace.engine.stop(chat)
        try await workspace.wait { !chat.running }
        #expect(chat.queuedPrompts.map(\.text) == ["next"])
        #expect(workspace.trace.contains("cancel") && !workspace.trace.contains("next"))
    }
}

@MainActor struct PiCommandTests {
    @Test func projectDiscoveryIsScopedAndExplicitEmptyClearsEverything() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        try workspace.write("commands", "custom")
        let stale = [SlashCommandItem(name: "other", description: "stale", inputHint: "old")]
        await workspace.engine.loadPiCommands(in: chat)
        let sections = SkillCatalog.groupedSections(agent: .pi, chatCommands: chat.availableCommands,
                                                    catalogCommands: stale, localSkills: stale)
        #expect(sections.commands.map(\.name) == ["session", "name", "explain", "custom"])
        #expect(sections.commands[2].description.contains("提示词模板"))
        #expect(sections.skills.map(\.name) == ["skill:design"])
        #expect(sections.skills[0].description.contains("Pi 当前项目已加载"))
        #expect(SkillCatalog.insertionDraft(for: sections.skills[0], agent: .pi) == "/skill:design ")
        #expect(SkillCatalog.activeCommandContext(in: "/name ", agent: .pi,
                chatCommands: chat.availableCommands, catalogCommands: stale)?.argumentHint == "<name>")
        #expect(SkillCatalog.activeCommandContext(in: "/other ", agent: .pi,
                chatCommands: chat.availableCommands, catalogCommands: stale) == nil)
        chat.draft = "revoke"
        workspace.engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(chat.availableCommands.isEmpty)
        #expect(SkillCatalog.groupedSections(agent: .pi, chatCommands: chat.availableCommands,
                                             catalogCommands: stale, localSkills: stale).isEmpty)
        #expect(workspace.store.agentCatalogs[.pi]?.availableCommands.isEmpty != false)
    }

    @Test func exportAndCompactionAreTransientButTheirResultsAreKept() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        for draft in ["one", "two", "/export", "/compact"] {
            chat.draft = draft
            workspace.engine.send(chat)
            try await workspace.wait { !chat.running }
            if draft == "/export" {
                #expect(chat.commandOutput?.text.contains("file:///test.html") == true)
            }
        }
        #expect(chat.blocks.count == 4)
        guard case let .prompt(_, _, _, cursor) = chat.blocks[2] else {
            Issue.record("missing prompt")
            return
        }
        #expect(cursor?.piCompacted == true)
        let restored = try reconcileForProvider(provider: .pi, local: chat.blocks.compactMap(\.stored),
                                               remote: [.prompt(text: "two", files: []), .text(text: "ok")])
        #expect(restored.map(Block.init) == chat.blocks)
    }

    @Test func guidancePreservesDraftAndDoesNotSendUnsupportedCommands() throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        for draft in ["/model custom", "/thinking high", "/clear", "/queue"] {
            chat.draft = draft
            workspace.engine.send(chat)
            #expect(chat.composerNotice != nil && chat.draft == draft && !chat.running)
        }
        #expect(workspace.trace.isEmpty)
        #expect(SkillCatalog.isEphemeralSlashCommand("/queue", for: .pi))
        #expect(!SkillCatalog.isEphemeralSlashCommand("/mcp", for: .pi))
        #expect(!SkillCatalog.isEphemeralSlashCommand("/skill:hello", for: .pi))
    }

    @Test func retriesStayOutOfProseAndOnlyFinalResponseDeterminesOutcome() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        var completions: [Bool] = []
        workspace.engine.onReplyCompleted = { _, success in completions.append(success) }
        let chat = workspace.chat
        chat.draft = "retry"
        workspace.engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(completions == [true])
        #expect(chat.piNotices.count == 3)
        #expect(chat.blocks.last == .prose("**before**"))
        chat.draft = "failed-retry"
        workspace.engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(completions == [true, false])
        #expect(chat.piNotices.count == 2)
        #expect(chat.blocks.contains { if case let .note(s) = $0 { s.contains("Final failure") } else { false } })
    }
}

extension PiWorkspace {
    func ask(_ command: String, in target: Conversation? = nil) async throws -> PendingDecision {
        let current = target ?? chat
        current.draft = command
        engine.send(current)
        try await wait { current.waiting }
        guard case let .pendingDecision(decision) = current.blocks.last else {
            throw HistoryError.Unavailable(message: "Missing extension question")
        }
        return decision
    }

    var answers: [[String: Any]] {
        let raw = (try? String(contentsOf: root.appendingPathComponent("answers"), encoding: .utf8)) ?? ""
        return raw.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }
}

@MainActor struct PiQuestionTests {
    @Test func extensionChoicesUseTheOriginalIDAndNeverAcceptStaleAnswers() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        let select = try await workspace.ask("ask")
        #expect(select.category == .extensionQuestion)
        #expect(select.title == "Pick an answer" && select.detail == "Extension detail\nExact question")
        #expect(select.options.map(\.optionId) == ["choice-0", "choice-1", "choice-2"])
        #expect(select.options.allSatisfy { $0.kind == "allow_once" })
        let reply = DecisionReply(token: select.token, optionId: "choice-2")
        workspace.engine.answer(reply, in: chat)
        try await workspace.wait { !chat.running }
        #expect(workspace.answers.count == 1)
        #expect(workspace.answers.first?["id"] as? Int == 7)
        #expect(workspace.answers.first?["optionId"] as? String == "choice-2")
        let confirm = try await workspace.ask("confirm")
        #expect(confirm.token != select.token)
        workspace.engine.answer(DecisionReply(token: select.token, optionId: "yes"), in: chat)
        workspace.engine.answer(DecisionReply(token: confirm.token, optionId: "no"), in: chat)
        try await workspace.wait { !chat.running }
        #expect(workspace.answers.count == 2)
        #expect(workspace.answers.last?["optionId"] as? String == "no")
        #expect(workspace.answers.last?["outcome"] as? String == "selected")
        _ = try await workspace.ask("string")
        workspace.engine.stop(chat)
        try await workspace.wait { !chat.running }
        #expect(workspace.answers.last?["id"] as? String == "7")
        #expect(workspace.answers.last?["outcome"] as? String == "cancelled")
    }

    @Test func unsupportedTUIShowsRawNoticeAndActionableAlternative() async throws {
        let workspace = try PiWorkspace()
        defer { workspace.close() }
        let chat = workspace.chat
        chat.draft = "unsupported"
        workspace.engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(!chat.waiting && chat.piNotices.count == 2)
        #expect(chat.piNotices.first?.contains("Pi input UI request") == true)
        #expect(chat.piNotices.last?.contains("Pi editor UI request") == true)
        #expect(chat.piNotices.allSatisfy { $0.contains("/review uncommitted") })
        chat.draft = "ok"
        workspace.engine.send(chat)
        try await workspace.wait { !chat.running }
        #expect(chat.blocks.last == .prose("ok"))
    }
}
