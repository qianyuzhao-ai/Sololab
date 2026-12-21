import SwiftUI

struct InspectorPanelView: View {
    @Bindable var store: WorkbenchStore
    @Bindable var session: AgentSession

    private var profile: ACPAgentProfile {
        store.profile(for: session)
    }

    private var workspace: WorkspaceProject {
        store.workspace(for: session)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Section 1: ACP Runtime Card
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("ACP RUNTIME")

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            AgentBadge(profile: profile, compact: true)
                            Spacer()
                            Text(profile.transportMode.shortBadge)
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(profile.accent.color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(profile.accent.softFill))
                        }

                        Text("$ \(profile.commandLinePreview)")
                            .font(SololabType.monoSmall)
                            .foregroundStyle(SololabPalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(SololabPalette.codeBlockBackground)
                            )

                        HStack(spacing: 0) {
                            metricTile(title: "INPUT", value: "\(session.totalInputTokens)")
                            Divider().frame(height: 24).overlay(SololabPalette.hairline)
                            metricTile(title: "OUTPUT", value: "\(session.totalOutputTokens)")
                            Divider().frame(height: 24).overlay(SololabPalette.hairline)
                            metricTile(
                                title: "LATENCY",
                                value: session.lastLatencyMs > 0 ? String(format: "%.1fs", Double(session.lastLatencyMs) / 1000.0) : "—"
                            )
                        }
                        .padding(.top, 2)
                    }
                    .padding(12)
                    .craftCard(cornerRadius: 12)
                }

                // Section 2: Execution Plan
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionLabel("EXECUTION PLAN")
                        Spacer()
                        if !session.planSteps.isEmpty {
                            let done = session.planSteps.filter { $0.status == .completed }.count
                            Text("\(done)/\(session.planSteps.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(SololabPalette.inkTertiary)
                                .contentTransition(.numericText())
                        }
                    }

                    if session.planSteps.isEmpty {
                        Text("No active plan steps yet. Send a prompt to see live ACP task planning.")
                            .font(.system(size: 12))
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(SololabPalette.surfaceSubtle.opacity(0.6))
                            )
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(session.planSteps) { step in
                                HStack(alignment: .top, spacing: 9) {
                                    stepGlyph(step.status)
                                        .frame(width: 15, height: 15)
                                        .padding(.top, 1.5)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(step.title)
                                            .font(.system(size: 12, weight: step.status == .inProgress ? .semibold : .medium))
                                            .foregroundStyle(step.status == .completed ? SololabPalette.inkSecondary : SololabPalette.inkPrimary)
                                        if !step.detail.isEmpty {
                                            Text(step.detail)
                                                .font(SololabType.monoSmall)
                                                .foregroundStyle(SololabPalette.inkTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(12)
                        .craftCard(cornerRadius: 12)
                    }
                }

                // Section 3: Tool Activity Log
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionLabel("TOOL ACTIVITY")
                        Spacer()
                        Text("\(session.allToolCalls.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(SololabPalette.inkTertiary)
                    }

                    if session.allToolCalls.isEmpty {
                        Text("File reads, edits, searches, and terminal commands invoked by the ACP agent will appear here.")
                            .font(.system(size: 12))
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(SololabPalette.surfaceSubtle.opacity(0.6))
                            )
                    } else {
                        VStack(spacing: 6) {
                            ForEach(session.allToolCalls.reversed()) { call in
                                HStack(spacing: 8) {
                                    Image(systemName: call.kind.icon)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(SololabPalette.inkSecondary)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(call.title)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(SololabPalette.inkPrimary)
                                            .lineLimit(1)
                                        if let path = call.targetPath {
                                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                                .font(SololabType.monoSmall)
                                                .foregroundStyle(SololabPalette.inkTertiary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    if let ms = call.durationMs {
                                        Text("\(ms)ms")
                                            .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(SololabPalette.inkTertiary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(SololabPalette.canvasElevated)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                                        )
                                )
                            }
                        }
                    }
                }

                // Section 4: Workspace Path
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("WORKSPACE")
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: workspace.symbol)
                                .font(.system(size: 11))
                                .foregroundStyle(SololabPalette.inkSecondary)
                            Text(workspace.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SololabPalette.inkPrimary)
                            Spacer()
                            Text(workspace.branch)
                                .font(SololabType.monoSmall)
                                .foregroundStyle(SololabPalette.inkTertiary)
                        }
                        Text(workspace.path)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .lineLimit(2)
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(SololabPalette.surfaceSubtle.opacity(0.65))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                            )
                    )
                }
            }
            .padding(16)
        }
        .frame(width: SololabMetrics.inspectorWidth)
        .background(SololabPalette.canvasElevated.opacity(0.55))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(SololabPalette.hairline)
                .frame(width: 1)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(SololabPalette.inkTertiary)
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced).monospacedDigit())
                .contentTransition(.numericText())
                .foregroundStyle(SololabPalette.inkPrimary)
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(SololabPalette.inkTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stepGlyph(_ status: ACPPlanStepStatus) -> some View {
        switch status {
        case .pending:
            Circle()
                .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1.5)
                .frame(width: 12, height: 12)
        case .inProgress:
            BreathingStatusDot(color: profile.accent.color, isPulsing: true, size: 6)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(SololabPalette.statusSuccess)
        }
    }
}
