import AppKit
import Foundation
import Observation
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum SendShortcut: String, CaseIterable, Identifiable, Sendable {
    case returnKey
    case commandReturn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .returnKey: "Return 发送（⇧Return 换行）"
        case .commandReturn: "⌘Return 发送（Return 换行）"
        }
    }
}

enum UserAvatarPreset: String, CaseIterable, Identifiable, Sendable {
    case person
    case terminal
    case developer
    case cat
    case dog
    case hare
    case bird
    case eyeglasses
    case customImage

    var id: String { rawValue }

    static var builtInPresets: [UserAvatarPreset] {
        allCases.filter { $0 != .customImage }
    }

    var title: String {
        switch self {
        case .person: "默认"
        case .terminal: "终端"
        case .developer: "代码"
        case .cat: "猫咪"
        case .dog: "小狗"
        case .hare: "兔子"
        case .bird: "飞鸟"
        case .eyeglasses: "学者"
        case .customImage: "自定义图片"
        }
    }

    var symbolName: String {
        switch self {
        case .person: "person.fill"
        case .terminal: "terminal.fill"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .cat: "cat.fill"
        case .dog: "dog.fill"
        case .hare: "hare.fill"
        case .bird: "bird.fill"
        case .eyeglasses: "eyeglasses"
        case .customImage: "photo"
        }
    }
}

enum UserMessageColorMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .custom: "自己选择"
        }
    }
}

struct UserMessageColorSwatch: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let hex: String

    static let presets: [UserMessageColorSwatch] = [
        UserMessageColorSwatch(id: "blue", title: "蓝色", hex: "#0A7AFF"),
        UserMessageColorSwatch(id: "purple", title: "紫色", hex: "#5E5CE6"),
        UserMessageColorSwatch(id: "pink", title: "粉色", hex: "#DE5B82"),
        UserMessageColorSwatch(id: "red", title: "红色", hex: "#E03E3E"),
        UserMessageColorSwatch(id: "orange", title: "橙色", hex: "#E06D36"),
        UserMessageColorSwatch(id: "yellow", title: "黄色", hex: "#D99B00"),
        UserMessageColorSwatch(id: "green", title: "绿色", hex: "#1E9E5A"),
        UserMessageColorSwatch(id: "gray", title: "石墨灰", hex: "#8E8E93")
    ]
}

extension Agent {
    var acpEntryCommand: String {
        switch self {
        case .agy: "agy acp"
        case .codex: "codex-acp"
        case .grok: "grok agent stdio"
        case .pi: "pi-acp"
        }
    }

    var acpBinaryName: String {
        switch self {
        case .agy: "agy"
        case .codex: "codex-acp"
        case .grok: "grok"
        case .pi: "pi-acp"
        }
    }

    var isACPIntegrated: Bool {
        provider != nil
    }
}

@Observable @MainActor final class AppSettings {
    private enum Key {
        static let appearance = "settings.appearance.v1"
        static let defaultAgent = "settings.defaultAgent.v1"
        static let autoFollowOutput = "settings.autoFollowOutput.v1"
        static let sendShortcut = "settings.sendShortcut.v1"
        static let autoRefreshHistory = "settings.autoRefreshHistory.v1"
        static let userAvatarPreset = "settings.userAvatarPreset.v1"
        static let userAvatarCustomPath = "settings.userAvatarCustomPath.v1"
        static let userMessageColorMode = "settings.userMessageColorMode.v1"
        static let userMessageCustomHex = "settings.userMessageCustomHex.v1"
        static func executable(_ agent: Agent) -> String { "settings.executable.\(agent.rawValue).v1" }
        static func defaultModel(_ agent: Agent) -> String { "settings.defaultModel.\(agent.rawValue).v1" }
    }

    private let defaults: UserDefaults
    private let avatarStorageDirectory: URL

    var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    var defaultAgent: Agent {
        didSet {
            if defaultAgent.isACPIntegrated {
                defaults.set(defaultAgent.rawValue, forKey: Key.defaultAgent)
            }
        }
    }

    var autoFollowOutput: Bool {
        didSet { defaults.set(autoFollowOutput, forKey: Key.autoFollowOutput) }
    }

    var sendShortcut: SendShortcut {
        didSet { defaults.set(sendShortcut.rawValue, forKey: Key.sendShortcut) }
    }

    var autoRefreshHistory: Bool {
        didSet { defaults.set(autoRefreshHistory, forKey: Key.autoRefreshHistory) }
    }

    var userAvatarPreset: UserAvatarPreset {
        didSet { defaults.set(userAvatarPreset.rawValue, forKey: Key.userAvatarPreset) }
    }

    private(set) var customAvatarPath: String?
    private(set) var cachedCustomAvatarImage: NSImage?

    var userMessageColorMode: UserMessageColorMode {
        didSet { defaults.set(userMessageColorMode.rawValue, forKey: Key.userMessageColorMode) }
    }

    var userMessageCustomHex: String {
        didSet { defaults.set(userMessageCustomHex, forKey: Key.userMessageCustomHex) }
    }

    private(set) var customExecutablePaths: [Agent: String]
    private(set) var preferredModelIds: [Agent: String]

    var colorScheme: ColorScheme? {
        appearance.colorScheme
    }

    init(defaults: UserDefaults = .standard, avatarStorageDirectory: URL? = nil) {
        self.defaults = defaults
        self.avatarStorageDirectory = avatarStorageDirectory
            ?? URL.applicationSupportDirectory.appending(path: "Sololab", directoryHint: .isDirectory)
        self.appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        let savedAgent = defaults.string(forKey: Key.defaultAgent).flatMap(Agent.init(rawValue:))
        self.defaultAgent = (savedAgent?.isACPIntegrated == true ? savedAgent : nil) ?? .agy
        self.autoFollowOutput = defaults.object(forKey: Key.autoFollowOutput) as? Bool ?? true
        self.sendShortcut = defaults.string(forKey: Key.sendShortcut).flatMap(SendShortcut.init(rawValue:)) ?? .returnKey
        self.autoRefreshHistory = defaults.object(forKey: Key.autoRefreshHistory) as? Bool ?? true

        let savedAvatarPath = defaults.string(forKey: Key.userAvatarCustomPath)
        let loadedAvatarImage: NSImage? = {
            guard let savedAvatarPath, FileManager.default.fileExists(atPath: savedAvatarPath) else {
                return nil
            }
            return NSImage(contentsOfFile: savedAvatarPath)
        }()
        self.customAvatarPath = savedAvatarPath
        self.cachedCustomAvatarImage = loadedAvatarImage

        let loadedPreset = defaults.string(forKey: Key.userAvatarPreset).flatMap(UserAvatarPreset.init(rawValue:)) ?? .person
        if loadedPreset == .customImage && loadedAvatarImage == nil {
            self.userAvatarPreset = .person
        } else {
            self.userAvatarPreset = loadedPreset
        }

        self.userMessageColorMode = defaults.string(forKey: Key.userMessageColorMode)
            .flatMap(UserMessageColorMode.init(rawValue:)) ?? .system
        self.userMessageCustomHex = Self.normalizeHex(defaults.string(forKey: Key.userMessageCustomHex) ?? "") ?? "#0A7AFF"

        var paths: [Agent: String] = [:]
        var models: [Agent: String] = [:]
        for agent in Agent.allCases {
            if let saved = defaults.string(forKey: Key.executable(agent)), !saved.isEmpty {
                paths[agent] = saved
            }
            if let modelId = defaults.string(forKey: Key.defaultModel(agent)), !modelId.isEmpty {
                models[agent] = modelId
            }
        }
        self.customExecutablePaths = paths
        self.preferredModelIds = models
    }

    // MARK: - User Avatar Management

    @discardableResult
    func importCustomAvatar(from sourceURL: URL) -> Bool {
        guard let sourceImage = NSImage(contentsOf: sourceURL) else { return false }
        let targetPixelSize = 256
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetPixelSize,
            pixelsHigh: targetPixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }

        let srcSize = sourceImage.size
        guard srcSize.width > 0, srcSize.height > 0 else { return false }
        let scale = max(CGFloat(targetPixelSize) / srcSize.width, CGFloat(targetPixelSize) / srcSize.height)
        let drawWidth = srcSize.width * scale
        let drawHeight = srcSize.height * scale
        let drawRect = NSRect(
            x: (CGFloat(targetPixelSize) - drawWidth) * 0.5,
            y: (CGFloat(targetPixelSize) - drawHeight) * 0.5,
            width: drawWidth,
            height: drawHeight
        )

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        sourceImage.draw(in: drawRect, from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = bitmap.representation(using: .png, properties: [:]) else { return false }
        do {
            try FileManager.default.createDirectory(at: avatarStorageDirectory, withIntermediateDirectories: true)
            let destURL = avatarStorageDirectory.appendingPathComponent("user-avatar.png")
            try pngData.write(to: destURL, options: .atomic)
            customAvatarPath = destURL.path
            defaults.set(destURL.path, forKey: Key.userAvatarCustomPath)
            cachedCustomAvatarImage = NSImage(data: pngData)
            userAvatarPreset = .customImage
            return true
        } catch {
            return false
        }
    }

    func resetCustomAvatar() {
        if let path = customAvatarPath {
            try? FileManager.default.removeItem(atPath: path)
        }
        customAvatarPath = nil
        cachedCustomAvatarImage = nil
        defaults.removeObject(forKey: Key.userAvatarCustomPath)
        if userAvatarPreset == .customImage {
            userAvatarPreset = .person
        }
    }

    // MARK: - Dynamic User Message & Avatar Theme Colors (AppKit Light/Dark Safe)

    static var systemAccentBubbleBackground: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
            return accent.withAlphaComponent(isDark ? 0.22 : 0.14)
        })
    }

    static var systemAccentAvatarBackground: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
            return accent.withAlphaComponent(isDark ? 0.28 : 0.18)
        })
    }

    var resolvedUserMessageBackground: Color {
        switch userMessageColorMode {
        case .system:
            return Self.systemAccentBubbleBackground
        case .custom:
            let rgb = Self.parseHexRGB(userMessageCustomHex) ?? (0.0392, 0.4784, 1.0)
            return Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: isDark ? 0.24 : 0.16)
            })
        }
    }

    var resolvedUserAvatarBackground: Color {
        switch userMessageColorMode {
        case .system:
            return Self.systemAccentAvatarBackground
        case .custom:
            let rgb = Self.parseHexRGB(userMessageCustomHex) ?? (0.0392, 0.4784, 1.0)
            return Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: isDark ? 0.30 : 0.20)
            })
        }
    }

    var customMessagePickerColor: Color {
        get {
            let rgb = Self.parseHexRGB(userMessageCustomHex) ?? (0.0392, 0.4784, 1.0)
            return Color(nsColor: NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0))
        }
        set {
            if let srgb = NSColor(newValue).usingColorSpace(.sRGB) {
                let r = Int(round(min(1, max(0, srgb.redComponent)) * 255))
                let g = Int(round(min(1, max(0, srgb.greenComponent)) * 255))
                let b = Int(round(min(1, max(0, srgb.blueComponent)) * 255))
                userMessageCustomHex = String(format: "#%02X%02X%02X", r, g, b)
            }
        }
    }

    static func swatchPreviewColor(hex: String) -> Color {
        let rgb = parseHexRGB(hex) ?? (0.5, 0.5, 0.5)
        return Color(nsColor: NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0))
    }

    private static func normalizeHex(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, UInt64(cleaned, radix: 16) != nil else { return nil }
        return "#\(cleaned)"
    }

    private static func parseHexRGB(_ hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let normalized = normalizeHex(hex) else { return nil }
        let digits = String(normalized.dropFirst())
        guard let val = UInt64(digits, radix: 16) else { return nil }
        return (
            CGFloat((val >> 16) & 0xFF) / 255.0,
            CGFloat((val >> 8) & 0xFF) / 255.0,
            CGFloat(val & 0xFF) / 255.0
        )
    }

    // MARK: - CLI & Model Preferences

    func defaultModelId(for agent: Agent) -> String? {
        guard let raw = preferredModelIds[agent]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    func setDefaultModelId(_ modelId: String?, for agent: Agent) {
        let trimmed = modelId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            preferredModelIds.removeValue(forKey: agent)
            defaults.removeObject(forKey: Key.defaultModel(agent))
        } else {
            preferredModelIds[agent] = trimmed
            defaults.set(trimmed, forKey: Key.defaultModel(agent))
        }
    }

    func toggleAppearance(from current: ColorScheme) {
        appearance = current == .light ? .dark : .light
    }

    func customExecutablePath(for agent: Agent) -> String? {
        guard let raw = customExecutablePaths[agent]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    func setCustomExecutablePath(_ path: String?, for agent: Agent) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            customExecutablePaths.removeValue(forKey: agent)
            defaults.removeObject(forKey: Key.executable(agent))
        } else {
            customExecutablePaths[agent] = trimmed
            defaults.set(trimmed, forKey: Key.executable(agent))
        }
    }

    func executableURL(for agent: Agent) -> URL? {
        guard let custom = customExecutablePath(for: agent) else { return nil }
        return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
    }

    /// Inspects the local filesystem for a configured or PATH-available ACP binary without launching any non-ACP command.
    func locateExecutable(for agent: Agent) -> (path: String, isCustom: Bool, exists: Bool) {
        let fm = FileManager.default
        if let custom = customExecutablePath(for: agent) {
            let expanded = (custom as NSString).expandingTildeInPath
            return (expanded, true, fm.isExecutableFile(atPath: expanded))
        }

        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let home = NSHomeDirectory()
        let searchDirs = envPath.split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin", "\(home)/.local/share/sololab/bin"]

        var visited = Set<String>()
        for dir in searchDirs where visited.insert(dir).inserted {
            let candidate = (dir as NSString).appendingPathComponent(agent.acpBinaryName)
            if fm.isExecutableFile(atPath: candidate) {
                return (candidate, false, true)
            }
        }

        return (agent.acpBinaryName, false, false)
    }
}
