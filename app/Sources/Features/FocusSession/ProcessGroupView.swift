import AppKit
import SololabCore
import SwiftUI

struct ProcessGroupView: View {
    let group: ProcessGroup
    @State private var manualExpanded: Bool?
    @State private var headerHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool {
        manualExpanded ?? !group.shouldAutoCollapse
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    manualExpanded = !isExpanded
                }
            } label: {
                HStack(spacing: DS.Space.md) {
                    statusIcon
                        .frame(width: DS.Size.iconLg, alignment: .center)

                    Text(group.summaryTitle)
                        .font(DS.Typography.control)
                        .foregroundStyle(group.hasFailure ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                        .lineLimit(1)

                    if let stats = group.aggregateDiffStats {
                        DiffStatLabel(added: stats.added, removed: stats.removed)
                    }

                    Image(systemName: "chevron.right")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))

                    Spacer(minLength: DS.Space.sm)
                }
                .padding(.horizontal, DS.Space.md)
                .frame(height: DS.Size.controlSm)
                .background(
                    headerHovered ? DS.Color.surfaceHover : Color.clear,
                    in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { headerHovered = $0 }
            .accessibilityLabel(group.summaryTitle)
            .accessibilityValue(isExpanded ? "已展开" : "已收起")

            if isExpanded {
                HStack(alignment: .top, spacing: DS.Space.lg) {
                    Capsule()
                        .fill(DS.Color.borderSubtle)
                        .frame(width: DS.Size.guideLineWidth)
                        .padding(.leading, DS.Space.lg)
                        .padding(.vertical, DS.Space.xxs)

                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        ForEach(group.steps) { step in
                            stepRow(step)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
        }
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion), value: group.shouldAutoCollapse)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if group.isLiveFrontier {
            ProgressView()
                .controlSize(.mini)
        } else if group.hasFailure {
            Image(systemName: "exclamationmark.circle.fill")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.statusDanger)
        } else if group.toolCount == 0 {
            Image(systemName: "text.line.first.and.arrowtriangle.forward")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
        } else {
            Image(systemName: "checkmark.circle")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentTertiary)
        }
    }

    @ViewBuilder
    private func stepRow(_ step: ProcessStep) -> some View {
        switch step {
        case let .thought(_, text):
            let isTrailingLive = group.isLiveFrontier && step.id == group.steps.last?.id
            ThoughtRowView(text: text, isLive: isTrailingLive)
        case let .tool(_, item):
            ToolTimelineRowView(item: item)
        case let .decisionRecord(_, receipt):
            DecisionRecordRowView(receipt: receipt)
        }
    }
}

struct ThoughtRowView: View {
    let text: String
    var isLive: Bool = false
    @State private var manualExpanded: Bool?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool {
        manualExpanded ?? isLive
    }

    private var previewLine: String {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.last ?? ""
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        manualExpanded = !isExpanded
                    }
                } label: {
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "text.quote")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .frame(width: DS.Size.iconLg)

                        Text(isLive ? "正在思考" : "思考过程")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)

                        if !isExpanded && !previewLine.isEmpty {
                            Text(previewLine)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: DS.Space.sm)

                        Image(systemName: "chevron.right")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .frame(height: DS.Size.controlSm)
                    .background(
                        hovered ? DS.Color.surfaceHover : Color.clear,
                        in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }

                if isExpanded {
                    HStack(alignment: .top, spacing: DS.Space.md) {
                        Capsule()
                            .fill(DS.Color.borderSubtle)
                            .frame(width: DS.Size.guideLineWidth)
                            .padding(.leading, DS.Space.md)

                        BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: false) {
                            Text(trimmed)
                                .font(DS.Typography.control)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .lineSpacing(DS.Typography.controlLineSpacing)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.bottom, DS.Space.xs)
                }
            }
        }
    }
}

struct ToolTimelineRowView: View {
    let item: ToolItem
    @State private var manualExpanded: Bool?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool {
        guard item.hasExpandableContent else { return false }
        return manualExpanded ?? (item.status == .failed)
    }

    private var supplementaryFileName: String? {
        guard let name = item.primaryFileName, !item.title.contains(name) else { return nil }
        return name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            rowHeader
            if isExpanded {
                expandedDetail
                    .padding(.leading, DS.Space.xl)
                    .padding(.vertical, DS.Space.xxs)
            }
        }
    }

    @ViewBuilder
    private var rowHeader: some View {
        let content = HStack(spacing: DS.Space.sm) {
            leadingIcon
                .frame(width: DS.Size.iconLg, alignment: .center)

            Text(item.title)
                .font(DS.Typography.control)
                .foregroundStyle(item.status == .failed ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                .lineLimit(1)

            if let file = supplementaryFileName {
                Text(file)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: DS.Space.sm)

            if let stats = item.diffStats {
                DiffStatLabel(added: stats.added, removed: stats.removed)
            }

            if item.status == .failed {
                Text("失败")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.statusDanger)
            }

            if item.hasExpandableContent {
                Image(systemName: "chevron.right")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: DS.Size.controlSm)
        .background(
            hovered && item.hasExpandableContent ? DS.Color.surfaceHover : Color.clear,
            in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
        )
        .contentShape(Rectangle())

        if item.hasExpandableContent {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    manualExpanded = !isExpanded
                }
            } label: {
                content
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
        } else {
            content
        }
    }

    @ViewBuilder
    private var leadingIcon: some View {
        if item.isRunning {
            ProgressView()
                .controlSize(.mini)
        } else if item.status == .failed {
            Image(systemName: "exclamationmark.circle.fill")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.statusDanger)
        } else {
            Image(systemName: item.symbolName)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
        }
    }

    @ViewBuilder
    private var expandedDetail: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if !item.diffs.isEmpty {
                DiffPreviewView(diffs: item.diffs)
            }

            if let term = item.terminalOutput, !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                TerminalOutputView(output: term)
            }

            if item.diffs.isEmpty && item.terminalOutput == nil {
                let raw = item.detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    RawToolDetailPanel(text: raw)
                } else if !item.locations.isEmpty {
                    BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            ForEach(item.locations, id: \.self) { loc in
                                Text(loc)
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(DS.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
                }
            }
        }
    }
}

private struct RawToolDetailPanel: View {
    let text: String
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
            Text(text)
                .font(DS.Typography.code)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineSpacing(DS.Typography.codeLineSpacing)
                .textSelection(.enabled)
                .padding(.leading, DS.Space.md)
                .padding(.trailing, DS.Space.xxxl)
                .padding(.vertical, DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
                IconButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "已复制内容" : "复制内容") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
            }
            .padding(DS.Space.xs)
            .opacity(hovered || copied ? 1 : 0)
        }
        .onHover { hovered = $0 }
    }
}

struct PlanBlockView: View {
    let snapshot: PlanSnapshot
    @State private var markdownExpanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "checklist")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Text("执行计划")
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)

                Spacer()

                if !snapshot.entries.isEmpty {
                    Text("\(snapshot.completedCount)/\(snapshot.entries.count)")
                        .font(DS.Typography.captionMedium)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                if snapshot.markdown != nil && snapshot.entries.isEmpty {
                    IconButton(markdownExpanded ? "chevron.up" : "chevron.down", label: markdownExpanded ? "收起计划" : "展开计划") {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            markdownExpanded.toggle()
                        }
                    }
                }
            }

            if !snapshot.entries.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    ForEach(Array(snapshot.entries.enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                            planStatusIcon(entry.status)
                                .frame(width: DS.Size.iconMd)

                            Text(entry.content)
                                .font(DS.Typography.control)
                                .foregroundStyle(entry.status == .completed ? DS.Color.contentSecondary : DS.Color.contentPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if let markdown = snapshot.markdown, !markdown.isEmpty, (markdownExpanded || !snapshot.entries.isEmpty) {
                MarkdownStreamView(text: markdown, isStreaming: false)
            }
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }

    @ViewBuilder
    private func planStatusIcon(_ status: PlanStatus) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.statusSuccess)
        case .inProgress:
            Image(systemName: "circle.inset.filled")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.accent)
        case .pending, .unknown:
            Image(systemName: "circle")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentTertiary)
        }
    }
}
