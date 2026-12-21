import SwiftUI

// MARK: - Apple Fluid Spring Presets

enum SololabMotion {
    /// Critically damped default UI spring — zero overshoot, immediate settling.
    static let snappy = Animation.spring(response: 0.24, dampingFraction: 1.0)

    /// Fluid layout morph for mode switching, inspector slide, pane split.
    static let fluid = Animation.spring(response: 0.34, dampingFraction: 0.94)

    /// Tactile press / pill bounce — subtle liveliness for direct manipulation.
    static let tactile = Animation.spring(response: 0.20, dampingFraction: 0.84)

    /// Gentle elevation for modals, focus expansion, and spatial transitions.
    static let gentle = Animation.spring(response: 0.42, dampingFraction: 1.0)

    /// Subtle crossfade for reduced-motion fallback.
    static let reduced = Animation.easeOut(duration: 0.16)

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

// MARK: - Tactile Press Button Style

struct TactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    var cornerRadius: CGFloat = 8
    var hoverFill: Color = SololabPalette.surfaceHover

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? SololabPalette.surfaceActive : (isHovered ? hoverFill : .clear))
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .animation(SololabMotion.resolve(SololabMotion.tactile, reduceMotion: reduceMotion), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

struct TactilePillButtonStyle: ButtonStyle {
    var fill: Color = SololabPalette.surfaceSubtle
    var foreground: Color = SololabPalette.inkPrimary
    var border: Color = SololabPalette.hairline
    var pressedScale: CGFloat = 0.97

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(isHovered ? SololabPalette.surfaceHover : .clear)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(border, lineWidth: 1)
                    )
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .animation(SololabMotion.resolve(SololabMotion.tactile, reduceMotion: reduceMotion), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Elevated Craft Surface Modifier

struct CraftCardModifier: ViewModifier {
    var cornerRadius: CGFloat = SololabMetrics.cardRadius
    var isSelected: Bool = false
    var accent: Color = SololabPalette.hairlineStrong
    var isHoverable: Bool = false

    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(SololabPalette.canvasElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                isSelected ? accent.opacity(0.65) : (isHovered && isHoverable ? SololabPalette.hairlineStrong : SololabPalette.hairline),
                                lineWidth: isSelected ? 1.25 : 1
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [SololabPalette.specularTop, .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.75
                            )
                            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    )
            )
            .shadow(
                color: isHovered && isHoverable ? SololabPalette.elevatedShadow : SololabPalette.ambientShadow,
                radius: isHovered && isHoverable ? 14 : 8,
                x: 0,
                y: isHovered && isHoverable ? 6 : 3
            )
            .onHover { hovering in
                guard isHoverable else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    isHovered = hovering
                }
            }
    }
}

extension View {
    func craftCard(
        cornerRadius: CGFloat = SololabMetrics.cardRadius,
        isSelected: Bool = false,
        accent: Color = SololabPalette.hairlineStrong,
        isHoverable: Bool = false
    ) -> some View {
        modifier(CraftCardModifier(cornerRadius: cornerRadius, isSelected: isSelected, accent: accent, isHoverable: isHoverable))
    }
}

// MARK: - Live Breathing Status Dot

struct BreathingStatusDot: View {
    let color: Color
    let isPulsing: Bool
    var size: CGFloat = 7

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isPulsing && !reduceMotion {
                Circle()
                    .fill(color.opacity(0.32))
                    .frame(width: size * 2.3, height: size * 2.3)
                    .scaleEffect(pulse ? 1.18 : 0.72)
                    .opacity(pulse ? 0.0 : 0.75)
                    .animation(
                        .easeOut(duration: 1.45).repeatForever(autoreverses: false),
                        value: pulse
                    )
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .onAppear {
            if isPulsing { pulse = true }
        }
        .onChange(of: isPulsing) { _, active in
            pulse = active
        }
    }
}

// MARK: - Subtle Shimmer Label for Thinking State

struct ShimmerText: View {
    let text: String
    let isActive: Bool
    var font: Font = SololabType.caption
    var baseColor: Color = SololabPalette.inkSecondary

    @State private var phase: CGFloat = -0.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(baseColor)
            .overlay {
                if isActive && !reduceMotion {
                    GeometryReader { proxy in
                        let width = max(proxy.size.width, 40)
                        LinearGradient(
                            colors: [.clear, SololabPalette.inkPrimary.opacity(0.75), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: width * 0.55)
                        .offset(x: phase * width * 1.6)
                        .onAppear {
                            phase = -0.6
                            withAnimation(.linear(duration: 1.55).repeatForever(autoreverses: false)) {
                                phase = 1.15
                            }
                        }
                    }
                    .mask(Text(text).font(font))
                }
            }
    }
}

// MARK: - Scroll Edge Soft Fade

struct ScrollEdgeFade: View {
    enum EdgeDirection {
        case top
        case bottom
    }

    let direction: EdgeDirection
    var height: CGFloat = 28

    var body: some View {
        LinearGradient(
            colors: direction == .top
                ? [SololabPalette.canvas, SololabPalette.canvas.opacity(0)]
                : [SololabPalette.canvas.opacity(0), SololabPalette.canvas],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
    }
}
