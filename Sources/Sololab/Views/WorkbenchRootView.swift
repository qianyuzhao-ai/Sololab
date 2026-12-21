import SwiftUI

struct WorkbenchRootView: View {
    @Bindable var store: WorkbenchStore
    @Namespace private var modePillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if store.isSidebarVisible {
                    SidebarView(store: store)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                VStack(spacing: 0) {
                    unifiedTopBar

                    HStack(spacing: 0) {
                        mainStage
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if store.isInspectorVisible,
                           store.layoutMode == .focus,
                           let selected = store.selectedSession {
                            InspectorPanelView(store: store, session: selected)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                }
                .background(SololabPalette.canvas)
            }

            // Calm Sonner-inspired Floating Toast
            if let toast = store.toast {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: toast.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(toast.accent)
                            Text(toast.message)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(SololabPalette.inkPrimary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(
                            Capsule(style: .continuous)
                                .fill(SololabPalette.canvasElevated)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1)
                                )
                        )
                        .shadow(color: SololabPalette.elevatedShadow, radius: 16, x: 0, y: 8)
                        .padding(.trailing, 20)
                        .padding(.bottom, 18)
                    }
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Instant Zero-Animation Command Palette (⌘K)
            if store.isCommandPalettePresented {
                CommandPaletteView(store: store)
            }
        }
        .animation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion), value: store.toast)
        .animation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion), value: store.isSidebarVisible)
        .animation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion), value: store.isInspectorVisible)
        .preferredColorScheme(store.appearance.colorScheme)
        .sheet(isPresented: $store.isRegistrySheetPresented) {
            AgentRegistrySheet(store: store)
                .preferredColorScheme(store.appearance.colorScheme)
        }
    }

    // MARK: - Unified macOS Top Bar

    private var unifiedTopBar: some View {
        HStack(spacing: 12) {
            // Left Chrome: Sidebar toggle (adds traffic-light clearance when sidebar is hidden)
            HStack(spacing: 6) {
                if !store.isSidebarVisible {
                    Spacer().frame(width: 68)
                }

                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.isSidebarVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(store.isSidebarVisible ? SololabPalette.inkPrimary : SololabPalette.inkSecondary)
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                .help("Toggle Sidebar (⌘\\)")
            }

            Spacer(minLength: 10)

            // Center: Sliding Matched-Geometry Mode Switcher + Dynamic Live Activity Capsule
            HStack(spacing: 10) {
                modeSwitcher

                if !store.activeSessions.isEmpty {
                    liveActivityCapsule
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .animation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion), value: store.activeSessions.count)

            Spacer(minLength: 10)

            // Right Chrome: Appearance Cycler, Registry, Inspector Toggle
            HStack(spacing: 4) {
                Button {
                    let all = AppearancePreference.allCases
                    if let idx = all.firstIndex(of: store.appearance) {
                        store.appearance = all[(idx + 1) % all.count]
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: store.appearance.icon)
                            .font(.system(size: 11.5, weight: .medium))
                        Text(store.appearance.label)
                            .font(SololabType.micro)
                    }
                    .foregroundStyle(SololabPalette.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                .help("Switch Appearance (Auto / Light / Dark)")

                Button {
                    store.isRegistrySheetPresented = true
                } label: {
                    Image(systemName: "cpu")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                .help("ACP CLI Registry (⌘,)")

                if store.layoutMode == .focus {
                    Button {
                        withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                            store.isInspectorVisible.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(store.isInspectorVisible ? SololabPalette.inkPrimary : SololabPalette.inkSecondary)
                            .frame(width: 28, height: 26)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                    .help("Toggle Inspector (⌥⌘I)")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(SololabPalette.canvasElevated.opacity(0.75))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SololabPalette.hairline)
                .frame(height: 1)
        }
    }

    // MARK: - Segmented Mode Switcher with Fluid Pill

    private var modeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(WorkbenchLayoutMode.allCases) { mode in
                let active = store.layoutMode == mode
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.layoutMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11, weight: .medium))
                        Text(mode.label)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                    }
                    .foregroundStyle(active ? SololabPalette.inkPrimary : SololabPalette.inkSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(SololabPalette.canvasElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                                )
                                .shadow(color: SololabPalette.ambientShadow, radius: 4, x: 0, y: 1.5)
                                .matchedGeometryEffect(id: "active-mode-pill", in: modePillNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(SololabPalette.surfaceSubtle)
                .overlay(
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .strokeBorder(SololabPalette.hairline, lineWidth: 1)
                )
        )
    }

    // MARK: - Dynamic Live Activity Capsule

    private var liveActivityCapsule: some View {
        let needsApproval = store.awaitingApprovalSessions
        let count = store.activeSessions.count

        return Button {
            withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                if let urgent = needsApproval.first {
                    store.selectSession(urgent, switchToFocusIfGrid: true)
                    store.layoutMode = .focus
                } else {
                    store.layoutMode = .grid
                }
            }
        } label: {
            HStack(spacing: 6) {
                BreathingStatusDot(
                    color: needsApproval.isEmpty ? SololabPalette.statusRunning : SololabPalette.statusApproval,
                    isPulsing: true,
                    size: 6
                )
                if !needsApproval.isEmpty {
                    Text("\(needsApproval.count) Needs Approval")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SololabPalette.statusApproval)
                } else {
                    Text("\(count) Agent\(count == 1 ? "" : "s") Streaming")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(SololabPalette.inkPrimary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .buttonStyle(TactilePillButtonStyle(
            fill: needsApproval.isEmpty ? SololabPalette.surfaceSubtle : SololabPalette.approvalSurface,
            foreground: SololabPalette.inkPrimary,
            border: needsApproval.isEmpty ? SololabPalette.hairlineStrong : SololabPalette.approvalBorder
        ))
    }

    // MARK: - Main Stage

    @ViewBuilder
    private var mainStage: some View {
        switch store.layoutMode {
        case .focus:
            if let session = store.selectedSession {
                SessionPaneView(store: store, session: session, isSplitPane: false)
                    .id(session.id)
                    .transition(.opacity)
            } else {
                ContentUnavailableView("No Active Session", systemImage: "sparkles")
            }

        case .split:
            SplitWorkbenchView(store: store)
                .transition(.opacity.combined(with: .scale(scale: 0.99)))

        case .grid:
            MissionGridView(store: store)
                .transition(.opacity.combined(with: .scale(scale: 0.99)))
        }
    }
}
