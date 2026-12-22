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

    private var background: Color {
        switch variant {
        case .primary:
            return isEnabled ? DS.Color.accent : DS.Color.surfaceRaised
        case .destructive:
            return isEnabled ? DS.Color.statusDanger : DS.Color.surfaceRaised
        case .secondary:
            return DS.Color.surfaceRaised
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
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
            .background(background, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay {
                if variant == .secondary && hovered && isEnabled {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .fill(DS.Color.surfaceHover)
                }
            }
            .overlay {
                if variant == .secondary || !isEnabled {
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                }
            }
            .opacity(hovered && variant != .secondary && isEnabled ? 0.92 : 1.0)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressButtonStyle())
        .onHover { hovered = $0 }
    }
}
