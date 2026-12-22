import SwiftUI

struct IconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ icon: String, label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }

    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.init(icon, label: label, action: action)
    }

    private var foreground: Color {
        guard isEnabled else { return DS.Color.contentTertiary }
        return hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(DS.Typography.controlMedium)
                .foregroundStyle(foreground)
                .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
                .background(
                    hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                    in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPressButtonStyle())
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
