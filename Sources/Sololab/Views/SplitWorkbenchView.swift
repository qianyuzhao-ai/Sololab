import SwiftUI

struct SplitWorkbenchView: View {
    @Bindable var store: WorkbenchStore
    @State private var broadcastHeight: CGFloat = 28
    @State private var isAddPanePopoverPresented = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var panes: [AgentSession] {
        store.splitSessions
    }

    var body: some View {
        VStack(spacing: 0) {
            // Subtle Split Control Strip
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkSecondary)
                    Text("Split Compare · \(panes.count) Active Panes")
                        .font(SololabType.caption)
                        .foregroundStyle(SololabPalette.inkSecondary)
                }

                Spacer()

                // Broadcast mode switch
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        store.isBroadcastEnabled.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: store.isBroadcastEnabled ? "antenna.radiowaves.left.and.right" : "rectangle.on.rectangle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(store.isBroadcastEnabled ? SololabPalette.statusRunning : SololabPalette.inkTertiary)
                        Text(store.isBroadcastEnabled ? "Broadcast Prompt: On" : "Independent Composers")
                            .font(SololabType.caption)
                            .foregroundStyle(SololabPalette.inkPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                }
                .buttonStyle(TactilePillButtonStyle(
                    fill: store.isBroadcastEnabled ? SololabPalette.statusRunning.opacity(0.11) : SololabPalette.surfaceSubtle,
                    foreground: SololabPalette.inkPrimary,
                    border: store.isBroadcastEnabled ? SololabPalette.statusRunning.opacity(0.28) : SololabPalette.hairline
                ))

                if panes.count < 3 {
                    Button {
                        isAddPanePopoverPresented.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text("Add Agent Pane")
                                .font(SololabType.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                    }
                    .buttonStyle(TactilePillButtonStyle())
                    .popover(isPresented: $isAddPanePopoverPresented, arrowEdge: .bottom) {
                        addPanePopover
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(SololabPalette.surfaceSubtle.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(SololabPalette.hairline).frame(height: 1)
            }

            // Side-by-side Agent Panes
            HStack(spacing: 0) {
                ForEach(Array(panes.enumerated()), id: \.element.id) { idx, session in
                    if idx > 0 {
                        Rectangle()
                            .fill(SololabPalette.hairline)
                            .frame(width: 1)
                    }

                    SessionPaneView(
                        store: store,
                        session: session,
                        isSplitPane: true,
                        showComposer: !store.isBroadcastEnabled,
                        onCloseSplitPane: panes.count > 1 ? {
                            withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                                store.toggleInSplit(session)
                            }
                        } : nil
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }

            // Shared Broadcast Composer Dock
            if store.isBroadcastEnabled {
                broadcastComposerBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(SololabPalette.canvas)
    }

    private var broadcastComposerBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(SololabPalette.hairline)
                .frame(height: 1)

            HStack(alignment: .bottom, spacing: 12) {
                // Target agent badges
                HStack(spacing: -5) {
                    ForEach(panes) { pane in
                        let p = store.profile(for: pane)
                        ZStack {
                            Circle()
                                .fill(SololabPalette.canvasElevated)
                                .frame(width: 24, height: 24)
                            Circle()
                                .fill(p.accent.softFill)
                                .overlay(Circle().strokeBorder(p.accent.subtleBorder, lineWidth: 1))
                                .frame(width: 22, height: 22)
                            Image(systemName: p.symbol)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.accent.color)
                        }
                    }
                }
                .padding(.bottom, 4)

                ZStack(alignment: .topLeading) {
                    if store.broadcastDraft.isEmpty {
                        Text("Broadcast one prompt to all \(panes.count) agents simultaneously… (试试输入「run test」)")
                            .font(SololabType.body)
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .padding(.top, 5)
                            .padding(.leading, 6)
                            .allowsHitTesting(false)
                    }

                    ComposerTextView(
                        text: $store.broadcastDraft,
                        placeholder: "",
                        onSubmit: {
                            store.broadcastPromptToSplitPanes()
                        },
                        measuredHeight: $broadcastHeight
                    )
                    .frame(height: broadcastHeight)
                }

                let anyRunning = panes.contains(where: { $0.status.isActive })
                if anyRunning {
                    Button {
                        for pane in panes where pane.status.isActive {
                            store.cancelSession(pane)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(SololabPalette.canvasElevated)
                                .frame(width: 8, height: 8)
                            Text("Stop All")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(SololabPalette.canvasElevated)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(SololabPalette.inkPrimary))
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.95, cornerRadius: 16, hoverFill: .clear))
                } else {
                    let canSend = !store.broadcastDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        store.broadcastPromptToSplitPanes()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Dispatch \(panes.count)×")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(canSend ? SololabPalette.canvasElevated : SololabPalette.inkTertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(canSend ? SololabPalette.inkPrimary : SololabPalette.surfaceSubtle)
                        )
                    }
                    .disabled(!canSend)
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.95, cornerRadius: 16, hoverFill: .clear))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(SololabPalette.composerBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1)
                    )
            )
            .shadow(color: SololabPalette.ambientShadow, radius: 14, x: 0, y: 6)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(SololabPalette.canvas)
        }
    }

    private var addPanePopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ADD SESSION TO SPLIT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(SololabPalette.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            let available = store.sessions.filter { !store.splitSessionIds.contains($0.id) }
            ForEach(available) { session in
                let p = store.profile(for: session)
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.toggleInSplit(session)
                    }
                    isAddPanePopoverPresented = false
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(p.accent.color).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SololabPalette.inkPrimary)
                                .lineLimit(1)
                            Text(p.name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(SololabPalette.inkTertiary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
            }

            Divider().padding(.vertical, 4)

            Button {
                isAddPanePopoverPresented = false
                withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                    let created = store.createSession()
                    if !store.splitSessionIds.contains(created.id) {
                        store.splitSessionIds.append(created.id)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 11.5))
                    Text("Spawn Fresh Agent Pane")
                        .font(SololabType.caption)
                    Spacer()
                }
                .foregroundStyle(SololabPalette.inkPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 7))
        }
        .padding(8)
        .frame(width: 260)
    }
}
