import AppKit
import SwiftUI

// MARK: - Adaptive Color Helper

extension NSColor {
    static func hex(_ rgb: UInt32, alpha: Double = 1.0) -> NSColor {
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

extension Color {
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        })
    }
}

// MARK: - Semantic Palette

enum SololabPalette {
    // Surfaces
    static let canvas = Color.adaptive(
        light: .hex(0xF8F8F7),
        dark: .hex(0x131315)
    )

    static let canvasElevated = Color.adaptive(
        light: .hex(0xFFFFFF),
        dark: .hex(0x1B1B1E)
    )

    static let surfaceSubtle = Color.adaptive(
        light: .hex(0xF2F2F0),
        dark: .hex(0x1F1F23)
    )

    static let surfaceHover = Color.adaptive(
        light: .hex(0x000000, alpha: 0.045),
        dark: .hex(0xFFFFFF, alpha: 0.06)
    )

    static let surfaceActive = Color.adaptive(
        light: .hex(0x000000, alpha: 0.075),
        dark: .hex(0xFFFFFF, alpha: 0.105)
    )

    static let composerBackground = Color.adaptive(
        light: .hex(0xFFFFFF, alpha: 0.92),
        dark: .hex(0x1E1E22, alpha: 0.90)
    )

    static let codeBlockBackground = Color.adaptive(
        light: .hex(0xF4F4F2),
        dark: .hex(0x161619)
    )

    // Borders & Rim Lights
    static let hairline = Color.adaptive(
        light: .hex(0x000000, alpha: 0.075),
        dark: .hex(0xFFFFFF, alpha: 0.08)
    )

    static let hairlineStrong = Color.adaptive(
        light: .hex(0x000000, alpha: 0.13),
        dark: .hex(0xFFFFFF, alpha: 0.14)
    )

    static let specularTop = Color.adaptive(
        light: .hex(0xFFFFFF, alpha: 0.9),
        dark: .hex(0xFFFFFF, alpha: 0.12)
    )

    // Typography
    static let inkPrimary = Color.adaptive(
        light: .hex(0x161618),
        dark: .hex(0xF3F3F5)
    )

    static let inkSecondary = Color.adaptive(
        light: .hex(0x57575C),
        dark: .hex(0x9E9EA7)
    )

    static let inkTertiary = Color.adaptive(
        light: .hex(0x8A8A91),
        dark: .hex(0x6C6C75)
    )

    // User Message Bubble
    static let userBubble = Color.adaptive(
        light: .hex(0x1C1C1F),
        dark: .hex(0x2B2B31)
    )

    static let userBubbleInk = Color.adaptive(
        light: .hex(0xFAFAFA),
        dark: .hex(0xF5F5F7)
    )

    // Status Semantics
    static let statusRunning = Color.adaptive(
        light: .hex(0x2563EB),
        dark: .hex(0x60A5FA)
    )

    static let statusSuccess = Color.adaptive(
        light: .hex(0x15803D),
        dark: .hex(0x4ADE80)
    )

    static let statusApproval = Color.adaptive(
        light: .hex(0xB45309),
        dark: .hex(0xFBBF24)
    )

    static let statusError = Color.adaptive(
        light: .hex(0xDC2626),
        dark: .hex(0xF87171)
    )

    static let approvalSurface = Color.adaptive(
        light: .hex(0xFFFBEB),
        dark: .hex(0x2A2213)
    )

    static let approvalBorder = Color.adaptive(
        light: .hex(0xD97706, alpha: 0.28),
        dark: .hex(0xF59E0B, alpha: 0.34)
    )

    // Shadows
    static let ambientShadow = Color.adaptive(
        light: .hex(0x000000, alpha: 0.06),
        dark: .hex(0x000000, alpha: 0.35)
    )

    static let elevatedShadow = Color.adaptive(
        light: .hex(0x000000, alpha: 0.10),
        dark: .hex(0x000000, alpha: 0.50)
    )
}

// MARK: - Calibrated Agent Accent Tokens

enum AgentAccent: String, CaseIterable, Codable, Identifiable, Sendable {
    case amber
    case emerald
    case cerulean
    case indigo
    case rose
    case graphite

    var id: String { rawValue }

    var label: String {
        switch self {
        case .amber: return "Terracotta"
        case .emerald: return "Emerald"
        case .cerulean: return "Cerulean"
        case .indigo: return "Indigo"
        case .rose: return "Rose"
        case .graphite: return "Graphite"
        }
    }

    var color: Color {
        switch self {
        case .amber:
            return Color.adaptive(light: .hex(0xC25E28), dark: .hex(0xE88B57))
        case .emerald:
            return Color.adaptive(light: .hex(0x1F7A5A), dark: .hex(0x4CC298))
        case .cerulean:
            return Color.adaptive(light: .hex(0x2563EB), dark: .hex(0x6CA2FF))
        case .indigo:
            return Color.adaptive(light: .hex(0x5B52C6), dark: .hex(0x948DF2))
        case .rose:
            return Color.adaptive(light: .hex(0xC0395B), dark: .hex(0xEA7390))
        case .graphite:
            return Color.adaptive(light: .hex(0x4B5563), dark: .hex(0x9CA3AF))
        }
    }

    var softFill: Color {
        color.opacity(0.12)
    }

    var subtleBorder: Color {
        color.opacity(0.24)
    }
}

// MARK: - Appearance Preference

enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Optical Typography

enum SololabType {
    static let windowTitle = Font.system(size: 13.5, weight: .semibold, design: .default)
    static let sectionHeader = Font.system(size: 11, weight: .semibold, design: .default)
    static let cardTitle = Font.system(size: 13.5, weight: .semibold, design: .default)
    static let body = Font.system(size: 13.5, weight: .regular, design: .default)
    static let bodyMedium = Font.system(size: 13.5, weight: .medium, design: .default)
    static let caption = Font.system(size: 11.5, weight: .medium, design: .default)
    static let micro = Font.system(size: 10.5, weight: .medium, design: .default)
    static let mono = Font.system(size: 12, weight: .regular, design: .monospaced)
    static let monoSmall = Font.system(size: 11, weight: .medium, design: .monospaced)
}

// MARK: - Concentric Radii & Spacing

enum SololabMetrics {
    static let sidebarWidth: CGFloat = 248
    static let inspectorWidth: CGFloat = 304
    static let cardRadius: CGFloat = 14
    static let innerRadius: CGFloat = 10
    static let pillRadius: CGFloat = 8
    static let composerRadius: CGFloat = 18
}

// MARK: - Native macOS Material Backing

struct NativeVisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .followsWindowActiveState

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}
