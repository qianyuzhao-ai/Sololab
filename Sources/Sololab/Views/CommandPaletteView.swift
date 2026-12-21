import SwiftUI

/// Zero-latency keyboard Command Palette (⌘K).
/// Intentionally uses zero open/close animation so high-frequency invocations feel instant.
struct CommandPaletteView: View {
    @Bindable var store: WorkbenchStore
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private struct PaletteItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let accent: Color
        let shortcut: String?
        let action: @MainActor () -> Void
    }

    private var items: [PaletteItem] {
        var list: [PaletteItem] = []

        // Quick Workbench Actions
        list.append(PaletteItem(
            id: "action-parallel",
            title: "Run 3× Parallel Agent Demo",
            subtitle: "Stream Claude, Codex, and Gemini concurrently with ACP approval",
            icon: "sparkles",
            accent: SololabPalette.statusRunning,
            shortcut: nil
        ) {
            store.triggerParallelDemo()
        })

        list.append(PaletteItem(
            id: "action-new",
            title: "New Agent Session",
            subtitle: "Start a fresh ACP conversation in the active workspace",
            icon: "square.and.pencil",
            accent: SololabPalette.inkPrimary,
            shortcut: "⌘N"
        ) {
            _ = store.createSession()
        })

        for mode in WorkbenchLayoutMode.allCases {
            list.append(PaletteItem(
                id: "mode-\(mode.rawValue)",
                title: "Switch to \(mode.label) Mode",
                subtitle: mode == .focus ? "Single deep session + Inspector" : (mode == .split ? "Side-by-side comparison & broadcast" : "Live multi-agent mission grid"),
                icon: mode.icon,
                accent: SololabPalette.inkSecondary,
                shortcut: "⌘\(mode.shortcutDigit)"
            ) {
                store.layoutMode = mode
            })
        }

        list.append(PaletteItem(
            id: "action-registry",
            title: "Open ACP CLI Registry",
            subtitle: "Configure local Claude, Codex, Gemini, OpenCode & custom binaries",
            icon: "cpu",
            accent: SololabPalette.inkSecondary,
            shortcut: "⌘,"
        ) {
            store.isRegistrySheetPresented = true
        })

        for pref in AppearancePreference.allCases {
            list.append(PaletteItem(
                id: "theme-\(pref.rawValue)",
                title: "Appearance: \(pref.label)",
                subtitle: "Switch color theme instantly",
                icon: pref.icon,
                accent: SololabPalette.inkSecondary,
                shortcut: nil
            ) {
                store.appearance = pref
            })
        }

        // Sessions
        for session in store.sessions {
            let profile = store.profile(for: session)
            let workspace = store.workspace(for: session)
            list.append(PaletteItem(
                id: "session-\(session.id.uuidString)",
                title: session.title,
                subtitle: "\(profile.name) · \(workspace.name)",
                icon: profile.symbol,
                accent: profile.accent.color,
                shortcut: nil
            ) {
                store.selectSession(session, switchToFocusIfGrid: true)
            })
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty { return list }
        return list.filter {
            $0.title.lowercased().contains(trimmed) || $0.subtitle.lowercased().contains(trimmed)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    store.isCommandPalettePresented = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(SololabPalette.inkTertiary)

                    TextField("Jump to session, switch mode, or run command…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .focused($isSearchFocused)
                        .onSubmit {
                            executeSelected()
                        }

                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(SololabPalette.surfaceSubtle)
                        )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Divider()
                    .overlay(SololabPalette.hairline)

                ScrollView {
                    LazyVStack(spacing: 2) {
                        if items.isEmpty {
                            Text("No matching commands or sessions")
                                .font(SololabType.body)
                                .foregroundStyle(SololabPalette.inkTertiary)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                Button {
                                    store.isCommandPalettePresented = false
                                    item.action()
                                } label: {
                                    HStack(spacing: 11) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(item.accent)
                                            .frame(width: 22)

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(item.title)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(SololabPalette.inkPrimary)
                                            Text(item.subtitle)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(SololabPalette.inkTertiary)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        if let shortcut = item.shortcut {
                                            Text(shortcut)
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                .foregroundStyle(SololabPalette.inkTertiary)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(index == selectedIndex ? SololabPalette.surfaceActive : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    if hovering { selectedIndex = index }
                                }
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 340)
            }
            .frame(width: 560)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(SololabPalette.canvasElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1)
                    )
            )
            .shadow(color: SololabPalette.elevatedShadow, radius: 32, x: 0, y: 18)
            .padding(.top, 84)
        }
        .onAppear {
            isSearchFocused = true
            selectedIndex = 0
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.upArrow) {
            if !items.isEmpty {
                selectedIndex = (selectedIndex - 1 + items.count) % items.count
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !items.isEmpty {
                selectedIndex = (selectedIndex + 1) % items.count
            }
            return .handled
        }
        .onKeyPress(.escape) {
            store.isCommandPalettePresented = false
            return .handled
        }
    }

    private func executeSelected() {
        guard items.indices.contains(selectedIndex) else { return }
        let chosen = items[selectedIndex]
        store.isCommandPalettePresented = false
        chosen.action()
    }
}
