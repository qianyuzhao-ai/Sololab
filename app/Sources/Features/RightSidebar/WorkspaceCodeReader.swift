import AppKit
import SwiftUI

/// One native target per entire gutter, independent of the number of lazy source rows.
/// AppKit continues delivering drags that leave the original line or enter a scroll edge.
struct WorkspaceGutterTracker: NSViewRepresentable {
    let select: (Int, Int) -> Void

    final class Area: NSView {
        var select: ((Int, Int) -> Void)?
        private var anchor: Int?
        override var isFlipped: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .pointingHand)
        }

        private func index(_ event: NSEvent) -> Int {
            let y = convert(event.locationInWindow, from: nil).y
            return Int(floor(y / DS.Size.workspacePreviewLineHeight))
        }

        override func mouseDown(with event: NSEvent) {
            let first = index(event)
            anchor = first
            select?(first, first)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let anchor else { return }
            autoscroll(with: event)
            select?(anchor, index(event))
        }

        override func mouseUp(with event: NSEvent) {
            if let anchor { select?(anchor, index(event)) }
            anchor = nil
        }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.select = select }
}

/// The gutter owns the selection gesture. Text remains selectable for ordinary copying.
private struct LineNumberGutter: View {
    let number: Int?
    let select: (() -> Void)?

    var body: some View {
        let label = Text(number.map(String.init) ?? "")
            .font(DS.Typography.caption)
            .monospacedDigit()
            .foregroundStyle(select == nil ? DS.Color.contentTertiary : DS.Color.contentSecondary)
            .frame(width: DS.Size.workspacePreviewGutterWidth, height: DS.Size.workspacePreviewLineHeight,
                   alignment: .trailing)
            .contentShape(Rectangle())
        if let select, let number {
            label
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("选中第 \(number) 行")
                .accessibilityAction { select() }
                .help("单击或拖动行号以引用代码")
        } else {
            label
        }
    }
}

struct WorkspaceSourceReader: View {
    let lines: [String]
    @Binding var selection: WorkspaceLineSelection?
    @State private var query = ""
    @State private var hits: [WorkspaceFindHit] = []
    @State private var current = 0
    @FocusState private var searching: Bool

    private var hit: WorkspaceFindHit? { hits.indices.contains(current) ? hits[current] : nil }

    var body: some View {
        VStack(spacing: DS.Space.md) {
            findBar
            if lines.isEmpty {
                InspectorMessage("空文件")
            } else {
                ScrollViewReader { proxy in
                    GeometryReader { geometry in
                        ScrollView([.horizontal, .vertical]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(lines.indices, id: \.self) { index in
                                    sourceRow(index).id(index)
                                }
                            }
                            .frame(minWidth: geometry.size.width, alignment: .leading)
                            .overlay(alignment: .topLeading) {
                                WorkspaceGutterTracker { first, last in
                                    selection = .dragging(section: 0, start: first, end: last, count: lines.count) { $0 + 1 }
                                }
                                .frame(width: DS.Size.workspacePreviewGutterWidth)
                            }
                        }
                        .scrollEdgeEffectStyle(.soft, for: .all)
                    }
                    .onChange(of: hit) { _, next in
                        if let index = next?.index { proxy.scrollTo(index, anchor: .center) }
                    }
                }
            }
        }
        .task(id: query) {
            hits = []
            current = 0
            guard !query.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(100))
                let result = try await WorkspaceFindHit.find(query, in: lines)
                try Task.checkCancellation()
                hits = result
            } catch { return }
        }
    }

    private var findBar: some View {
        HStack(spacing: DS.Space.sm) {
            Text("\(lines.count) 行")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
            Spacer(minLength: 0)
            if !query.isEmpty {
                Text(hits.isEmpty ? "无匹配" : "\(current + 1) / \(hits.count)")
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            HStack(spacing: 0) {
                SearchField("查找文件内容", text: $query, shortcut: "⌘F", focus: $searching) { move(1) }
            }
            .frame(width: DS.Size.workspacePreviewFindWidth)
            IconButton("chevron.up", label: "上一个匹配") { move(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(hits.isEmpty)
            IconButton("chevron.down", label: "下一个匹配") { move(1) }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(hits.isEmpty)
        }
        .background {
            Button("") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func move(_ direction: Int) {
        guard !hits.isEmpty else { return }
        current = (current + direction + hits.count) % hits.count
    }

    private func sourceRow(_ index: Int) -> some View {
        let selected = selection?.contains(index + 1, section: 0) == true
        let active = hit?.index == index
        return HStack(spacing: DS.Space.lg) {
            LineNumberGutter(number: index + 1) {
                selection = .dragging(section: 0, start: index, end: index, count: lines.count) { $0 + 1 }
            }
            Text(Self.highlight(lines[index], match: active ? hit?.range : nil))
                .font(DS.Typography.code)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.trailing, DS.Space.md)
        .frame(maxWidth: .infinity, minHeight: DS.Size.workspacePreviewLineHeight,
               maxHeight: DS.Size.workspacePreviewLineHeight, alignment: .leading)
        .background {
            if selected { DS.Color.surfaceSelected }
            else if active { DS.Color.surfaceSunken }
        }
    }

    static func highlight(_ text: String, match: NSRange?) -> AttributedString {
        var result = AttributedString(text)
        func range(_ nsRange: NSRange) -> Range<AttributedString.Index>? {
            guard let native = Range(nsRange, in: text),
                  let lower = AttributedString.Index(native.lowerBound, within: result),
                  let upper = AttributedString.Index(native.upperBound, within: result) else { return nil }
            return lower..<upper
        }
        for token in WorkspaceSyntax.tokens(text) {
            guard let indices = range(token.range) else { continue }
            let color: Color = switch token.role {
            case .string: DS.Color.codeString
            case .comment: DS.Color.codeComment
            case .number: DS.Color.codeNumber
            case .keyword: DS.Color.codeKeyword
            }
            result[indices].foregroundColor = color
        }
        if let match, let indices = range(match) {
            result[indices].backgroundColor = DS.Color.accent
            result[indices].foregroundColor = DS.Color.contentOnAccent
        }
        return result
    }
}

/// An inner horizontal ScrollView gives LazyVStack an unbounded vertical viewport.
/// Keep one page on either side of the visible rows and reserve the rest at the exact
/// line height. The full-height AppKit gutter remains stable during scrolling and drags.
struct WorkspaceWindowedRows<Content: View>: View {
    let count: Int
    let viewport: CGSize
    @ViewBuilder let row: (Int) -> Content
    @State private var page = 0
    @State private var widest: CGFloat = 0

    var body: some View {
        let height = DS.Size.workspacePreviewLineHeight
        let perPage = max(1, Int(ceil(viewport.height / height)))
        let first = min(count, max(0, page - 1) * perPage)
        let end = min(count, (page + 2) * perPage)
        VStack(alignment: .leading, spacing: 0) {
            if first > 0 { Spacer(minLength: 0).frame(height: CGFloat(first) * height) }
            ForEach(first..<end, id: \.self) { index in
                row(index).frame(height: height)
            }
            if end < count { Spacer(minLength: 0).frame(height: CGFloat(count - end) * height) }
        }
        .frame(minWidth: max(viewport.width, widest), alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            if width > widest { widest = width }
        }
        .onGeometryChange(for: Int.self) { geometry in
            let top = geometry.frame(in: .scrollView(axis: .vertical)).minY
            return Int(max(0, -top) / (CGFloat(perPage) * height))
        } action: { page = $0 }
    }
}

struct WorkspaceDiffReader: View {
    let sections: [WorkspaceDiffSection]
    let split: Bool
    @Binding var selection: WorkspaceLineSelection?
    let jump: (String) -> Void
    @State private var aligned: [Int: [WorkspaceSplitRow]] = [:]

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.sm) {
                    ForEach(sections) { section in
                        if section.title != nil || section.badge != nil {
                            heading(section)
                        }
                        if section.lines.isEmpty {
                            InspectorMessage("无行级差异")
                        } else if split {
                            if let rows = aligned[section.id] {
                                let viewport = CGSize(width: max(0, geometry.size.width - DS.Space.xs) / 2,
                                                      height: geometry.size.height)
                                HStack(alignment: .top, spacing: DS.Space.xs) {
                                    pane(rows, section: section.id, after: false, viewport: viewport)
                                    pane(rows, section: section.id, after: true, viewport: viewport)
                                }
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        } else {
                            unified(section, viewport: geometry.size)
                        }
                    }
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
        .task(id: split) {
            guard split, aligned.isEmpty else { return }
            let result = await Self.prepare(sections)
            if !Task.isCancelled { aligned = result }
        }
    }

    nonisolated private static func prepare(_ sections: [WorkspaceDiffSection]) async -> [Int: [WorkspaceSplitRow]] {
        var result: [Int: [WorkspaceSplitRow]] = [:]
        for section in sections {
            guard !Task.isCancelled else { break }
            result[section.id] = WorkspaceSplitRow.align(section.lines)
        }
        return result
    }

    private func heading(_ section: WorkspaceDiffSection) -> some View {
        HStack(spacing: DS.Space.md) {
            if let title = section.title {
                Text(title).font(DS.Typography.controlSemibold).monospacedDigit()
            }
            if let badge = section.badge {
                ContextPill(badge.count > 32 ? String(badge.prefix(12)) + "…" + String(badge.suffix(19)) : badge)
                    .help(badge)
            }
            if let step = section.stepID {
                IconButton("scope", label: "定位本次编辑", size: .mini) { jump(step) }
            }
        }
        .padding(.vertical, DS.Space.xs)
    }

    private func unified(_ section: WorkspaceDiffSection, viewport: CGSize) -> some View {
        ScrollView(.horizontal) {
            WorkspaceWindowedRows(count: section.lines.count, viewport: viewport) { index in
                let line = section.lines[index]
                let selected = selection?.contains(line.newLineNumber, section: section.id) == true
                HStack(spacing: DS.Space.xs) {
                    LineNumberGutter(number: line.oldLineNumber, select: nil)
                    LineNumberGutter(number: line.newLineNumber) {
                        selection = .dragging(section: section.id, start: index, end: index,
                                              count: section.lines.count) { section.lines[$0].newLineNumber }
                    }
                    code(line)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { wash(line.kind, selected: selected) }
            }
            .overlay(alignment: .topLeading) {
                WorkspaceGutterTracker { first, last in
                    selection = .dragging(section: section.id, start: first, end: last,
                                          count: section.lines.count) { section.lines[$0].newLineNumber }
                }
                .frame(width: DS.Size.workspacePreviewGutterWidth)
                .padding(.leading, DS.Size.workspacePreviewGutterWidth + DS.Space.xs)
            }
        }
        .frame(width: viewport.width)
    }

    // Both columns share their vertical scroll view and fixed row metrics. Horizontal
    // scrolling is independent, so a long line cannot push the opposite pane offscreen.
    private func pane(_ rows: [WorkspaceSplitRow], section: Int, after: Bool, viewport: CGSize) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(after ? "改动后" : "改动前")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.horizontal, DS.Space.md)
            ScrollView(.horizontal) {
                WorkspaceWindowedRows(count: rows.count, viewport: viewport) { index in
                    let line = after ? rows[index].after : rows[index].before
                    let selected = after && selection?.contains(line?.newLineNumber, section: section) == true
                    HStack(spacing: DS.Space.xs) {
                        if after {
                            LineNumberGutter(number: line?.newLineNumber) {
                                selection = .dragging(section: section, start: index, end: index,
                                                     count: rows.count) { rows[$0].after?.newLineNumber }
                            }
                        } else {
                            LineNumberGutter(number: line?.oldLineNumber, select: nil)
                        }
                        if let line { code(line) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { wash(line?.kind, selected: selected) }
                }
                .overlay(alignment: .topLeading) {
                    if after {
                        WorkspaceGutterTracker { first, last in
                            selection = .dragging(section: section, start: first, end: last,
                                                  count: rows.count) { rows[$0].after?.newLineNumber }
                        }
                        .frame(width: DS.Size.workspacePreviewGutterWidth)
                    }
                }
            }
        }
        .frame(width: viewport.width)
    }

    private func code(_ line: UnifiedDiffBuilder.DiffLine) -> some View {
        HStack(spacing: DS.Space.xs) {
            Text(line.kind == .added ? "+" : (line.kind == .removed ? "−" : " "))
                .frame(width: DS.Size.diffGutterWidth)
                .foregroundStyle(line.kind == .added ? DS.Color.statusSuccess : DS.Color.statusDanger)
            Text(verbatim: line.text)
                .foregroundStyle(DS.Color.contentPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
        .font(DS.Typography.code)
        .padding(.trailing, DS.Space.md)
        .frame(height: DS.Size.workspacePreviewLineHeight)
    }

    @ViewBuilder private func wash(_ kind: UnifiedDiffBuilder.LineKind?, selected: Bool) -> some View {
        if selected { DS.Color.surfaceSelected }
        else if kind == .added { DS.Color.diffAddedBg }
        else if kind == .removed { DS.Color.diffRemovedBg }
        else if kind == nil { DS.Color.surfaceHover }
    }
}
