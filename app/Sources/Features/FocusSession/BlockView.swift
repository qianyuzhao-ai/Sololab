import AppKit
import SwiftUI

struct PromptBlockView: View {
    let text: String
    let files: [String]
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(files, id: \.self) { file in
                            ContextPill(file, systemImage: "doc.text")
                        }
                    }
                }
            }

            Text(text)
                .font(DS.Typography.bodyReading)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, DS.Space.xxl)
        }
        .padding(.horizontal, DS.Space.xl)
        .padding(.vertical, DS.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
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
            .padding(DS.Space.sm)
            .opacity(hovered || copied ? 1 : 0)
        }
        .onHover { hovered = $0 }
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
    let answer: (String) -> Void
    @State private var turnHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            if let prompt = turn.prompt {
                PromptBlockView(text: prompt.text, files: prompt.files)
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
            ProcessGroupView(group: group)

        case let .plan(_, snapshot):
            PlanBlockView(snapshot: snapshot)

        case let .questionSummary(_, summary):
            QuestionSummaryCardView(summary: summary, agent: agent)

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
    let answer: (String) -> Void

    var body: some View {
        switch block {
        case let .prompt(text, files):
            PromptBlockView(text: text, files: files)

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
