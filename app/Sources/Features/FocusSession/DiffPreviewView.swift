import AppKit
import SololabCore
import SwiftUI

/// Measures intrinsic content height and enables vertical scrolling only when exceeding `maxHeight`,
/// keeping short outputs compact and free of nested scroll traps while capping tall outputs.
struct BoundedScrollArea<Content: View>: View {
    var maxHeight: CGFloat = DS.Size.toolDetailMaxHeight
    var allowsHorizontalScroll: Bool = true
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    private var exceedsMaxHeight: Bool {
        contentHeight > maxHeight
    }

    var body: some View {
        Group {
            if exceedsMaxHeight {
                ScrollView(allowsHorizontalScroll ? [.vertical, .horizontal] : [.vertical], showsIndicators: true) {
                    measuredContent
                }
                .frame(height: maxHeight)
            } else if allowsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    measuredContent
                }
            } else {
                measuredContent
            }
        }
    }

    private var measuredContent: some View {
        content()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                if abs(contentHeight - newHeight) > 0.5 {
                    contentHeight = newHeight
                }
            }
    }
}

struct DiffPreviewView: View {
    let diffs: [FileDiff]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            ForEach(Array(diffs.enumerated()), id: \.offset) { _, diff in
                SingleFileDiffCard(diff: diff)
            }
        }
    }
}

private struct SingleFileDiffCard: View {
    let diff: FileDiff
    @State private var showAllLines = false
    @State private var copied = false

    private let safetyLineLimit = 300

    private var stats: (added: Int, removed: Int) {
        UnifiedDiffBuilder.lineStats(oldText: diff.oldText, newText: diff.newText)
    }

    private var allLines: [UnifiedDiffBuilder.DiffLine] {
        UnifiedDiffBuilder.buildLines(oldText: diff.oldText, newText: diff.newText, contextRadius: 3)
    }

    private var displayPath: String {
        let components = diff.path.split(separator: "/").suffix(3)
        return components.isEmpty ? diff.path : components.joined(separator: "/")
    }

    private var badgeText: String? {
        if diff.oldText == nil {
            return "无前序快照"
        }
        if diff.oldText == "" && !diff.newText.isEmpty {
            return "新建"
        }
        if diff.newText.isEmpty && (diff.oldText?.isEmpty == false) {
            return "清空"
        }
        return nil
    }

    var body: some View {
        let lines = allLines
        let visibleLines = showAllLines ? lines : Array(lines.prefix(safetyLineLimit))

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: "doc.badge.gearshape")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)

                Text(displayPath)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(diff.path)

                if let badgeText {
                    Text(badgeText)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                Spacer(minLength: DS.Space.sm)

                if diff.oldText != nil {
                    DiffStatLabel(added: stats.added, removed: stats.removed)
                }

                IconButton(copied ? "checkmark" : "doc.on.doc", label: "复制变更后内容") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diff.newText, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.45)

            if lines.isEmpty {
                Text(diff.oldText == nil ? "当前文件为空，无法对比" : "文件内容无行级差异")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .padding(DS.Space.md)
            } else {
                BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(visibleLines) { line in
                            diffLineRow(line)
                        }
                    }
                    .padding(.vertical, DS.Space.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !showAllLines && lines.count > safetyLineLimit {
                    Button {
                        showAllLines = true
                    } label: {
                        Text("加载其余 \(lines.count - safetyLineLimit) 行差异")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .padding(.horizontal, DS.Space.md)
                            .padding(.vertical, DS.Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    private func diffLineRow(_ line: UnifiedDiffBuilder.DiffLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
            Text(line.newLineNumber.map(String.init) ?? line.oldLineNumber.map(String.init) ?? "")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentTertiary)
                .frame(width: DS.Size.controlSm, alignment: .trailing)

            Text(gutterPrefix(for: line))
                .font(DS.Typography.code)
                .foregroundStyle(gutterColor(for: line.kind))
                .frame(width: DS.Size.diffGutterWidth, alignment: .center)

            Text(line.text.isEmpty ? " " : line.text)
                .font(DS.Typography.code)
                .foregroundStyle(line.text == "⋯" ? DS.Color.contentTertiary : DS.Color.contentPrimary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground(for: line.kind))
    }

    private func gutterPrefix(for line: UnifiedDiffBuilder.DiffLine) -> String {
        switch line.kind {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        }
    }

    private func gutterColor(for kind: UnifiedDiffBuilder.LineKind) -> Color {
        switch kind {
        case .added: DS.Color.statusSuccess
        case .removed: DS.Color.statusDanger
        case .context: DS.Color.contentTertiary
        }
    }

    private func rowBackground(for kind: UnifiedDiffBuilder.LineKind) -> Color {
        switch kind {
        case .added: DS.Color.diffAddedBg
        case .removed: DS.Color.diffRemovedBg
        case .context: Color.clear
        }
    }
}

struct DiffStatLabel: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            if added > 0 || removed == 0 {
                Text("+\(added)")
                    .font(DS.Typography.captionMedium)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(DS.Color.statusSuccess)
            }
            if removed > 0 {
                Text("−\(removed)")
                    .font(DS.Typography.captionMedium)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(DS.Color.statusDanger)
            }
        }
    }
}

struct TerminalOutputView: View {
    let output: String
    @State private var showAll = false
    @State private var copied = false

    private let safetyCollapsedLines = 300

    var body: some View {
        let trimmed = output.trimmingCharacters(in: .newlines)
        let isUnavailable = trimmed == "输出不可用"
        let lines = trimmed.components(separatedBy: "\n")
        let truncated = !showAll && lines.count > safetyCollapsedLines
        let displayed = truncated ? lines.suffix(safetyCollapsedLines).joined(separator: "\n") : trimmed

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "terminal")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                Text("终端输出")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                Spacer()
                if !isUnavailable && !trimmed.isEmpty {
                    IconButton(copied ? "checkmark" : "doc.on.doc", label: "复制终端输出") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(trimmed, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
            }
            .padding(.horizontal, DS.Space.md)
            .padding(.top, DS.Space.xs)

            if truncated {
                Button {
                    showAll = true
                } label: {
                    Text("已折叠前 \(lines.count - safetyCollapsedLines) 行，点击加载全部 \(lines.count) 行")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(.horizontal, DS.Space.md)
                }
                .buttonStyle(.plain)
            }

            BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                Text(displayed.isEmpty ? "（无输出）" : displayed)
                    .font(DS.Typography.code)
                    .foregroundStyle(isUnavailable ? DS.Color.contentTertiary : DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(.horizontal, DS.Space.md)
                    .padding(.bottom, DS.Space.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }
}
