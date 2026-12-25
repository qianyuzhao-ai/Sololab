import SwiftUI

struct IconButton: View {
    enum Size: Sendable {
        case mini
        case regular
    }

    enum Style: Sendable {
        case plain
        case glass
    }

    let icon: String
    let label: String
    let size: Size
    let style: Style
    let isActive: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ icon: String, label: String, size: Size = .regular, style: Style = .plain, isActive: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.size = size
        self.style = style
        self.isActive = isActive
        self.action = action
    }

    init(_ icon: String, _ label: String, size: Size = .regular, style: Style = .plain, isActive: Bool = false, action: @escaping () -> Void) {
        self.init(icon, label: label, size: size, style: style, isActive: isActive, action: action)
    }

    private var dimension: CGFloat {
        switch (style, size) {
        case (.glass, .regular): DS.Size.controlMd
        case (.glass, .mini): DS.Size.controlSm
        case (.plain, .regular): DS.Size.controlSm
        case (.plain, .mini): DS.Size.iconLg + DS.Space.sm
        }
    }

    private var iconFont: Font {
        size == .mini ? DS.Typography.caption : DS.Typography.controlMedium
    }

    private var foreground: Color {
        guard isEnabled else { return DS.Color.contentTertiary }
        if isActive { return DS.Color.accent }
        if style == .glass {
            return DS.Color.contentPrimary
        }
        return hovered ? DS.Color.contentPrimary : DS.Color.contentSecondary
    }

    var body: some View {
        Button(action: action) {
            buttonSurface
        }
        .buttonStyle(DSPressButtonStyle())
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var buttonSurface: some View {
        let glyph = Image(systemName: icon)
            .font(iconFont)
            .foregroundStyle(foreground)
            .frame(width: dimension, height: dimension)
            .contentShape(Circle())

        switch style {
        case .plain:
            glyph
                .background(
                    hovered && isEnabled ? DS.Color.surfaceHover : Color.clear,
                    in: Circle()
                )
        case .glass:
            if isEnabled {
                glyph
                    .dsGlass(DS.Glass.control, in: Circle())
            } else {
                glyph
                    .background(DS.Color.surfaceSunken, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
            }
        }
    }
}
