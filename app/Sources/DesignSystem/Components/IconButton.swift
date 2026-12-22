import SwiftUI

struct IconButton: View {
    enum Size: Sendable {
        case mini
        case regular
    }

    let icon: String
    let label: String
    let size: Size
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ icon: String, label: String, size: Size = .regular, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.size = size
        self.action = action
    }

    init(_ icon: String, _ label: String, size: Size = .regular, action: @escaping () -> Void) {
        self.init(icon, label: label, size: size, action: action)
    }

    private var dimension: CGFloat {
        size == .mini ? (DS.Size.iconLg + DS.Space.sm) : DS.Size.controlSm
    }

    private var iconFont: Font {
        size == .mini ? DS.Typography.caption : DS.Typography.controlMedium
    }

    private var cornerRadius: CGFloat {
        size == .mini ? DS.Radius.xs : DS.Radius.sm
    }

    private var foreground: Color {
        guard isEnabled else { return DS.Color.contentTertiary }
        return hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(iconFont)
                .foregroundStyle(foreground)
                .frame(width: dimension, height: dimension)
                .background(
                    hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                    in: .rect(cornerRadius: cornerRadius, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPressButtonStyle())
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
