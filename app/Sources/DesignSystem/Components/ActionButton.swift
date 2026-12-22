import SwiftUI

struct ActionButton: View {
    enum Variant: Sendable {
        case primary
        case secondary
        case destructive
    }

    enum Size: Sendable {
        case compact
        case regular
    }

    let title: String
    let systemImage: String?
    let variant: Variant
    let size: Size
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        systemImage: String? = nil,
        variant: Variant = .secondary,
        size: Size = .compact,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.variant = variant
        self.size = size
        self.action = action
    }

    private var height: CGFloat {
        size == .compact ? DS.Size.controlSm : DS.Size.controlMd
    }

    private var foreground: Color {
        guard isEnabled else { return DS.Color.contentTertiary }
        switch variant {
        case .primary, .destructive:
            return DS.Color.contentOnAccent
        case .secondary:
            return DS.Color.contentPrimary
        }
    }

    private var glassSpec: DS.GlassSpec {
        switch variant {
        case .primary:
            return DS.Glass.prominent
        case .destructive:
            return DS.Glass.destructive
        case .secondary:
            return DS.Glass.control
        }
    }

    var body: some View {
        Button(action: action) {
            labelBody
        }
        .buttonStyle(DSPressButtonStyle())
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private var labelBody: some View {
        let base = HStack(spacing: DS.Space.sm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(DS.Typography.captionMedium)
            }
            Text(title)
                .font(DS.Typography.controlMedium)
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, DS.Space.lg)
        .frame(height: height)
        .contentShape(Capsule(style: .continuous))

        if isEnabled {
            base
                .dsGlass(glassSpec)
                .opacity(hovered && variant != .secondary ? 0.94 : 1.0)
        } else {
            base
                .background(DS.Color.surfaceSunken, in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                )
        }
    }
}
