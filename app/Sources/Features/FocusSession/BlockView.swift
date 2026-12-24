import AppKit
import SwiftUI

struct UserAvatarView: View {
    var settings: AppSettings?

    private var preset: UserAvatarPreset {
        settings?.userAvatarPreset ?? .person
    }

    private var avatarBackground: Color {
        settings?.resolvedUserAvatarBackground ?? AppSettings.systemAccentAvatarBackground
    }

    var body: some View {
        Group {
            if preset == .customImage, let nsImage = settings?.cachedCustomAvatarImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
                    .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(avatarBackground)
                    Image(systemName: preset.symbolName)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                }
                .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
            }
        }
        .overlay(
            Circle()
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
        .accessibilityLabel("用户头像")
    }
}

struct PromptBlockView: View {
    @Environment(AppSettings.self) private var appSettings: AppSettings?
    let text: String
    let files: [String]
    let localPaths: [String]
    var onRewindAndEdit: (() -> Void)? = nil
    var onForkFromTurn: (() -> Void)? = nil
    @State private var hovered = false
    @State private var copied = false
    @State private var confirmingRewind = false
    @State private var columnWidth: CGFloat = DS.Size.readingMaxWidth - DS.Space.xxxl * 2

    private var maxClusterWidth: CGFloat {
        max(DS.Size.sidebarMinWidth, floor(columnWidth * 0.8))
    }

    private var bubbleBackground: Color {
        appSettings?.resolvedUserMessageBackground ?? AppSettings.systemAccentBubbleBackground
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 0)

            HStack(alignment: .top, spacing: DS.Space.md) {
                bubbleBody
                UserAvatarView(settings: appSettings)
            }
            .frame(maxWidth: maxClusterWidth, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(columnWidth - newWidth) > 0.5 {
                columnWidth = newWidth
            }
        }
    }

    private var bubbleBody: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if !localPaths.isEmpty {
                AttachmentPreviewStrip(files: localPaths)
                    .padding(.trailing, text.isEmpty ? 0 : DS.Space.xxl)
            } else if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(files.indices, id: \.self) { index in
                            let attachment = ComposerAttachment(files[index])
                            ContextPill(attachment.label, systemImage: attachment.symbol)
                                .help(files[index])
                        }
                    }
                }
            }

            if !text.isEmpty {
                Text(text)
                    .font(DS.Typography.bodyReading)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, DS.Space.xxl)
            }
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.lg)
        .background(bubbleBackground, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(alignment: .topTrailing) {
            let hasActions = !text.isEmpty || onRewindAndEdit != nil || onForkFromTurn != nil
            HStack(spacing: 0) {
                if onRewindAndEdit != nil {
                    IconButton("arrow.uturn.backward", label: "从此轮重新编辑") {
                        confirmingRewind = true
                    }
                    .help("从此轮重新编辑")
                }
                if let onForkFromTurn {
                    IconButton("arrow.triangle.branch", label: "从此处分叉新会话") {
                        onForkFromTurn()
                    }
                    .help("从此处分叉新会话")
                }
                if !text.isEmpty {
                    IconButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "已复制提问" : "复制提问") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
            }
            .padding(DS.Space.xs)
            .opacity(hasActions && (hovered || copied) ? 1 : 0)
            .allowsHitTesting(hasActions && (hovered || copied))
            .accessibilityHidden(!hasActions)
        }
        .onHover { hovered = $0 }
        .alert("从此轮重新编辑？", isPresented: $confirmingRewind) {
            Button("取消", role: .cancel) {}
            Button("回退并编辑", role: .destructive) {
                onRewindAndEdit?()
            }
        } message: {
            Text("将回退此轮之后的对话记录（不会自动回滚磁盘上已修改的代码文件）。原提问将填入输入框供修改后重发。")
        }
    }
}

struct TurnWaitingRow: View {
    let agent: Agent

    var body: some View {
        HStack(spacing: DS.Space.md) {
            AgentBadge(agent: agent, showsName: false, isRunning: true)
            Text("正在思考…")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
        }
        .frame(height: DS.Size.controlSm)
    }
}

struct TurnFooterView: View {
    let copyableReply: String
    let isHovered: Bool
    @State private var copied = false

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            HStack(spacing: 0) {
                IconButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "已复制完整回复" : "复制完整回复") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyableReply, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
            }
            .opacity(isHovered || copied ? 1 : 0)

            if copied {
                Text("已复制")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            Spacer(minLength: 0)
        }
        .frame(height: DS.Size.controlSm)
    }
}

struct ConversationTurnView: View {
    let turn: ConversationTurn
    let agent: Agent
    let workspaceName: String?
    let answer: (DecisionReply) -> Void
    var submitAnswers: ((String) -> Void)? = nil
    var cancelSubagent: ((String) -> Void)? = nil
    var onRewindAndEdit: (() -> Void)? = nil
    var onForkFromTurn: (() -> Void)? = nil
    var isQuestionnaireSuperseded: Bool = false
    @State private var turnHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            if let prompt = turn.prompt {
                PromptBlockView(
                    text: prompt.text,
                    files: prompt.files,
                    localPaths: prompt.localPaths,
                    onRewindAndEdit: onRewindAndEdit,
                    onForkFromTurn: onForkFromTurn
                )
            }

            if turn.isWaitingFirstOutput {
                TurnWaitingRow(agent: agent)
            }

            ForEach(turn.items) { item in
                renderItem(item)
            }

            if !turn.isRunning, let reply = turn.copyableReply {
                TurnFooterView(copyableReply: reply, isHovered: turnHovered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { turnHovered = $0 }
    }

    @ViewBuilder
    private func renderItem(_ item: TurnRenderItem) -> some View {
        switch item {
        case let .processGroup(group):
            ProcessGroupView(group: group, cancelSubagent: cancelSubagent)

        case let .plan(_, snapshot):
            PlanBlockView(snapshot: snapshot)

        case let .questionSummary(_, summary):
            QuestionSummaryCardView(
                summary: summary,
                agent: agent,
                isExternallyLockedOrInterjected: isQuestionnaireSuperseded,
                submitAnswers: submitAnswers
            )

        case let .media(_, payload):
            MediaBlockView(payload: payload)

        case let .prose(_, text, isStreaming):
            MarkdownStreamView(text: text, isStreaming: isStreaming)

        case let .code(_, language, source):
            CodeBlockView(language: language, source: source, isClosed: true)

        case let .pendingDecision(_, decision):
            PermissionCardView(
                decision: decision,
                agent: agent,
                workspaceName: workspaceName,
                answer: answer
            )

        case let .note(_, text):
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "info.circle")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                Text(text)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .textSelection(.enabled)
            }
            .padding(.top, DS.Space.xxs)
        }
    }
}

/// Standalone single-block renderer preserved for granular component previews.
struct BlockView: View {
    let block: Block
    var agent: Agent = .agy
    var workspaceName: String? = nil
    let answer: (DecisionReply) -> Void

    var body: some View {
        switch block {
        case let .prompt(text, files, localPaths, _):
            PromptBlockView(text: text, files: files, localPaths: localPaths)

        case let .thought(text):
            ThoughtRowView(text: text, isLive: false)

        case let .plan(snapshot):
            PlanBlockView(snapshot: snapshot)

        case let .media(payload):
            MediaBlockView(payload: payload)

        case let .questionSummary(summary):
            QuestionSummaryCardView(summary: summary, agent: agent)

        case let .tool(item):
            ToolTimelineRowView(item: item)

        case let .prose(text):
            MarkdownStreamView(text: text, isStreaming: false)

        case let .code(language, source):
            CodeBlockView(language: language, source: source, isClosed: true)

        case let .pendingDecision(decision):
            PermissionCardView(
                decision: decision,
                agent: agent,
                workspaceName: workspaceName,
                answer: answer
            )

        case let .decisionRecord(receipt):
            DecisionRecordRowView(receipt: receipt)

        case let .note(text):
            Text(text)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
        }
    }
}
