import Foundation
import SololabCore
import Testing
@testable import Sololab

struct RightSidebarTests {
    @MainActor @Test func settingsAndShortcutSurviveRelaunch() throws {
        let name = "rightSidebar.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.isRightSidebarPresented)
        #expect(settings.rightSidebarTab == .changes)
        #expect(settings.rightSidebarWidth == 280)
        #expect(!settings.showHiddenWorkspaceFiles)
        #expect(settings.shortcuts.binding(for: .toggleRightSidebar).displayString == "⌥⌘I")
        #expect(settings.shortcuts.validate(ShortcutAction.toggleSessionSummary.defaultBinding, for: .toggleRightSidebar)
            == .conflictsWithAction(.toggleSessionSummary))
        let custom = ShortcutBinding(key: "i", keyCode: 34, modifiers: [.command, .shift])
        try settings.shortcuts.setBinding(custom, for: .toggleRightSidebar).get()
        settings.isRightSidebarPresented = true
        settings.rightSidebarTab = .outline
        settings.showHiddenWorkspaceFiles = true
        settings.rightSidebarWidth = -100
        #expect(settings.rightSidebarWidth == 240)
        settings.rightSidebarWidth = 900
        #expect(settings.rightSidebarWidth == 420)
        settings.rightSidebarWidth = 314
        let loaded = AppSettings(defaults: defaults)
        #expect(loaded.isRightSidebarPresented)
        #expect(loaded.rightSidebarWidth == 314)
        #expect(loaded.rightSidebarTab == .outline)
        #expect(loaded.showHiddenWorkspaceFiles)
        #expect(loaded.shortcuts.binding(for: .toggleRightSidebar) == custom)
    }

    @Test func automaticCollapseRespectsManualIntent() {
        var layout = RightSidebarLayout()
        layout.resize(to: 1040)
        #expect(layout.mode == .columns)
        #expect(layout.leftVisible(rightPresented: true))
        #expect(layout.panelWidth(preferred: 420, detailWidth: 800) == 280)
        layout.resize(to: 1039)
        #expect(layout.mode == .exclusive)
        #expect(!layout.leftVisible(rightPresented: true))
        #expect(layout.leftVisible(rightPresented: false))
        layout.resize(to: 760)
        #expect(layout.mode == .exclusive)
        #expect(layout.panelWidth(preferred: 420, detailWidth: 760) == 240)
        let exclusiveRight = layout.setLeft(true, rightPresented: true)
        #expect(!exclusiveRight)
        layout.resize(to: 759)
        #expect(layout.mode == .drawer)
        #expect(!layout.leftVisible(rightPresented: true))
        layout.resize(to: 480)
        #expect(!layout.leftVisible(rightPresented: false))
        #expect(layout.panelWidth(preferred: 420, detailWidth: 480) == 416)
        layout.resize(to: 1240)
        #expect(layout.leftVisible(rightPresented: true))
        let manualRight = layout.setLeft(false, rightPresented: true)
        #expect(manualRight)
        layout.resize(to: 730)
        layout.resize(to: 1080)
        #expect(!layout.leftVisible(rightPresented: true))
        let wideRight = layout.setLeft(true, rightPresented: true)
        #expect(wideRight)
    }
}

extension RightSidebarTests {
    @Test func onlyContinuousSnapshotsProduceNetStats() throws {
        func edit(_ path: String, _ old: String?, _ new: String) -> Block {
            .tool(ToolItem(id: "repeat", kind: .edit, title: "编辑", diffs: [
                FileDiff(path: path, oldText: old, newText: new)
            ]))
        }
        let blocks: [Block] = [
            .prompt("更改文件", []),
            edit("./undo", "初始", "暂存"), edit("src/../src/a", "第 1 行\n", "第 2 行\n"),
            edit("b", "func x()", "func x1()"), edit("c", nil, "c1"),
            .prompt("继续", []), .prose("正在编辑"),
            edit("file:///tmp/repo/src/a", "第 2 行\n", "第 1 行\n另加一行\n"),
            edit("/tmp/repo/undo", "暂存", "初始"), edit("b", "func y()", "func y1()"), edit("c", "c1", "c2")
        ]
        let source = SessionOutlineBuilder.build(blocks: blocks, running: false, root: "/tmp/repo")
        let changes = SessionChangesAggregator.aggregate(source.edits)
        #expect(changes.map(\.path) == ["src/a", "b", "c", "undo"])
        let net = try #require(changes.first)
        #expect(net.stats == FileLineStats(added: 1, removed: 0))
        #expect(net.edits.map(\.turn) == [0, 1])
        #expect(net.edits.last?.stepID == "turn-1-tool-repeat-1")
        #expect(net.netDiff?.oldText == "第 1 行\n")
        for change in changes[1...2] {
            #expect(change.stats == nil)
            #expect(change.netDiff == nil)
            #expect(change.edits.count == 2)
        }
        #expect(changes.last?.restored == true)
        #expect(source.outline.turns.last?.activity == .changed(4))
    }

    @MainActor @Test func outlineUsesLatestPlanAgentsAndActualToolAnchors() async throws {
        func agent(_ role: String, _ state: ToolStatus, _ step: String) -> Block {
            .tool(ToolItem(id: "task", title: "Agent", subagent: SubagentSnapshot(
                sessionId: "child", title: "Agent", role: role, status: state, recentSteps: [step]
            )))
        }
        let blocks: [Block] = [
            .note("会话前言"), .prompt("  第一行    描述  \n第二行", []),
            .plan(PlanSnapshot(markdown: "旧计划")), agent("审阅", .pending, "检查"),
            .tool(ToolItem(title: "失败", status: .failed)),
            .prompt("", ["screenshot.png", "a.jpg"]), .plan(PlanSnapshot(entries: [
                PlanEntry(content: "设计", status: .completed), PlanEntry(content: "实现", status: .inProgress)
            ])), agent("审阅", .completed, "完成"),
            .question("允许？", ["是"]), .prose("部分响应")
        ]
        let chat = Conversation("大纲", .codex, blocks)
        chat.running = true
        let cache = SessionInspectorCache()
        let snapshot = await cache.read(chat.blocks, key: .init(chat: chat, root: nil))
        let outline = snapshot.outline
        #expect(outline.plan?.completedCount == 1)
        #expect(outline.hasActivity)
        #expect(outline.agents.count == 1)
        #expect(outline.agents.first?.detail == "完成")
        #expect(outline.agents.first?.active == false)
        #expect(outline.turns.map(\.title) == ["第一行 描述", "screenshot.png 等 2 个附件"])
        #expect(outline.turns.map(\.id) == [1, 2])
        #expect(outline.turns.map(\.activity) == [.failure, .permission])
        let items = try #require(TurnGrouping.build(blocks: blocks, isSessionRunning: true).last?.items)
        let stepIDs = items.flatMap { item -> [String] in
            if case let .processGroup(group) = item { return group.steps.map(\.id) }
            return []
        }
        let stepID = try #require(outline.agents.first?.stepID)
        #expect(stepIDs.contains(stepID))
        chat.blocks[chat.blocks.count - 1] = .prose("部分响应，流式更新")
        chat.bumpRevision()
        let same = await cache.read(chat.blocks, key: .init(chat: chat, root: nil))
        #expect(same.id == snapshot.id)
        chat.blocks.append(.plan(PlanSnapshot(markdown: "  \n ")))
        let cleared = await cache.read(chat.blocks, key: .init(chat: chat, root: nil))
        #expect(cleared.outline.plan == nil)
        #expect(!cleared.outline.hasActivity)
    }
}

extension RightSidebarTests {
    @Test @MainActor func streamingKeepsUnchangedFileResultsAndTracksEveryToolAnchor() async throws {
        var edit = ToolItem(id: "one", title: "编辑", diffs: [
            FileDiff(path: "a/common.swift", oldText: "", newText: "a")
        ])
        let chat = Conversation("长对话", .codex, [
            .note("会话前言"), .prompt("第一轮", []), .tool(edit),
            .prompt("第二轮", []), .tool(ToolItem(id: "two", title: "编辑", diffs: [
                FileDiff(path: "b/common.swift", oldText: "", newText: "b")
            ])), .prose("正在输出")
        ])
        let cache = SessionInspectorCache()
        func next() async -> SessionInspectorSnapshot {
            chat.bumpRevision()
            return await cache.read(chat.blocks, key: .init(chat: chat, root: nil))
        }
        let start = await next()
        #expect(start.index.duplicateNames == ["common.swift"])
        #expect(start.index.positions["b/common.swift"] == 1)
        #expect(WorkspaceDiffSection.session(start.changes[0], byEdit: true).first?.title == "第 1 轮编辑")
        #expect(WorkspaceDiffSection.session(start.changes[1], byEdit: true).first?.title == "第 2 轮编辑")
        edit.terminalOutput = "输出变化不影响目录"
        chat.blocks[2] = .tool(edit)
        for revision in 0..<16 {
            chat.blocks[5] = .prose("生成中 \(revision)")
            let streamed = await next()
            #expect(streamed.id == start.id)
        }
        edit.status = .failed
        chat.blocks[2] = .tool(edit)
        let failed = await next()
        #expect(failed.outline.turns.first?.activity == .failure)
        #expect(failed.changes[0] === start.changes[0])
        edit.diffs[0].newText = "new"
        chat.blocks[2] = .tool(edit)
        let updated = await next()
        #expect(updated.changes[0] !== start.changes[0])
        #expect(updated.changes[1] === start.changes[1])
        chat.blocks.insert(.prose("插入文字"), at: 2)
        let moved = await next()
        #expect(moved.changes.first?.edits.first?.stepID == "turn-1-tool-one-1")
        chat.blocks[2] = .question("待确认", ["允许"])
        let pending = await next()
        #expect(pending.outline.turns.first?.activity == .permission)
        chat.running = true
        let running = await next()
        #expect(running.outline.turns.last?.activity == .running)
    }
}
