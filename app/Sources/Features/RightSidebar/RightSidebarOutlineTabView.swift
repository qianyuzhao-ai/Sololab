import SololabCore
import SwiftUI

struct RightSidebarOutlineTabView: View {
    let outline: SessionOutline
    let navigation: TranscriptNavigation
    let openPlan: (String) -> Void
    let jump: (TranscriptAnchor) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: DS.Space.md) {
                if let snapshot = outline.plan {
                    plan(snapshot, maximumHeight: geometry.size.height * 0.4)
                }

                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: DS.Space.xxs) {
                            if !outline.agents.isEmpty {
                                heading("子 Agent 动态", "\(outline.agents.filter(\.active).count) 活跃")
                                ForEach(outline.agents) { agent in
                                    agentRow(agent)
                                }
                            }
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
                        .padding(.bottom, DS.Space.md)
                    }
                    .scrollEdgeEffectStyle(.soft, for: .all)
                    .onChange(of: navigation.visibleTurn, initial: true) { _, turn in
                        if let turn { reader.scrollTo(turn) }
                    }
                }
            }
            .padding(.horizontal, DS.Space.md)
        }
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
        .padding(DS.Space.md)
    }

    private func plan(_ snapshot: PlanSnapshot, maximumHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            HStack(spacing: DS.Space.xs) {
                heading("任务计划", snapshot.entries.isEmpty ? "" : "\(snapshot.completedCount) / \(snapshot.entries.count)")
                if let markdown = snapshot.markdown, markdown.contains(where: { !$0.isWhitespace }) {
                    IconButton("arrow.up.left.and.arrow.down.right", label: "计划全文", size: .mini) { openPlan(markdown) }
                }
            }
            if !snapshot.entries.isEmpty {
                BoundedScrollArea(maxHeight: maximumHeight, allowsHorizontalScroll: false) {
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
                    .padding(.horizontal, DS.Space.md)
                    .padding(.bottom, DS.Space.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.trailing, DS.Space.xs)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm))
    }

    @ViewBuilder private func planMarker(_ status: PlanStatus) -> some View {
        switch status {
        case .completed: Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Color.statusSuccess)
        case .inProgress: Image(systemName: "circle.inset.filled").foregroundStyle(DS.Color.accent)
        case .pending, .unknown: Image(systemName: "circle").foregroundStyle(DS.Color.contentTertiary)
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
        case .permission: InspectorDot(color: DS.Color.statusPermission, label: "待审批")
        case .running: InspectorDot(color: DS.Color.accent, label: "执行中")
        case .failure: InspectorDot(color: DS.Color.statusDanger, label: "工具执行失败")
        case let .changed(count):
            Label("\(count)", systemImage: "doc.text")
                .monospacedDigit()
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentSecondary)
                .accessibilityLabel("编辑了 \(count) 个文件")
        case .idle: EmptyView()
        }
    }
}

struct InspectorDot: View {
    let color: Color
    let label: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: DS.Size.rightSidebarIndicator, height: DS.Size.rightSidebarIndicator)
            .accessibilityLabel(label)
    }
}
