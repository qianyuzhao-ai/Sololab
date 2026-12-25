import AppKit
import SololabCore
import SwiftUI
import Testing
@testable import Sololab

struct WorkspaceReaderTests {
    private static let readerTestWidth: CGFloat = 860
    private static let readerTestHeight: CGFloat = 600

    @Test func splitPadsUnevenRunsAndNeverBridgesGaps() {
        let patch = """
        @@ -1,4 +1,4 @@
         start
        -old 1
        -old 2
        +new 1
         anchor
        +after
        @@ -48 +48 @@
        -last
        +final
        """
        let lines = GitWorkspaceInspector.parsePatch(patch)
        let rows = WorkspaceSplitRow.align(lines)
        #expect(rows.map { $0.before?.text } == ["start", "old 1", "old 2", "anchor", nil, "⋯", "last"])
        #expect(rows.map { $0.after?.text } == ["start", "new 1", nil, "anchor", "after", "⋯", "final"])
        let forward = WorkspaceLineSelection.dragging(section: 1, start: 1, end: 4, count: rows.count) {
            rows[$0].after?.newLineNumber
        }
        #expect(forward?.lines == 2...4)
        #expect(forward?.contains(2, section: 0) == false)
        #expect(forward?.contains(2, section: 1) == true)
        let reverse = WorkspaceLineSelection.dragging(section: 1, start: 4, end: 1, count: rows.count) {
            rows[$0].after?.newLineNumber
        }
        #expect(reverse == forward)
        let empty = WorkspaceLineSelection.dragging(section: 1, start: 2, end: 4, count: rows.count) {
            rows[$0].after?.newLineNumber
        }
        #expect(empty == nil)
        let one = WorkspaceLineSelection.dragging(section: 1, start: 1, end: 2, count: rows.count) {
            rows[$0].after?.newLineNumber
        }
        #expect(one?.suffix == "2")
    }

    @Test func partialEditsKeepIndividualTitlesAndMissingBaseline() throws {
        let blocks: [Block] = [
            .prompt("一", []), .tool(ToolItem(title: "编辑", diffs: [.init(path: "a", newText: "first")])),
            .prompt("二", []), .tool(ToolItem(title: "编辑", diffs: [.init(path: "a", oldText: "other", newText: "next")]))
        ]
        let source = SessionOutlineBuilder.build(blocks: blocks, running: false, root: nil)
        let file = try #require(SessionChangesAggregator.aggregate(source.edits).first)
        let sections = WorkspaceDiffSection.session(file, byEdit: false)
        #expect(sections.map(\.title) == ["第 1 轮编辑", "第 2 轮编辑"])
        #expect(sections.first?.badge == "无前序快照")
        #expect(sections.first?.stepID == "turn-0-b-0")
        #expect(sections[1].stepID == "turn-1-b-0")
        let missing = WorkspaceSplitRow.align(sections[0].lines)
        #expect(missing.first?.before == nil)
        #expect(missing.first?.after?.kind == .context)
    }

    @MainActor @Test func findAndSyntaxUseUnicodeSafeOffsets() async throws {
        let code = #"let 示例 = "🍃 Code // 关键词" + 42 // Code"#
        let tokens = WorkspaceSyntax.tokens(code)
        #expect(tokens.map(\.role) == [.keyword, .string, .number, .comment])
        let hits = try await WorkspaceFindHit.find("code", in: [code, "let CODE = 0"])
        #expect(hits.map(\.index) == [0, 0, 1])
        #expect((code as NSString).substring(with: hits[0].range) == "Code")
        let chinese = try await WorkspaceFindHit.find("关键词", in: [code])
        let displayed = WorkspaceSourceReader.highlight(code, match: chinese.first?.range)
        #expect(String(displayed.characters) == code)
        #expect(displayed.runs.contains { $0.backgroundColor == DS.Color.accent })
        #expect(displayed.runs.contains { $0.foregroundColor == DS.Color.codeString })
    }

    @MainActor @Test func adjacentChangesAndLineReferencesKeepFileTabOpenAndPinned() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.file("demo.swift", "one\nnext\n")
        try fixture.file("README.md", "# 标题\n\n正文\n")
        let controller = RightSidebarController()
        defer { controller.close() }
        let chat = Conversation("审阅", .codex, [
            .prompt("编辑", []),
            .tool(ToolItem(title: "编辑", diffs: [
                FileDiff(path: "demo.swift", oldText: "one\ntwo\n", newText: "one\nnext\n"),
                FileDiff(path: "README.md", oldText: "", newText: "# 标题\n\n正文\n")
            ]))
        ])
        controller.bind(.init(chatID: chat.id, path: fixture.root.path, missing: false),
                        hidden: false, active: true)
        await controller.updateSession(chat, key: .init(chat: chat, root: fixture.root.path))
        for _ in 0..<100 where controller.root == nil { try await Task.sleep(for: .milliseconds(10)) }

        controller.openChanges(scope: .session, selecting: "demo.swift")
        #expect(controller.adjacentChange(-1) == nil)
        let next = try #require(controller.adjacentChange(1))
        #expect(next == "README.md")
        controller.selectChangeFile(next)
        #expect(controller.adjacentChange(1) == nil)
        #expect(controller.adjacentChange(-1) == "demo.swift")

        // Open transient file tab; referencing lines injects into Composer, pins tab, and keeps it open
        controller.openFile("README.md", pin: false)
        #expect(controller.tabs.activeTab?.isPinned == false)
        let token = controller.insertionID
        chat.draft = "核对"
        controller.reference(.init(path: "README.md", source: .files), in: chat, lines: 1...2)
        #expect(chat.draft == "核对 README.md:1-2")
        #expect(chat.files.isEmpty)
        #expect(controller.insertionID != token)
        #expect(controller.tabs.activeFilePath == "README.md")
        #expect(controller.tabs.activeTab?.isPinned == true)
    }
}

extension WorkspaceReaderTests {
    @Test @MainActor func mountedCodeGuttersAllowDragSelectionInBothDiffModes() async throws {
        _ = NSApplication.shared
        let old = """
        import SwiftUI

        struct Greeting: View {
            var body: some View {
                Text("欢迎使用")
            }
        }
        """
        let new = """
        import SwiftUI

        struct Greeting: View {
            let count: Int = 42
            var body: some View {
                // 当前工作区的改动
                Text("文件变更")
            }
        }
        """
        let lines = UnifiedDiffBuilder.buildLines(oldText: old, newText: new)
        let sections = [WorkspaceDiffSection(id: 0, lines: lines)]
        var picked: WorkspaceLineSelection?
        let selection = Binding<WorkspaceLineSelection?>(get: { picked }, set: { picked = $0 })
        let bounds = NSRect(x: 0, y: 0, width: Self.readerTestWidth, height: Self.readerTestHeight)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        defer { window.contentView = nil }
        func draw(_ root: some View, _ name: String) async throws {
            host.rootView = AnyView(root.frame(width: bounds.width, height: bounds.height).background(DS.Color.surfaceCanvas))
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            if let directory = ProcessInfo.processInfo.environment["SOLOLAB_TEST_SNAPSHOTS"] {
                let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
            }
        }
        func drag(x: CGFloat, y: CGFloat, rows: Int) async throws {
            let h = DS.Size.workspacePreviewLineHeight
            for (type, dy) in [(NSEvent.EventType.leftMouseDown, 0), (.leftMouseDragged, rows), (.leftMouseUp, rows)] {
                let yOffset = y + CGFloat(dy) * h
                let point = NSPoint(x: x, y: bounds.height - yOffset)
                let area = try #require(host.hitTest(point) as? WorkspaceGutterTracker.Area)
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: area.mouseDown(with: event)
                case .leftMouseDragged: area.mouseDragged(with: event)
                default: area.mouseUp(with: event)
                }
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        let gutter = DS.Size.workspacePreviewGutterWidth
        let h = DS.Size.workspacePreviewLineHeight
        try await draw(WorkspaceDiffReader(sections: sections, split: false, selection: selection, jump: { _ in }), "unified")
        try await drag(x: gutter * 1.8, y: h * 0.5, rows: 2)
        #expect(picked?.lines == 1...3)
        picked = nil
        try await draw(WorkspaceDiffReader(sections: sections, split: true, selection: selection, jump: { _ in }), "split")
        try await drag(x: bounds.width / 2 + gutter / 2, y: h * 3.5, rows: -2)
        #expect(picked?.lines == 1...3)
        picked = nil
        try await draw(WorkspaceSourceReader(lines: UnifiedDiffBuilder.splitLines(new), selection: selection), "source")
        try await drag(x: gutter / 2, y: DS.Size.controlMd + DS.Space.md + h * 0.5, rows: 4)
        #expect(picked?.lines == 1...5)
    }
}

extension WorkspaceReaderTests {
    @MainActor @Test func editorTargetsUnselectedChangesWithoutReplacingOpenTabs() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.repository()
        try fixture.file("existing.swift", "one\ntwo\nreplacement\n")
        try fixture.file("fragment.swift", "header\r\nsecond\r\n  你好 🍃\r\nnew line\r\nfooter\r\n")
        let chat = Conversation("审阅", .pi, [
            .prompt("编辑", []), .tool(ToolItem(title: "编辑", diffs: [
                FileDiff(path: "existing.swift", oldText: "one\ntwo\nblank\n", newText: "one\ntwo\nreplacement\n"),
                FileDiff(path: "fragment.swift", newText: "你好 🍃\nnew line"),
                FileDiff(path: "outside.swift", oldText: "x", newText: "y")
            ]))
        ])
        let controller = RightSidebarController()
        defer { controller.close() }
        controller.bind(.init(chatID: chat.id, path: fixture.root.path, missing: false),
                        hidden: false, active: true)
        await controller.updateSession(chat, key: .init(chat: chat, root: fixture.root.path))
        for _ in 0..<100 where controller.root == nil { try await Task.sleep(for: .milliseconds(10)) }
        let fragment = InspectorSelection(path: "fragment.swift", source: .session)
        let other = InspectorSelection(path: "existing.swift", source: .session)
        controller.openFile(fragment.path, pin: true)
        for _ in 0..<100 where controller.filePreviews[fragment.path]?.preview == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let original = controller.filePreviews[fragment.path]?.id
        let link = await controller.editorLink(for: other)
        #expect(link?.startLine == 3)
        #expect(controller.tabs.activeFilePath == fragment.path)
        #expect(controller.filePreviews[fragment.path]?.id == original)
        let located = await controller.editorLink(for: fragment)
        #expect(located?.startLine == 3)
        let resolved = await WorkspaceLineOrigin.locate("你好 🍃\nnew line", path: fragment.path, root: controller.root)
        #expect(resolved.resolve(1...2) == 3...4)
        controller.reference(fragment, in: chat, lines: resolved.resolve(1...2))
        #expect(chat.draft == "fragment.swift:3-4")
        let explicit = await controller.editorLink(for: other, line: 1)
        #expect(explicit?.startLine == 1)
        let missing = await controller.editorLink(for: .init(path: "outside.swift", source: .session))
        #expect(missing == nil)
        for _ in 0..<100 where controller.git.files.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let git = await controller.editorLink(for: .init(path: "code.txt", source: .git))
        #expect(git?.startLine == 1)
        #expect(controller.tabs.activeFilePath == fragment.path)
        controller.setActive(false)
        let inactive = await controller.editorLink(for: other)
        #expect(inactive == nil)
    }

    @Test func ambiguousOrUnavailableFragmentsNeverProduceAbsoluteLineNumbers() async throws {
        let fixture = try InspectorFixture()
        defer { fixture.remove() }
        try fixture.file("example.txt", "first\nabc\nabc\nbanana\n")
        for fragment in ["abc", "ana", "missing line", ""] {
            let position = await WorkspaceLineOrigin.locate(fragment, path: "example.txt", root: fixture.root.path)
            #expect(position.resolve(1...1) == nil)
        }
        let noRoot = await WorkspaceLineOrigin.locate("first", path: "example.txt", root: nil)
        #expect(noRoot == .unknown)
        let unique = await WorkspaceLineOrigin.locate("abc\nabc", path: "example.txt", root: fixture.root.path)
        #expect(unique.resolve(1...2) == 2...3)
    }
}

extension WorkspaceReaderTests {
    @MainActor @Test func longDiffRetainsFullHeightForBothGutters() async throws {
        _ = NSApplication.shared
        let stress = ProcessInfo.processInfo.environment["SOLOLAB_TEST_READER_ROWS"].flatMap(Int.init)
        let count = stress ?? 256
        let lines = (0..<count).map { index in
            UnifiedDiffBuilder.DiffLine(id: index, kind: .added, oldLineNumber: nil, newLineNumber: index + 1,
                                        text: "    let value\(index) = \(index) // 代码审阅")
        }
        let bounds = NSRect(x: 0, y: 0, width: Self.readerTestWidth, height: Self.readerTestHeight)
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        let sections = [WorkspaceDiffSection(id: 0, lines: lines)]
        func gutter(_ view: NSView) -> WorkspaceGutterTracker.Area? {
            if let area = view as? WorkspaceGutterTracker.Area { return area }
            for child in view.subviews {
                if let found = gutter(child) { return found }
            }
            return nil
        }
        for split in [false, true] {
            let start = ContinuousClock.now
            let reader = WorkspaceDiffReader(sections: sections, split: split, selection: .constant(nil), jump: { _ in })
            let host = NSHostingView(rootView: reader.frame(width: bounds.width, height: bounds.height))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            for _ in 0..<120 where gutter(host) == nil {
                try await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
            }
            let area = try #require(gutter(host))
            #expect(abs(area.bounds.height - CGFloat(count) * DS.Size.workspacePreviewLineHeight) < 1)
            if stress != nil { print("长差异 \(count) 行，Split \(split)，布局耗时 \(ContinuousClock.now - start)") }
            window.contentView = nil
        }
        let source = WorkspaceSourceReader(lines: lines.map(\.text), selection: .constant(nil))
        let start = ContinuousClock.now
        let host = NSHostingView(rootView: source.frame(width: bounds.width, height: bounds.height))
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let area = try #require(gutter(host))
        #expect(abs(area.bounds.height - CGFloat(count) * DS.Size.workspacePreviewLineHeight) < 1)
        if stress != nil { print("长源码 \(count) 行，布局耗时 \(ContinuousClock.now - start)") }
    }
}

extension WorkspaceReaderTests {
    @MainActor @Test func pagingAcrossAHorizontallyScrollablePaneRendersTheLastRows() async throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: Self.readerTestWidth, height: Self.readerTestHeight)
        let count = 20_000
        var appeared: Set<Int> = []
        var scroll: ScrollViewProxy?
        let view = ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ScrollView(.horizontal) {
                        WorkspaceWindowedRows(count: count, viewport: bounds.size) { index in
                            Text(verbatim: "row \(index)")
                                .font(DS.Typography.code)
                                .onAppear { appeared.insert(index) }
                        }
                    }
                    .frame(width: bounds.width)
                    Text("End").id("bottom")
                }
            }
            .onAppear { scroll = proxy }
        }
        let host = NSHostingView(rootView: view.frame(width: bounds.width, height: bounds.height))
        let window = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
        }
        try await settle()
        #expect(appeared.contains(0))
        #expect(appeared.count < 100)
        let proxy = try #require(scroll)
        proxy.scrollTo("bottom", anchor: .bottom)
        try await settle()
        #expect(appeared.contains(count - 1))
        #expect(appeared.count < 200)
    }
}
