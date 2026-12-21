import SwiftUI

struct MissionGridView: View {
    @Bindable var store: WorkbenchStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [
        GridItem(.adaptive(minimum: 320, maximum: 460), spacing: 16)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header strip
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mission Grid")
                            .font(.system(size: 19, weight: .semibold))
                            .tracking(-0.3)
                            .foregroundStyle(SololabPalette.inkPrimary)
                        Text("Live overview of \(store.sessions.count) local ACP sessions · \(store.activeSessions.count) active")
                            .font(SololabType.caption)
                            .foregroundStyle(SololabPalette.inkSecondary)
                    }

                    Spacer()

                    Button {
                        withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                            store.triggerParallelDemo()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Run 3× Parallel Demo")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(TactilePillButtonStyle(
                        fill: SololabPalette.inkPrimary,
                        foreground: SololabPalette.canvasElevated,
                        border: .clear
                    ))

                    Button {
                        withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                            _ = store.createSession()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("New Agent")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(TactilePillButtonStyle())
                }

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(store.sessions) { session in
                        MissionSessionCard(store: store, session: session)
                    }
                }
            }
            .padding(26)
        }
        .background(SololabPalette.canvas)
    }
}

private struct MissionSessionCard: View {
    @Bindable var store: WorkbenchStore
    @Bindable var session: AgentSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var profile: ACPAgentProfile {
        store.profile(for: session)
    }

    private var workspace: WorkspaceProject {
        store.workspace(for: session)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Card Header
            HStack(spacing: 8) {
                AgentBadge(profile: profile, compact: true)
                Spacer()

                if let started = session.activeTurnStartedAt, session.status.isActive {
                    ElapsedTimerBadge(
                        startDate: started,
                        accent: session.status == .awaitingApproval ? SololabPalette.statusApproval : profile.accent.color
                    )
                } else {
                    Text(session.status.shortLabel)
                        .font(SololabType.micro)
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(SololabPalette.surfaceSubtle))
                }
            }

            // Title & Workspace
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(SololabType.cardTitle)
                    .foregroundStyle(SololabPalette.inkPrimary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Image(systemName: workspace.symbol)
                        .font(.system(size: 10))
                    Text("\(workspace.name) · \(workspace.branch)")
                        .font(.system(size: 11))
                }
                .foregroundStyle(SololabPalette.inkTertiary)
            }

            // Live Stream Preview
            Text(session.latestPreviewText)
                .font(.system(size: 12.5))
                .lineSpacing(3)
                .foregroundStyle(SololabPalette.inkSecondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)

            // Inline Permission Quick Action if awaiting approval!
            if let req = session.pendingPermission {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 11))
                        .foregroundStyle(SololabPalette.statusApproval)
                    Text(req.command)
                        .font(SololabType.monoSmall)
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button("Allow") {
                        store.resolvePermission(for: session, requestId: req.id, decision: .allowOnce)
                    }
                    .buttonStyle(TactilePillButtonStyle(
                        fill: SololabPalette.statusApproval,
                        foreground: .black,
                        border: .clear
                    ))
                    .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SololabPalette.approvalSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SololabPalette.approvalBorder, lineWidth: 1)
                        )
                )
            }

            Divider()
                .overlay(SololabPalette.hairline)

            // Card Footer Metrics & Quick Actions
            HStack(spacing: 10) {
                Label("\(session.allToolCalls.count) tools", systemImage: "wrench.and.screwdriver")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(SololabPalette.inkTertiary)

                if session.totalOutputTokens > 0 {
                    Text("· \(session.totalOutputTokens) tok")
                        .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(SololabPalette.inkTertiary)
                }

                Spacer()

                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.toggleInSplit(session)
                    }
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 11))
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 6))
                .help("Open in Split Compare")

                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.selectedSessionId = session.id
                        store.layoutMode = .focus
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Focus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(SololabPalette.inkPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                }
                .buttonStyle(TactilePillButtonStyle())
            }
        }
        .padding(16)
        .craftCard(
            cornerRadius: SololabMetrics.cardRadius,
            isSelected: store.selectedSessionId == session.id,
            accent: profile.accent.color,
            isHoverable: true
        )
        .contentShape(RoundedRectangle(cornerRadius: SololabMetrics.cardRadius, style: .continuous))
        .onTapGesture {
            withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                store.selectedSessionId = session.id
                store.layoutMode = .focus
            }
        }
    }
}
