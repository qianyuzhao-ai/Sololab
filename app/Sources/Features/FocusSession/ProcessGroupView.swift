import AppKit
import SololabCore
import SwiftUI

struct ProcessGroupView: View {
    @Environment(TranscriptNavigation.self) private var navigation: TranscriptNavigation?
    let group: ProcessGroup
    var cancelSubagent: ((String) -> Void)? = nil
    @State private var isExpanded = false
    @State private var headerHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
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
        .onChange(of: navigation?.request) { _, jump in
            guard case let .tool(id) = jump?.anchor, group.steps.contains(where: { $0.id == id }) else { return }
            isExpanded = true
        }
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
        } else if group.hasInterruption {
            Image(systemName: "stop.circle")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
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
            ToolTimelineRowView(item: item, cancelSubagent: cancelSubagent)
                .id(TranscriptAnchor.tool(step.id))
                .background {
                    if navigation?.revealed?.anchor == .tool(step.id) {
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .fill(DS.Color.surfaceSelected)
                    }
                }
                .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion), value: navigation?.revealed)
                .onChange(of: navigation?.request, initial: true) { _, _ in
                    navigation?.mounted(step.id)
                }
        case let .decisionRecord(_, receipt):
            DecisionRecordRowView(receipt: receipt)
        }
    }
}

struct ThoughtRowView: View {
    let text: String
    var isLive: Bool = false
    @State private var isExpanded = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                        isExpanded.toggle()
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
    var cancelSubagent: ((String) -> Void)? = nil
    @State private var detailExpanded = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool {
        item.hasExpandableContent && detailExpanded
    }

    private var supplementaryFileName: String? {
        guard let name = item.primaryFileName, !item.title.contains(name) else { return nil }
        return name
    }

    private var subagentCurrentStepHint: String? {
        guard let step = item.subagent?.currentStep?.trimmingCharacters(in: .whitespacesAndNewlines),
              !step.isEmpty else {
            return nil
        }
        return step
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
        let canCancelChild = item.subagent?.canCancel == true && cancelSubagent != nil
        let mainLabel = HStack(spacing: DS.Space.sm) {
            leadingIcon
                .frame(width: DS.Size.iconLg, alignment: .center)

            Text(item.subagentInfo?.displayTitle ?? item.title)
                .font(DS.Typography.control)
                .foregroundStyle(item.status == .failed ? DS.Color.contentPrimary : DS.Color.contentSecondary)
                .lineLimit(1)

            if let stepHint = subagentCurrentStepHint, !isExpanded {
                Text(stepHint)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let file = supplementaryFileName {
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
            } else if item.status == .interrupted {
                Text(item.subagent != nil ? "已取消" : "已中断")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            if item.hasExpandableContent {
                Image(systemName: "chevron.right")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
        }
        .contentShape(Rectangle())

        HStack(spacing: DS.Space.xs) {
            if item.hasExpandableContent {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        detailExpanded.toggle()
                    }
                } label: {
                    mainLabel
                }
                .buttonStyle(.plain)
            } else {
                mainLabel
            }

            if canCancelChild, let childID = item.subagent?.sessionId {
                IconButton("stop.circle", label: "取消该子任务") {
                    cancelSubagent?(childID)
                }
                .help("仅取消此子 Agent，不中断主会话")
            }
        }
        .padding(.horizontal, DS.Space.sm)
        .frame(height: DS.Size.controlSm)
        .background(
            hovered && (item.hasExpandableContent || canCancelChild) ? DS.Color.surfaceHover : Color.clear,
            in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
        )
        .onHover { hovered = $0 }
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
        let diffPaths = Set(item.diffs.map(\.path))
        let distinctLocations = item.locations.filter { !diffPaths.contains($0) }
        let searchSources = item.webSearchSources
        let rawText = item.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrimaryOutput = !item.diffs.isEmpty
            || !(item.terminalOutput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !item.media.isEmpty
            || !searchSources.isEmpty
            || item.subagent != nil
            || !rawText.isEmpty

        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if let subagent = item.subagent {
                SubagentActivityDetailView(subagent: subagent)
            }

            if !distinctLocations.isEmpty {
                ToolLocationsBar(locations: distinctLocations)
            }

            if !searchSources.isEmpty {
                WebSearchSourcesSection(sources: searchSources)
            }

            if let inputJSON = item.rawInputJSON, !inputJSON.isEmpty {
                JSONTreeSectionView(
                    title: "参数",
                    rawText: inputJSON,
                    defaultExpanded: !hasPrimaryOutput
                )
            }

            if !item.diffs.isEmpty {
                DiffPreviewView(diffs: item.diffs)
            }

            if let term = item.terminalOutput, !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                TerminalOutputView(output: term)
            }

            if !item.media.isEmpty {
                ForEach(Array(item.media.enumerated()), id: \.offset) { _, mediaPayload in
                    MediaBlockView(payload: mediaPayload)
                }
            }

            if item.subagent == nil, !rawText.isEmpty {
                RawToolDetailPanel(text: rawText)
            } else if item.subagent == nil, let outputJSON = item.rawOutputJSON, !outputJSON.isEmpty,
                      item.diffs.isEmpty, item.terminalOutput == nil, item.media.isEmpty {
                JSONTreeSectionView(
                    title: "结果",
                    rawText: outputJSON,
                    defaultExpanded: true
                )
            }
        }
    }
}

private struct SubagentActivityDetailView: View {
    let subagent: SubagentSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            if !subagent.recentSteps.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text("子任务执行步骤")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)

                    ForEach(Array(subagent.recentSteps.enumerated()), id: \.offset) { idx, step in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                            let isLatest = idx == subagent.recentSteps.count - 1
                                && (subagent.status == .pending || subagent.status == .inProgress)
                            Image(systemName: isLatest ? "arrowtriangle.right.fill" : "checkmark")
                                .font(DS.Typography.caption)
                                .foregroundStyle(isLatest ? DS.Color.accent : DS.Color.contentTertiary)
                                .frame(width: DS.Size.iconMd)

                            Text(step)
                                .font(DS.Typography.control)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
            }

            if let summary = subagent.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty {
                RawToolDetailPanel(text: summary)
            }
        }
    }
}

private struct WebSearchSourcesSection: View {
    let sources: [ToolItem.WebSearchSource]
    @State private var isExpanded = true
    @State private var copiedURL: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: "chevron.right")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))

                    Text("检索来源（\(sources.count)）")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)

                    Spacer(minLength: DS.Space.sm)
                }
                .padding(.horizontal, DS.Space.md)
                .frame(height: DS.Size.controlSm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Rectangle()
                    .fill(DS.Color.borderSubtle)
                    .frame(height: 0.5)
                    .opacity(0.45)

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    ForEach(sources) { source in
                        HStack(spacing: DS.Space.sm) {
                            Image(systemName: "globe")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentTertiary)

                            VStack(alignment: .leading, spacing: 0) {
                                Text(source.title)
                                    .font(DS.Typography.controlMedium)
                                    .foregroundStyle(DS.Color.contentPrimary)
                                    .lineLimit(1)
                                Text(source.url.absoluteString)
                                    .font(DS.Typography.code)
                                    .foregroundStyle(DS.Color.contentTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: DS.Space.sm)

                            IconButton("arrow.up.right.square", label: "在浏览器中打开来源") {
                                NSWorkspace.shared.open(source.url)
                            }
                            .help("在浏览器中打开 \(source.url.host ?? "")")

                            let key = source.url.absoluteString
                            IconButton(copiedURL == key ? "checkmark" : "doc.on.doc", label: "复制来源链接") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(key, forType: .string)
                                copiedURL = key
                                Task {
                                    try? await Task.sleep(for: .seconds(2))
                                    if copiedURL == key { copiedURL = nil }
                                }
                            }
                        }
                        .padding(.horizontal, DS.Space.md)
                        .padding(.vertical, DS.Space.xs)
                    }
                }
                .padding(.vertical, DS.Space.xxs)
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }
}

private struct RawToolDetailPanel: View {
    let text: String
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        SegmentedPlainOutputView(text: text)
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
