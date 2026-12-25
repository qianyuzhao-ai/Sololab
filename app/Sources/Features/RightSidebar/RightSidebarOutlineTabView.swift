import SololabCore
import SwiftUI

struct RightSidebarOutlineTabView: View {
    let outline: SessionOutline
    let navigation: TranscriptNavigation
    let workspaceRoot: String?
    let showTreeToggle: Bool
    let isTreePresented: Bool
    let toggleTree: () -> Void
    let openFile: (String) -> Void
    let jump: (TranscriptAnchor) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expandedPlanMarkdown = false

    var body: some View {
        VStack(spacing: 0) {
            subheader
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.lg) {
                        if let snapshot = outline.plan {
                            planCard(snapshot)
                        }

                        if !outline.agents.isEmpty {
                            VStack(alignment: .leading, spacing: DS.Space.xs) {
                                heading("子 Agent 动态", "\(outline.agents.filter(\.active).count) 活跃")
                                ForEach(outline.agents) { agent in
                                    agentRow(agent)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: DS.Space.xs) {
                            if outline.turns.isEmpty {
                                Text("发送首条消息后生成会话大纲")
                                    .font(DS.Typography.control)
                                    .foregroundStyle(DS.Color.contentSecondary)
                                    .padding(DS.Space.md)
                            } else {
                                heading("对话轮次", "\(outline.turns.count)")
                                ForEach(Array(outline.turns.enumerated()), id: \.element.id) { index, turn in
                                    SidebarRow(
                                        String(turn.title.prefix(48)),
                                        selected: navigation.visibleTurn == turn.id,
                                        density: .compact,
                                        action: { jump(.turn(turn.id)) }
                                    ) {
                                        Text("#\(index + 1)")
                                            .font(DS.Typography.captionMedium)
                                            .monospacedDigit()
                                            .foregroundStyle(DS.Color.contentSecondary)
                                    } trailing: {
                                        activity(turn.activity)
                                    }
                                    .help(turn.title)
                                    .id(turn.id)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.xxl)
                    .padding(.vertical, DS.Space.xl)
                    .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollEdgeEffectStyle(.soft, for: .all)
                .onChange(of: navigation.visibleTurn, initial: true) { _, turn in
                    if let turn { reader.scrollTo(turn) }
                }
            }
        }
        .background(DS.Color.surfaceCanvas)
    }

    private var subheader: some View {
        HStack(spacing: DS.Space.xs) {
            Text("当前会话")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
            Text("›")
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
            Text("计划与会话大纲")
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentPrimary)
            Spacer(minLength: 0)
            if showTreeToggle {
                IconButton("sidebar.trailing", label: isTreePresented ? "收起工作区目录树" : "展开工作区目录树", size: .mini, isActive: isTreePresented) {
                    toggleTree()
                }
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: DS.Size.workbenchSubheaderHeight)
    }

    private func heading(_ title: String, _ count: String) -> some View {
        HStack(spacing: DS.Space.md) {
            Text(title).font(DS.Typography.controlSemibold)
            Spacer(minLength: 0)
            Text(count)
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentSecondary)
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(.horizontal, DS.Space.sm)
        .padding(.vertical, DS.Space.xs)
    }

    private func planCard(_ snapshot: PlanSnapshot) -> some View {
        let hasMarkdown = snapshot.markdown?.contains(where: { !$0.isWhitespace }) == true
        let showMarkdown = hasMarkdown && (expandedPlanMarkdown || snapshot.entries.isEmpty)
        return VStack(alignment: .leading, spacing: DS.Space.md) {
            HStack(spacing: DS.Space.sm) {
                Text("任务计划")
                    .font(DS.Typography.controlSemibold)
                    .foregroundStyle(DS.Color.contentPrimary)
                Spacer(minLength: 0)
                if !snapshot.entries.isEmpty {
                    Text("\(snapshot.completedCount) / \(snapshot.entries.count)")
                        .font(DS.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                if hasMarkdown && !snapshot.entries.isEmpty {
                    ActionButton(
                        expandedPlanMarkdown ? "收起计划全文" : "展开计划全文",
                        systemImage: expandedPlanMarkdown ? "chevron.up" : "doc.richtext",
                        variant: .secondary,
                        size: .compact
                    ) {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced)) {
                            expandedPlanMarkdown.toggle()
                        }
                    }
                }
            }

            if !snapshot.entries.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    ForEach(Array(snapshot.entries.enumerated()), id: \.offset) { _, entry in
                        HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                            planMarker(entry.status)
                            Text(entry.content)
                                .font(DS.Typography.control)
                                .foregroundStyle(entry.status == .completed ? DS.Color.contentSecondary : DS.Color.contentPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if showMarkdown, let markdown = snapshot.markdown {
                Divider()
                MarkdownStreamView(text: markdown, isStreaming: false)
                    .environment(\.markdownWorkspaceRoot, workspaceRoot)
                    .environment(\.openWorkspaceFile, { link in
                        openFile(link.relativePath)
                    })
            }
        }
        .padding(DS.Space.lg)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md))
    }

    @ViewBuilder private func planMarker(_ status: PlanStatus) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Color.statusSuccess)
        case .inProgress:
            Image(systemName: "circle.inset.filled").foregroundStyle(DS.Color.accent)
        case .pending, .unknown:
            Image(systemName: "circle").foregroundStyle(DS.Color.contentTertiary)
        }
    }

    private func agentRow(_ agent: OutlineAgent) -> some View {
        let state = switch agent.status {
        case .pending: "等待中"
        case .inProgress: "执行中"
        case .completed: "已完成"
        case .failed: "失败"
        case .interrupted: "已中断"
        case .unknown: "状态未知"
        }
        let label = [agent.role, state, agent.detail].filter { !$0.isEmpty }.joined(separator: " · ")
        return SidebarRow(String(label.prefix(48)), density: .compact, action: { jump(.tool(agent.stepID)) }) {
            if agent.active {
                Image(systemName: "circle.fill")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.accent)
                    .symbolEffect(.breathe, isActive: !reduced)
            } else {
                Image(systemName: agent.status == .completed ? "checkmark" : "minus.circle")
                    .font(DS.Typography.caption)
                    .foregroundStyle(agent.status == .failed ? DS.Color.statusDanger : DS.Color.contentSecondary)
            }
        }
        .help(label)
    }

    @ViewBuilder private func activity(_ state: OutlineTurn.Activity) -> some View {
        switch state {
        case .permission:
            InspectorDot(color: DS.Color.statusPermission, label: "待审批")
        case .running:
            InspectorDot(color: DS.Color.accent, label: "执行中")
        case .failure:
            InspectorDot(color: DS.Color.statusDanger, label: "工具执行失败")
        case let .changed(count):
            Label("\(count)", systemImage: "doc.text")
                .monospacedDigit()
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .accessibilityLabel("编辑了 \(count) 个文件")
        case .idle:
            EmptyView()
        }
    }
}
