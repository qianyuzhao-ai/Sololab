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
        #expect(settings.conversationSplitWidth == 404)
        #expect(settings.embeddedTreeWidth == 248)
        #expect(settings.isEmbeddedTreePresented)
        #expect(!settings.showHiddenWorkspaceFiles)
        #expect(settings.shortcuts.binding(for: .toggleRightSidebar).displayString == "⌥⌘I")
        #expect(settings.shortcuts.validate(ShortcutAction.toggleSessionSummary.defaultBinding, for: .toggleRightSidebar)
            == .conflictsWithAction(.toggleSessionSummary))

        let custom = ShortcutBinding(key: "i", keyCode: 34, modifiers: [.command, .shift])
        try settings.shortcuts.setBinding(custom, for: .toggleRightSidebar).get()
        settings.isRightSidebarPresented = true
        settings.isEmbeddedTreePresented = false
        settings.showHiddenWorkspaceFiles = true
        settings.conversationSplitWidth = 100
        #expect(settings.conversationSplitWidth == 280)
        settings.conversationSplitWidth = 980
        #expect(settings.conversationSplitWidth == 980)
        settings.conversationSplitWidth = 432
        settings.embeddedTreeWidth = 80
        #expect(settings.embeddedTreeWidth == 168)
        settings.embeddedTreeWidth = 600
        #expect(settings.embeddedTreeWidth == 480)
        settings.embeddedTreeWidth = 264

        let loaded = AppSettings(defaults: defaults)
        #expect(loaded.isRightSidebarPresented)
        #expect(loaded.conversationSplitWidth == 432)
        #expect(loaded.embeddedTreeWidth == 264)
        #expect(!loaded.isEmbeddedTreePresented)
        #expect(loaded.showHiddenWorkspaceFiles)
        #expect(loaded.shortcuts.binding(for: .toggleRightSidebar) == custom)
    }

    @Test func fourTierPureDockedLayoutAndManualIntent() {
        var layout = RightSidebarLayout()
        layout.resize(to: 1440)
        #expect(layout.tier == .fourColumn)
        #expect(layout.leftVisible(rightPresented: true))
        #expect(layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 1200))

        // Conventional desktop (< 1440pt) auto-collapses left history sidebar, keeping Chat + Stage + Tree
        layout.resize(to: 1280)
        #expect(layout.tier == .goldenWorkbench)
        #expect(!layout.leftVisible(rightPresented: true))
        #expect(layout.leftVisible(rightPresented: false))
        #expect(layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 1280))

        // Manual left toggle in 960..<1440 keeps right panel docked while temporarily folding embedded tree
        let keepRight = layout.setLeft(true, rightPresented: true)
        #expect(keepRight)
        #expect(layout.leftVisible(rightPresented: true))
        #expect(!layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 1040))

        // Compact split (600..<960) folds both left sidebar and embedded tree by default, keeping Chat + Active Tab Stage
        layout.resize(to: 840)
        #expect(layout.tier == .compactSplit)
        #expect(!layout.leftVisible(rightPresented: true))
        #expect(!layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 840))
        #expect(layout.conversationWidth(preferred: 700, detailWidth: 840) == 574)

        // On wide desktops (e.g. 1512pt), conversation pane can expand freely up to detailWidth - 266pt while shrinking right panel to 260pt (auto-folding tree below 434pt)
        layout.resize(to: 1512)
        #expect(layout.conversationWidth(preferred: 1200, detailWidth: 1512) == 1200)
        #expect(layout.conversationWidth(preferred: 1400, detailWidth: 1512) == 1246)
        #expect(!layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 1512, panelWidth: 260))
        #expect(layout.embeddedTreeVisible(preferred: true, rightPresented: true, userMaximized: false, detailWidth: 1512, panelWidth: 434))

        // Ultra-narrow (< 600, including 480x460) enters inline maximized panel mode without floating scrims
        layout.resize(to: 480)
        #expect(layout.tier == .maximizedPanel)
        #expect(layout.isPanelMaximized(rightPresented: true, userMaximized: false))
        #expect(!layout.leftVisible(rightPresented: true))

        // Returning to >= 1440 restores user's original left sidebar preference
        layout.resize(to: 1480)
        #expect(layout.leftVisible(rightPresented: true))
    }

    @Test func multiTabStackAndBrowserLaunchpadReplacement() {
        var stack = RightWorkbenchTabStack()
        #expect(stack.tabs.isEmpty && stack.activeTab == nil)

        // Clicking '+' opens a New Tab page; clicking '+' again reuses the active blank New Tab
        stack.openNewTab()
        #expect(stack.tabs.count == 1 && stack.activeTab?.isNewTab == true)
        let firstNewID = stack.activeID
        stack.openNewTab()
        #expect(stack.tabs.count == 1 && stack.activeID == firstNewID)

        // Picking a Markdown file on New Tab replaces the New Tab in-place as a pinned rendered tab
        stack.openFile("CHANGELOG.md", pin: false)
        #expect(stack.tabs.count == 1)
        #expect(stack.activeTab?.filePath == "CHANGELOG.md")
        #expect(stack.activeTab?.isPinned == true)
        #expect(stack.activeTab?.fileViewMode == .rendered)

        // Single-clicking files in the embedded tree reuses a single transient (unpinned) tab
        stack.openFile("app/Sources/Window/Workbench.swift", pin: false)
        #expect(stack.tabs.count == 2)
        #expect(stack.activeTab?.filePath == "app/Sources/Window/Workbench.swift")
        #expect(stack.activeTab?.isPinned == false)
        #expect(stack.activeTab?.fileViewMode == .raw)

        stack.openFile("DESIGN.md", pin: false)
        #expect(stack.tabs.count == 2)
        #expect(stack.activeTab?.filePath == "DESIGN.md")
        #expect(stack.activeTab?.isPinned == false)

        // Double-click pins the transient tab; subsequent single-click creates a new transient tab
        stack.openFile("DESIGN.md", pin: true)
        #expect(stack.activeTab?.isPinned == true)
        stack.openFile("AGENTS.md", pin: false)
        #expect(stack.tabs.count == 3)

        // Opening functional tabs from a New Tab replaces the New Tab in-place and enforces singletons
        stack.openNewTab()
        #expect(stack.tabs.count == 4)
        stack.openChanges()
        #expect(stack.tabs.count == 4 && stack.activeTab?.kind == .changes)
        stack.openNewTab()
        stack.openChanges()
        #expect(stack.tabs.count == 4 && stack.activeTab?.kind == .changes)
        stack.openOutline()
        #expect(stack.tabs.count == 5 && stack.activeTab?.kind == .outline)

        // Cross-workspace pruning removes file tabs while retaining functional tabs
        stack.removeFileTabs()
        #expect(stack.tabs.map(\.kind) == [.changes, .outline])

        // Closing all tabs leaves stack empty for the docked launchpad
        stack.closeAll()
        #expect(stack.tabs.isEmpty && stack.activeTab == nil)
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
