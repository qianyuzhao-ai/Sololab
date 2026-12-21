import Foundation
import SwiftUI

struct AgentRegistrySheet: View {
    @Bindable var store: WorkbenchStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProfileId: UUID?
    @State private var binaryCheckCache: [String: Bool] = [:]

    private var selectedProfileBinding: Binding<ACPAgentProfile>? {
        guard let id = selectedProfileId ?? store.agentProfiles.first?.id,
              let idx = store.agentProfiles.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return $store.agentProfiles[idx]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Sheet Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ACP Local CLI Registry")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkPrimary)
                    Text("Register any local ACP-compatible CLI agent. Currently running in Prototype Mock mode; Phase 2 plugs straight into Local Stdio.")
                        .font(.system(size: 12))
                        .foregroundStyle(SololabPalette.inkSecondary)
                }

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(TactilePillButtonStyle(
                    fill: SololabPalette.inkPrimary,
                    foreground: SololabPalette.canvasElevated,
                    border: .clear
                ))
                .font(.system(size: 12, weight: .semibold))
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(SololabPalette.canvasElevated)

            Divider().overlay(SololabPalette.hairline)

            HStack(spacing: 0) {
                // Left Agent List
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(store.agentProfiles) { profile in
                                let isSelected = (selectedProfileId ?? store.agentProfiles.first?.id) == profile.id
                                Button {
                                    selectedProfileId = profile.id
                                } label: {
                                    HStack(spacing: 9) {
                                        AgentBadge(profile: profile, compact: true)
                                        Spacer()
                                        Circle()
                                            .fill(profile.isEnabled ? SololabPalette.statusSuccess : SololabPalette.inkTertiary.opacity(0.4))
                                            .frame(width: 6, height: 6)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isSelected ? SololabPalette.surfaceActive : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                    }

                    Divider().overlay(SololabPalette.hairline)

                    Button {
                        let custom = ACPAgentProfile(
                            name: "Custom ACP Agent",
                            tagline: "Local custom CLI wrapper",
                            command: "my-agent-acp",
                            arguments: ["--stdio"],
                            modelLabel: "custom-model",
                            accent: .rose,
                            symbol: "cpu",
                            transportMode: .mock
                        )
                        store.addAgentProfile(custom)
                        selectedProfileId = custom.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .bold))
                            Text("Add Custom ACP CLI")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 8))
                    .padding(8)
                }
                .frame(width: 224)
                .background(SololabPalette.surfaceSubtle.opacity(0.5))

                Divider().overlay(SololabPalette.hairline)

                // Right Profile Editor
                if let profileBinding = selectedProfileBinding {
                    profileEditor(profileBinding)
                } else {
                    Spacer()
                }
            }
        }
        .frame(width: 720, height: 490)
        .background(SololabPalette.canvas)
        .onAppear {
            if selectedProfileId == nil {
                selectedProfileId = store.agentProfiles.first?.id
            }
            probeBinaries()
        }
    }

    private func profileEditor(_ profile: Binding<ACPAgentProfile>) -> some View {
        let p = profile.wrappedValue
        let installed = binaryCheckCache[p.command] ?? false
        let argsBinding = Binding<String>(
            get: { p.arguments.joined(separator: " ") },
            set: { newValue in
                profile.wrappedValue.arguments = newValue
                    .split(separator: " ")
                    .map(String.init)
            }
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    AgentBadge(profile: p)
                    Spacer()
                    Toggle("Enabled", isOn: profile.isEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                // Local Binary Detection Pill
                HStack(spacing: 8) {
                    Circle()
                        .fill(installed ? SololabPalette.statusSuccess : SololabPalette.inkTertiary)
                        .frame(width: 7, height: 7)
                    Text(installed ? "`\(p.command)` detected in local PATH" : "`\(p.command)` not found in PATH (Mock ACP ready)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SololabPalette.inkSecondary)
                    Spacer()
                    Button("Re-scan") {
                        probeBinaries()
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 6))
                    .font(SololabType.micro)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SololabPalette.surfaceSubtle)
                )

                VStack(alignment: .leading, spacing: 12) {
                    labeledField("Display Name", text: profile.name)
                    labeledField("Tagline", text: profile.tagline)

                    HStack(spacing: 12) {
                        labeledField("CLI Command", text: profile.command, isMono: true)
                        labeledField("Arguments", text: argsBinding, isMono: true)
                    }

                    labeledField("Model Label", text: profile.modelLabel, isMono: true)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("TRANSPORT MODE")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(SololabPalette.inkTertiary)

                        Picker("", selection: profile.transportMode) {
                            ForEach(ACPTransportMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("ACCENT IDENTITY")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(SololabPalette.inkTertiary)

                        HStack(spacing: 8) {
                            ForEach(AgentAccent.allCases) { accent in
                                Button {
                                    profile.wrappedValue.accent = accent
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(accent.color)
                                            .frame(width: 9, height: 9)
                                        Text(accent.label)
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                }
                                .buttonStyle(TactilePillButtonStyle(
                                    fill: p.accent == accent ? accent.softFill : SololabPalette.surfaceSubtle,
                                    foreground: SololabPalette.inkPrimary,
                                    border: p.accent == accent ? accent.subtleBorder : SololabPalette.hairline
                                ))
                            }
                        }
                    }
                }

                if store.agentProfiles.count > 1 {
                    Divider().overlay(SololabPalette.hairline)
                    HStack {
                        Spacer()
                        Button("Remove Agent") {
                            store.deleteAgentProfile(p)
                            selectedProfileId = store.agentProfiles.first?.id
                        }
                        .foregroundStyle(SololabPalette.statusError)
                        .font(.system(size: 12, weight: .medium))
                        .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                    }
                }
            }
            .padding(20)
        }
    }

    private func labeledField(_ label: String, text: Binding<String>, isMono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(SololabPalette.inkTertiary)

            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(isMono ? SololabType.mono : SololabType.body)
                .foregroundStyle(SololabPalette.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SololabPalette.canvasElevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1)
                        )
                )
        }
    }

    private func probeBinaries() {
        let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", NSHomeDirectory() + "/.local/bin"]
        var results: [String: Bool] = [:]
        for profile in store.agentProfiles {
            let cmd = profile.command
            if cmd.hasPrefix("/") {
                results[cmd] = FileManager.default.isExecutableFile(atPath: cmd)
            } else {
                results[cmd] = searchPaths.contains { dir in
                    FileManager.default.isExecutableFile(atPath: "\(dir)/\(cmd)")
                }
            }
        }
        binaryCheckCache = results
    }
}
