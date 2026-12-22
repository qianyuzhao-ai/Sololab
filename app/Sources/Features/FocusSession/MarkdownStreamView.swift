import SwiftUI

struct MarkdownStreamView: View {
    let text: String
    var isStreaming: Bool = false

    var body: some View {
        let blocks = MarkdownBlockParser.cachedBlocks(for: text, isStreaming: isStreaming)
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                MarkdownBlockContent(block: block, isFirst: index == 0,
                                     isLive: isStreaming && index == blocks.count - 1)
                    .equatable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlockContent: View, Equatable {
    let block: MarkdownBlock
    let isFirst: Bool
    let isLive: Bool

    @ViewBuilder
    var body: some View {
        switch block {
        case let .heading(level, title):
            headingView(level: level, title: title)
                .padding(.top, isFirst ? 0 : DS.Space.md)

        case let .paragraph(body):
            let formatted = MarkdownInlineFormatter.attributed(body)
            Group {
                if isLive {
                    LiveParagraph(text: formatted)
                } else {
                    Text(formatted)
                }
            }
                .font(DS.Typography.bodyReading)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

        case let .codeFence(language, code, isClosed):
            CodeBlockView(language: language, source: code, isClosed: isClosed)

        case let .list(items):
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    listItemView(item)
                }
            }

        case let .blockquote(quote):
            HStack(alignment: .top, spacing: DS.Space.lg) {
                Capsule()
                    .fill(DS.Color.borderSubtle)
                    .frame(width: DS.Size.guideLineWidth)
                Text(MarkdownInlineFormatter.attributed(quote))
                    .font(DS.Typography.bodyReading)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, DS.Space.xxs)

        case let .table(headers, alignments, rows):
            tableView(headers: headers, alignments: alignments, rows: rows)

        case .thematicBreak:
            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .padding(.vertical, DS.Space.xs)
        }
    }

    @ViewBuilder
    private func headingView(level: Int, title: String) -> some View {
        if level <= 2 {
            Text(MarkdownInlineFormatter.attributed(title))
                .font(DS.Typography.title)
                .tracking(DS.Typography.titleTracking)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.titleLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(MarkdownInlineFormatter.attributed(title))
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.controlLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func listItemView(_ item: MarkdownListItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
            if item.indentLevel > 0 {
                Spacer()
                    .frame(width: CGFloat(item.indentLevel) * DS.Space.xl)
            }
            if let checked = item.checkbox {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(DS.Typography.control)
                    .foregroundStyle(checked ? DS.Color.statusSuccess : DS.Color.contentTertiary)
            } else if let ordinal = item.ordinal {
                Text("\(ordinal).")
                    .font(DS.Typography.bodyReading)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentSecondary)
            } else {
                Text("•")
                    .font(DS.Typography.bodyReading)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            Text(MarkdownInlineFormatter.attributed(item.text))
                .font(DS.Typography.bodyReading)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tableView(
        headers: [String],
        alignments: [MarkdownTableAlignment],
        rows: [[String]]
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(headers.indices, id: \.self) { col in
                        let align = col < alignments.count ? alignments[col] : .leading
                        Text(MarkdownInlineFormatter.attributed(headers[col]))
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .textSelection(.enabled)
                            .padding(.horizontal, DS.Space.lg)
                            .padding(.vertical, DS.Space.md)
                            .frame(maxWidth: .infinity, alignment: frameAlignment(for: align))
                    }
                }
                .background(DS.Color.surfaceSunken)

                ForEach(rows.indices, id: \.self) { rowIdx in
                    Rectangle()
                        .fill(DS.Color.borderSubtle)
                        .frame(height: 0.5)
                        .gridCellUnsizedAxes(.horizontal)

                    GridRow {
                        ForEach(headers.indices, id: \.self) { col in
                            let align = col < alignments.count ? alignments[col] : .leading
                            let cell = col < rows[rowIdx].count ? rows[rowIdx][col] : ""
                            Text(MarkdownInlineFormatter.attributed(cell))
                                .font(DS.Typography.control)
                                .foregroundStyle(DS.Color.contentPrimary)
                                .textSelection(.enabled)
                                .padding(.horizontal, DS.Space.lg)
                                .padding(.vertical, DS.Space.md)
                                .frame(maxWidth: .infinity, alignment: frameAlignment(for: align))
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
            )
        }
    }

    private func frameAlignment(for tableAlignment: MarkdownTableAlignment) -> Alignment {
        switch tableAlignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

// Interpolate only the formatted tail. The ACP snapshot, Markdown parser and
// completed paragraphs never participate in display-frame updates.
private struct LiveParagraph: View {
    let text: AttributedString
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let count = text.characters.count
        RevealedText(text: text, count: count, animatableData: Double(count))
            .animation(reduced ? nil : DS.Motion.press, value: count)
    }
}

struct RevealedText: View, Animatable {
    let text: AttributedString
    let count: Int
    var animatableData: Double

    // Bound the backlog after a burst. Slice by grapheme, preserving links and emoji.
    var visibleText: AttributedString {
        let pending = min(count, 48, max(0, count - Int(animatableData.rounded())))
        guard pending > 0 else { return text }
        let end = text.characters.index(text.endIndex, offsetBy: -pending)
        return AttributedString(text[..<end])
    }

    var body: some View { Text(visibleText) }
}
