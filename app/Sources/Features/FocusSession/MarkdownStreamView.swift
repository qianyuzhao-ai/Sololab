import SwiftUI

struct MarkdownStreamView: View {
    @Environment(\.markdownWorkspaceRoot) private var workspaceRoot
    @Environment(\.openWorkspaceFile) private var openWorkspaceFile
    let text: String
    var isStreaming: Bool = false

    var body: some View {
        let blocks = MarkdownBlockParser.cachedBlocks(for: text, isStreaming: isStreaming)
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                MarkdownBlockContent(
                    block: block,
                    isFirst: index == 0,
                    isLive: isStreaming && index == blocks.count - 1,
                    workspaceRoot: workspaceRoot
                )
                .equatable()
                .id("md-block-\(index)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme?.lowercased() == "file" {
                guard let safe = WorkspaceFileLink.resolve(url: url, workspaceRoot: workspaceRoot) else {
                    return .discarded
                }
                if let openWorkspaceFile {
                    openWorkspaceFile(safe)
                } else {
                    safe.openInDefaultEditor()
                }
                return .handled
            }
            return .systemAction
        })
    }
}

private struct MarkdownBlockContent: View, Equatable {
    let block: MarkdownBlock
    let isFirst: Bool
    let isLive: Bool
    let workspaceRoot: String?

    @ViewBuilder
    var body: some View {
        switch block {
        case let .heading(level, title):
            headingView(level: level, title: title)
                .padding(.top, isFirst ? 0 : DS.Space.md)

        case let .paragraph(body):
            let formatted = MarkdownInlineFormatter.attributed(body, workspaceRoot: workspaceRoot)
            withWorkspaceFileMenu(links: formatted.fileLinks) {
                Group {
                    if isLive {
                        LiveParagraph(text: formatted.attributed)
                    } else {
                        Text(formatted.attributed)
                    }
                }
                .font(DS.Typography.bodyReading)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }

        case let .codeFence(language, code, isClosed):
            CodeBlockView(language: language, source: code, isClosed: isClosed)

        case let .carousel(slides, isClosed):
            MarkdownCarouselBlockView(slides: slides, isClosed: isClosed)

        case let .list(items):
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    listItemView(item)
                }
            }

        case let .blockquote(quote):
            let formatted = MarkdownInlineFormatter.attributed(quote, workspaceRoot: workspaceRoot)
            withWorkspaceFileMenu(links: formatted.fileLinks) {
                HStack(alignment: .top, spacing: DS.Space.lg) {
                    Capsule()
                        .fill(DS.Color.borderSubtle)
                        .frame(width: DS.Size.guideLineWidth)
                    Text(formatted.attributed)
                        .font(DS.Typography.bodyReading)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, DS.Space.xxs)
            }

        case let .alert(kind, alertBody):
            MarkdownAlertBlockView(kind: kind, content: alertBody, isLive: isLive)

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
    private func withWorkspaceFileMenu<Content: View>(
        links: [WorkspaceFileLink],
        @ViewBuilder content: () -> Content
    ) -> some View {
        if links.isEmpty {
            content()
        } else {
            content()
                .contextMenu {
                    ForEach(links) { link in
                        Button("在默认编辑器中打开 \(link.pillLabel)") {
                            link.openInDefaultEditor()
                        }
                        Button("在访达中显示 \(link.fileName)") {
                            link.revealInFinder()
                        }
                        Button("复制 \(link.copyableReference)") {
                            link.copyRelativeReference()
                        }
                        if link.id != links.last?.id {
                            Divider()
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private func headingView(level: Int, title: String) -> some View {
        let formatted = MarkdownInlineFormatter.attributed(title, workspaceRoot: workspaceRoot)
        withWorkspaceFileMenu(links: formatted.fileLinks) {
            if level <= 2 {
                Text(formatted.attributed)
                    .font(DS.Typography.title)
                    .tracking(DS.Typography.titleTracking)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.titleLineSpacing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(formatted.attributed)
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.controlLineSpacing)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct ParsedReviewFinding {
        let priority: String
        let bodyText: String
        let locationLink: WorkspaceFileLink?
    }

    private func parseReviewFinding(_ rawText: String) -> ParsedReviewFinding? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in ["P0", "P1", "P2", "P3"] {
            let bracketed = "[\(tag)]"
            let boldBracketed = "**[\(tag)]**"
            let rest: String? = {
                if trimmed.hasPrefix(bracketed) {
                    return String(trimmed.dropFirst(bracketed.count)).trimmingCharacters(in: .whitespaces)
                }
                if trimmed.hasPrefix(boldBracketed) {
                    return String(trimmed.dropFirst(boldBracketed.count)).trimmingCharacters(in: .whitespaces)
                }
                return nil
            }()
            guard var body = rest, !body.isEmpty else { continue }
            var resolvedLink: WorkspaceFileLink? = nil
            for sep in [" — ", " -- ", " - "] {
                if let range = body.range(of: sep, options: .backwards) {
                    let candidate = String(body[range.upperBound...])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "` ").union(.whitespacesAndNewlines))
                    if let link = WorkspaceFileLink.resolveLocation(candidate, workspaceRoot: workspaceRoot) {
                        resolvedLink = link
                        body = String(body[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                        break
                    }
                }
            }
            return ParsedReviewFinding(priority: tag, bodyText: body, locationLink: resolvedLink)
        }
        return nil
    }

    private func priorityColor(_ priority: String) -> Color {
        switch priority {
        case "P0", "P1": DS.Color.statusDanger
        case "P2": DS.Color.statusWarning
        default: DS.Color.contentSecondary
        }
    }

    @ViewBuilder
    private func listItemView(_ item: MarkdownListItem) -> some View {
        if item.indentLevel == 0, item.checkbox == nil, let finding = parseReviewFinding(item.text) {
            let formatted = MarkdownInlineFormatter.attributed(finding.bodyText, workspaceRoot: workspaceRoot)
            let menuLinks = finding.locationLink.map { [$0] + formatted.fileLinks } ?? formatted.fileLinks
            withWorkspaceFileMenu(links: menuLinks) {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                        Text(finding.priority)
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(priorityColor(finding.priority))
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.vertical, DS.Space.xxs)
                            .background(
                                DS.Color.surfaceCanvas,
                                in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                            )

                        Text(formatted.attributed)
                            .font(DS.Typography.bodyReading)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let link = finding.locationLink {
                        HStack(spacing: DS.Space.sm) {
                            Button {
                                link.openInDefaultEditor()
                            } label: {
                                ContextPill(link.copyableReference, systemImage: "doc.text")
                            }
                            .buttonStyle(.plain)
                            .help("点击在默认编辑器中打开（按住 Option 在访达中显示）")

                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
            }
        } else {
            let formatted = MarkdownInlineFormatter.attributed(item.text, workspaceRoot: workspaceRoot)
            withWorkspaceFileMenu(links: formatted.fileLinks) {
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

                    Text(formatted.attributed)
                        .font(DS.Typography.bodyReading)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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
                        Text(MarkdownInlineFormatter.attributed(headers[col], workspaceRoot: workspaceRoot).attributed)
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
                            let formatted = MarkdownInlineFormatter.attributed(cell, workspaceRoot: workspaceRoot)
                            withWorkspaceFileMenu(links: formatted.fileLinks) {
                                Text(formatted.attributed)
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

private struct MarkdownAlertBlockView: View {
    let kind: MarkdownAlertKind
    let content: String
    let isLive: Bool

    private var indicatorColor: Color {
        switch kind {
        case .note, .important:
            DS.Color.accent
        case .tip:
            DS.Color.statusSuccess
        case .warning:
            DS.Color.statusWarning
        case .caution:
            DS.Color.statusDanger
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: kind.symbolName)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(indicatorColor)
                    .accessibilityHidden(true)

                Text(kind.localizedTitle)
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
            }

            if !content.isEmpty {
                MarkdownStreamView(text: content, isStreaming: isLive)
            }
        }
        .padding(.leading, DS.Space.xl)
        .padding(.trailing, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(alignment: .leading) {
            Capsule()
                .fill(indicatorColor)
                .frame(width: DS.Size.guideLineWidth)
                .padding(.vertical, DS.Space.md)
                .padding(.leading, DS.Space.sm)
        }
    }
}

private struct MarkdownCarouselBlockView: View {
    let slides: [String]
    let isClosed: Bool
    @State private var currentSlide = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedIndex: Int {
        guard !slides.isEmpty else { return 0 }
        return min(max(0, currentSlide), slides.count - 1)
    }

    var body: some View {
        let total = max(1, slides.count)
        let activeText = slides.isEmpty ? "" : slides[clampedIndex]

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "square.stack")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .accessibilityHidden(true)

                Text("多页视图")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                if !isClosed {
                    Text("生成中…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }

                Spacer(minLength: DS.Space.sm)

                if total > 1 {
                    IconButton("chevron.left", label: "上一页") {
                        withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduceMotion)) {
                            currentSlide = max(0, clampedIndex - 1)
                        }
                    }
                    .disabled(clampedIndex == 0)
                }

                Text("\(clampedIndex + 1) / \(total)")
                    .font(DS.Typography.captionMedium.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)

                if total > 1 {
                    IconButton("chevron.right", label: "下一页") {
                        withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduceMotion)) {
                            currentSlide = min(total - 1, clampedIndex + 1)
                        }
                    }
                    .disabled(clampedIndex + 1 >= total)
                }
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.45)

            VStack(alignment: .leading, spacing: DS.Space.md) {
                if activeText.isEmpty && !isClosed {
                    Text(" ")
                        .font(DS.Typography.bodyReading)
                } else {
                    MarkdownStreamView(
                        text: activeText,
                        isStreaming: !isClosed && clampedIndex == slides.count - 1
                    )
                }
            }
            .padding(DS.Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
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
