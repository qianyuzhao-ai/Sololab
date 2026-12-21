import SwiftUI

struct SidebarView: View {
    @Bindable var store: WorkbenchStore
    @State private var hoveredSessionId: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // Top bar area aligned with macOS traffic lights
            HStack(spacing: 8) {
                Spacer().frame(width: 68) // Reserve space for macOS traffic lights

                Text("Sololab")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundStyle(SololabPalette.inkPrimary)

                Spacer()

                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        _ = store.createSession()
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                .help("New Agent Session (⌘N)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 10)

            // Instant Command Palette trigger pill
            Button {
                store.isCommandPalettePresented = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(SololabPalette.inkTertiary)
                    Text("Jump or dispatch…")
                        .font(.system(size: 12))
                        .foregroundStyle(SololabPalette.inkTertiary)
                    Spacer()
                    Text("⌘K")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(SololabPalette.surfaceSubtle)
                        )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SololabPalette.canvasElevated.opacity(0.7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.98, cornerRadius: 9, hoverFill: .clear))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            // Workspace & Session List
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(store.workspaces) { workspace in
                        workspaceSection(workspace)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)

            Divider()
                .overlay(SololabPalette.hairline)

            // Bottom ACP Registry & Parallel Demo Footer
            VStack(spacing: 6) {
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.triggerParallelDemo()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SololabPalette.statusRunning)
                        Text("Run Parallel Demo")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(SololabPalette.inkPrimary)
                        Spacer()
                        Text("3×")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(SololabPalette.statusRunning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(SololabPalette.statusRunning.opacity(0.12)))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(SololabPalette.canvasElevated.opacity(0.6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.975, cornerRadius: 9, hoverFill: .clear))

                Button {
                    store.isRegistrySheetPresented = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "cpu")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(SololabPalette.inkSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("ACP CLI Registry")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(SololabPalette.inkPrimary)
                            Text("\(store.agentProfiles.filter(\.isEnabled).count) local agents configured")
                                .font(.system(size: 10.5))
                                .foregroundStyle(SololabPalette.inkTertiary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SololabPalette.inkTertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 9))
            }
            .padding(10)
        }
        .frame(width: SololabMetrics.sidebarWidth)
        .background(
            NativeVisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()
        )
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(SololabPalette.hairline)
                .frame(width: 1)
                .ignoresSafeArea()
        }
    }

    // MARK: - Workspace Section

    private func workspaceSection(_ workspace: WorkspaceProject) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: workspace.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(SololabPalette.inkTertiary)
                Text(workspace.name)
                    .font(SololabType.sectionHeader)
                    .foregroundStyle(SololabPalette.inkSecondary)
                    .lineLimit(1)

                Text(workspace.branch)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(SololabPalette.inkTertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(SololabPalette.surfaceSubtle))

                Spacer()

                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        _ = store.createSession(in: workspace)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 5))
                .help("New session in \(workspace.name)")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(store.sessions(in: workspace)) { session in
                sessionRow(session)
            }
        }
    }

    // MARK: - Session Row

    private func sessionRow(_ session: AgentSession) -> some View {
        let profile = store.profile(for: session)
        let isSelected = store.selectedSessionId == session.id
        let isInSplit = store.layoutMode == .split && store.splitSessionIds.contains(session.id)
        let isHovered = hoveredSessionId == session.id

        return HStack(spacing: 8) {
            BreathingStatusDot(
                color: session.status == .awaitingApproval
                    ? SololabPalette.statusApproval
                    : (session.status.isActive ? profile.accent.color : profile.accent.color.opacity(0.55)),
                isPulsing: session.status.isActive,
                size: 6.5
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? SololabPalette.inkPrimary : SololabPalette.inkPrimary.opacity(0.88))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(profile.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(SololabPalette.inkTertiary)

                    if session.status.isActive {
                        Text("· \(session.status.shortLabel)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(
                                session.status == .awaitingApproval
                                    ? SololabPalette.statusApproval
                                    : profile.accent.color
                            )
                            .lineLimit(1)
                    } else if isInSplit {
                        Text("· Split")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(SololabPalette.inkSecondary)
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered || isInSplit {
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.toggleInSplit(session)
                    }
                } label: {
                    Image(systemName: isInSplit ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isInSplit ? profile.accent.color : SololabPalette.inkTertiary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 6))
                .help(isInSplit ? "Remove from Split" : "Add to Split Compare")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    isSelected
                        ? SololabPalette.canvasElevated
                        : (isHovered ? SololabPalette.surfaceHover : .clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(isSelected ? SololabPalette.hairline : .clear, lineWidth: 1)
                )
                .shadow(color: isSelected ? SololabPalette.ambientShadow : .clear, radius: 5, x: 0, y: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                store.selectSession(session, switchToFocusIfGrid: true)
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                hoveredSessionId = hovering ? session.id : (hoveredSessionId == session.id ? nil : hoveredSessionId)
            }
        }
    }
}
