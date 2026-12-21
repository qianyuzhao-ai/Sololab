import Testing
@testable import Sololab

@MainActor struct MockTests {
    @Test func isolatedTurns() async throws {
        let engine = PreviewMockEngine()
        let a = Conversation("A", .codex)
        let b = Conversation("B", .pi)
        a.draft = "测试"
        a.files = ["App.swift"]
        b.draft = "草稿"
        engine.send(a)
        #expect(a.blocks.first == .prompt("测试", ["App.swift"]))
        #expect(a.files.isEmpty && a.draft.isEmpty)
        #expect(b.blocks.isEmpty && b.draft == "草稿")
        engine.send(b)
        a.draft = "下一条"
        engine.send(a)
        #expect(a.draft == "下一条")
        engine.stop(a)
        let stopped = a.blocks
        try await Task.sleep(for: .milliseconds(130))
        #expect(a.blocks == stopped && a.blocks.last == .note("已停止"))
        #expect(!a.running && b.running)
        engine.stop(b)
    }

    @Test func decisionsAreSingleUse() {
        let engine = PreviewMockEngine()
        let chat = Conversation("测试", .agy, [.question("运行", ["允许一次", "拒绝"])])
        engine.answer("不存在", in: chat)
        #expect(chat.waiting)
        engine.answer("拒绝", in: chat)
        engine.answer("允许一次", in: chat)
        #expect(chat.blocks == [.note("运行 · 拒绝")])
        #expect(!chat.running && !chat.waiting)
    }

    @Test func emptyInputAndPendingQuestion() {
        let engine = PreviewMockEngine()
        let chat = Conversation("测试", .pi)
        chat.draft = "  \n"
        engine.send(chat)
        #expect(chat.blocks.isEmpty)
        chat.blocks = [.question("格式", ["列表", "表格"])]
        chat.draft = "后续"
        engine.send(chat)
        #expect(chat.waiting && chat.draft == "后续")
        engine.stop(chat)
        #expect(chat.blocks == [.note("已停止")])
    }
}
