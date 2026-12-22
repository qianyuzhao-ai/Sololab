import Foundation
import SwiftUI

struct WhenNotToUse: Sendable, Codable, Equatable {
    let when: String
    let why: String
    let instead: String
}

struct MaxPerViewLimit: Sendable, Codable, Equatable {
    let prop: String
    let value: String
    let max: Int
}

struct ComponentLimits: Sendable, Codable, Equatable {
    var maxLabelChars: Int?
    var maxPerView: MaxPerViewLimit?

    init(maxLabelChars: Int? = nil, maxPerView: MaxPerViewLimit? = nil) {
        self.maxLabelChars = maxLabelChars
        self.maxPerView = maxPerView
    }
}

struct ComponentMeta: Sendable, Codable, Equatable {
    let component: String
    let whenNotToUse: [WhenNotToUse]
    var limits: ComponentLimits
    var aliases: [String]
    var replaces: [String]
    var allowedModifiers: [String]?
    let example: String

    init(
        component: String,
        whenNotToUse: [WhenNotToUse],
        limits: ComponentLimits = .init(),
        aliases: [String] = [],
        replaces: [String] = [],
        allowedModifiers: [String]? = nil,
        example: String
    ) {
        self.component = component
        self.whenNotToUse = whenNotToUse
        self.limits = limits
        self.aliases = aliases
        self.replaces = replaces
        self.allowedModifiers = allowedModifiers
        self.example = example
    }

    static let all: [ComponentMeta] = [
        .iconButton,
        .actionButton,
        .agentBadge,
        .searchField,
        .contextPill,
        .settingRow,
        .sidebarRow
    ]
}

struct DSPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed && reduceMotion ? 0.82 : 1.0)
            .animation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
