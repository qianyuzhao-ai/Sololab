import SololabCore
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
    case customImage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .person: "默认"
        case .customImage: "自定义图片"
        }
    }

    var symbolName: String {
        switch self {
        case .person: "person.fill"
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
        static let rightPresented = "settings.rightSidebar.presented.v1"
        static let conversationSplitWidth = "settings.rightWorkbench.chatWidth.v1"
        static let embeddedTreeWidth = "settings.rightWorkbench.treeWidth.v1"
        static let embeddedTreePresented = "settings.rightWorkbench.treePresented.v1"
        static let showHiddenFiles = "settings.rightSidebar.showHidden.v1"
        static let autoFollowOutput = "settings.autoFollowOutput.v1"
        static let sendShortcut = "settings.sendShortcut.v1"
        static let autoRefreshHistory = "settings.autoRefreshHistory.v1"
        static let userAvatarPreset = "settings.userAvatarPreset.v1"
        static let userAvatarCustomPath = "settings.userAvatarCustomPath.v1"
        static let userMessageColorMode = "settings.userMessageColorMode.v1"
        static let userMessageCustomHex = "settings.userMessageCustomHex.v1"
        static let notificationsEnabled = "settings.notificationsEnabled.v1"
        static let notifyOnReplyComplete = "settings.notifyOnReplyComplete.v1"
        static let notifyOnActionRequired = "settings.notifyOnActionRequired.v1"
        static let notifyOnlyWhenInactive = "settings.notifyOnlyWhenInactive.v1"
        static let notificationSoundEnabled = "settings.notificationSoundEnabled.v1"
        static let voiceInputEnabled = "settings.voice.enabled.v1"
        static let voiceTranscriptionMode = "settings.voice.mode.v1"
        static let voiceLanguagePreset = "settings.voice.languagePreset.v1"
        static let voiceCustomLanguages = "settings.voice.customLanguages.v1"
        static let voiceCustomVocabularyText = "settings.voice.customVocabulary.v1"
        static let voiceAutoIncludeWorkspaceTerms = "settings.voice.autoWorkspaceTerms.v1"
        static let voiceMicrophoneUID = "settings.voice.microphoneUID.v1"
        static let voiceAutoDismissDelay = "settings.voice.autoDismissDelay.v1"
        static let voiceSoundFeedbackEnabled = "settings.voice.soundFeedback.v1"
        static let screenshotTranslationEnabled = "settings.screenshot.translationEnabled.v1"
        static let screenshotTargetLanguage = "settings.screenshot.targetLanguage.v1"
        static let screenshotTranslationDisplayMode = "settings.screenshot.translationDisplayMode.v1"
        static let screenshotPreserveTermsText = "settings.screenshot.preserveTerms.v1"
        static let screenshotShowComposerButton = "settings.screenshot.showComposerButton.v1"
        static let screenshotGlobalHotkeysEnabled = "settings.screenshot.globalHotkeysEnabled.v1"
        static let screenshotHideMainWindowOnToolbarTrigger = "settings.screenshot.hideMainWindowOnToolbarTrigger.v1"
        static let screenshotCopyWhenAttaching = "settings.screenshot.copyWhenAttaching.v1"
        static let screenshotRedactionStyle = "settings.screenshot.redactionStyle.v1"
        static let screenshotSaveDirectoryPath = "settings.screenshot.saveDirectoryPath.v1"
        static func executable(_ agent: Agent) -> String { "settings.executable.\(agent.rawValue).v1" }
        static func favorites(_ agent: Agent) -> String { "settings.modelFavorites.\(agent.rawValue).v1" }
        static func recent(_ agent: Agent) -> String { "settings.recentModels.\(agent.rawValue).v1" }
        static func defaultModel(_ agent: Agent) -> String { "settings.defaultModel.\(agent.rawValue).v1" }
        static func defaultThoughtLevel(_ agent: Agent) -> String { "settings.defaultThoughtLevel.\(agent.rawValue).v1" }
        static func defaultSpeed(_ agent: Agent) -> String { "settings.defaultSpeed.\(agent.rawValue).v1" }
        static func defaultMode(_ agent: Agent) -> String { "settings.defaultMode.\(agent.rawValue).v1" }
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

    var isRightSidebarPresented: Bool {
        didSet { defaults.set(isRightSidebarPresented, forKey: Key.rightPresented) }
    }

    private var storedConversationSplitWidth: CGFloat
    var conversationSplitWidth: CGFloat {
        get { storedConversationSplitWidth }
        set {
            storedConversationSplitWidth = RightSidebarLayout.clampedConversationWidth(newValue)
            defaults.set(Double(storedConversationSplitWidth), forKey: Key.conversationSplitWidth)
        }
    }

    private var storedEmbeddedTreeWidth: CGFloat
    var embeddedTreeWidth: CGFloat {
        get { storedEmbeddedTreeWidth }
        set {
            storedEmbeddedTreeWidth = RightSidebarLayout.clampedEmbeddedTreeWidth(newValue)
            defaults.set(Double(storedEmbeddedTreeWidth), forKey: Key.embeddedTreeWidth)
        }
    }

    var isEmbeddedTreePresented: Bool {
        didSet { defaults.set(isEmbeddedTreePresented, forKey: Key.embeddedTreePresented) }
    }

    var showHiddenWorkspaceFiles: Bool {
        didSet { defaults.set(showHiddenWorkspaceFiles, forKey: Key.showHiddenFiles) }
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

    var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Key.notificationsEnabled) }
    }

    var notifyOnReplyComplete: Bool {
        didSet { defaults.set(notifyOnReplyComplete, forKey: Key.notifyOnReplyComplete) }
    }

    var notifyOnActionRequired: Bool {
        didSet { defaults.set(notifyOnActionRequired, forKey: Key.notifyOnActionRequired) }
    }

    var notifyOnlyWhenInactive: Bool {
        didSet { defaults.set(notifyOnlyWhenInactive, forKey: Key.notifyOnlyWhenInactive) }
    }

    var notificationSoundEnabled: Bool {
        didSet { defaults.set(notificationSoundEnabled, forKey: Key.notificationSoundEnabled) }
    }

    var voiceInputEnabled: Bool {
        didSet { defaults.set(voiceInputEnabled, forKey: Key.voiceInputEnabled) }
    }

    var voiceTranscriptionMode: VoiceTranscriptionMode {
        didSet { defaults.set(voiceTranscriptionMode.rawValue, forKey: Key.voiceTranscriptionMode) }
    }

    var voiceLanguagePreset: VoiceLanguagePreset {
        didSet { defaults.set(voiceLanguagePreset.rawValue, forKey: Key.voiceLanguagePreset) }
    }

    var voiceCustomLanguages: String {
        didSet { defaults.set(voiceCustomLanguages, forKey: Key.voiceCustomLanguages) }
    }

    var voiceCustomVocabularyText: String {
        didSet { defaults.set(voiceCustomVocabularyText, forKey: Key.voiceCustomVocabularyText) }
    }

    var voiceAutoIncludeWorkspaceTerms: Bool {
        didSet { defaults.set(voiceAutoIncludeWorkspaceTerms, forKey: Key.voiceAutoIncludeWorkspaceTerms) }
    }

    var voiceMicrophoneUID: String {
        didSet { defaults.set(voiceMicrophoneUID, forKey: Key.voiceMicrophoneUID) }
    }

    var voiceAutoDismissDelay: VoiceAutoDismissDelay {
        didSet { defaults.set(voiceAutoDismissDelay.rawValue, forKey: Key.voiceAutoDismissDelay) }
    }

    var voiceSoundFeedbackEnabled: Bool {
        didSet { defaults.set(voiceSoundFeedbackEnabled, forKey: Key.voiceSoundFeedbackEnabled) }
    }

    var screenshotTranslationEnabled: Bool {
        didSet { defaults.set(screenshotTranslationEnabled, forKey: Key.screenshotTranslationEnabled) }
    }

    var screenshotTargetLanguage: ScreenshotTranslationLanguage {
        didSet { defaults.set(screenshotTargetLanguage.rawValue, forKey: Key.screenshotTargetLanguage) }
    }

    var screenshotTranslationDisplayMode: ScreenshotTranslationDisplayMode {
        didSet { defaults.set(screenshotTranslationDisplayMode.rawValue, forKey: Key.screenshotTranslationDisplayMode) }
    }

    var screenshotPreserveTermsText: String {
        didSet { defaults.set(screenshotPreserveTermsText, forKey: Key.screenshotPreserveTermsText) }
    }

    var screenshotShowComposerButton: Bool {
        didSet { defaults.set(screenshotShowComposerButton, forKey: Key.screenshotShowComposerButton) }
    }

    var screenshotGlobalHotkeysEnabled: Bool {
        didSet { defaults.set(screenshotGlobalHotkeysEnabled, forKey: Key.screenshotGlobalHotkeysEnabled) }
    }

    var screenshotHideMainWindowOnToolbarTrigger: Bool {
        didSet { defaults.set(screenshotHideMainWindowOnToolbarTrigger, forKey: Key.screenshotHideMainWindowOnToolbarTrigger) }
    }

    var screenshotCopyWhenAttaching: Bool {
        didSet { defaults.set(screenshotCopyWhenAttaching, forKey: Key.screenshotCopyWhenAttaching) }
    }

    var screenshotRedactionStyle: ScreenshotRedactionStyle {
        didSet { defaults.set(screenshotRedactionStyle.rawValue, forKey: Key.screenshotRedactionStyle) }
    }

    var screenshotSaveDirectoryPath: String {
        didSet { defaults.set(screenshotSaveDirectoryPath, forKey: Key.screenshotSaveDirectoryPath) }
    }

    var resolvedScreenshotSaveDirectory: URL {
        let trimmed = screenshotSaveDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath, isDirectory: true)
        }
        return URL.desktopDirectory
    }

    var parsedScreenshotPreserveTerms: [String] {
        screenshotPreserveTermsText
            .components(separatedBy: CharacterSet(charactersIn: ",，\n\r;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    let shortcuts: ShortcutRegistry

    private(set) var customExecutablePaths: [Agent: String]
    private(set) var favoriteModelIds: [Agent: [String]] = [:]
    private(set) var recentModelIds: [Agent: [String]] = [:]
    private(set) var preferredModelIds: [Agent: String]
    private(set) var preferredThoughtLevels: [Agent: String]
    private(set) var preferredSpeeds: [Agent: String]
    private(set) var preferredModeIds: [Agent: String]

    var hasCustomAvatar: Bool {
        userAvatarPreset == .customImage && cachedCustomAvatarImage != nil
    }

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
        self.isRightSidebarPresented = defaults.bool(forKey: Key.rightPresented)
        self.storedConversationSplitWidth = RightSidebarLayout.clampedConversationWidth(
            defaults.object(forKey: Key.conversationSplitWidth) as? Double ?? DS.Size.conversationSplitDefaultWidth
        )
        self.storedEmbeddedTreeWidth = RightSidebarLayout.clampedEmbeddedTreeWidth(
            defaults.object(forKey: Key.embeddedTreeWidth) as? Double ?? DS.Size.embeddedTreeWidth
        )
        self.isEmbeddedTreePresented = defaults.object(forKey: Key.embeddedTreePresented) as? Bool ?? true
        self.showHiddenWorkspaceFiles = defaults.bool(forKey: Key.showHiddenFiles)
        self.autoFollowOutput = defaults.object(forKey: Key.autoFollowOutput) as? Bool ?? true
        self.sendShortcut = defaults.string(forKey: Key.sendShortcut).flatMap(SendShortcut.init(rawValue:)) ?? .returnKey
        self.autoRefreshHistory = defaults.object(forKey: Key.autoRefreshHistory) as? Bool ?? true
        self.notificationsEnabled = defaults.object(forKey: Key.notificationsEnabled) as? Bool ?? true
        self.notifyOnReplyComplete = defaults.object(forKey: Key.notifyOnReplyComplete) as? Bool ?? true
        self.notifyOnActionRequired = defaults.object(forKey: Key.notifyOnActionRequired) as? Bool ?? true
        self.notifyOnlyWhenInactive = defaults.object(forKey: Key.notifyOnlyWhenInactive) as? Bool ?? true
        self.notificationSoundEnabled = defaults.object(forKey: Key.notificationSoundEnabled) as? Bool ?? true
        self.voiceInputEnabled = defaults.object(forKey: Key.voiceInputEnabled) as? Bool ?? true
        self.voiceTranscriptionMode = defaults.string(forKey: Key.voiceTranscriptionMode)
            .flatMap(VoiceTranscriptionMode.init(rawValue:)) ?? .smart
        self.voiceLanguagePreset = defaults.string(forKey: Key.voiceLanguagePreset)
            .flatMap(VoiceLanguagePreset.init(rawValue:)) ?? .auto
        self.voiceCustomLanguages = defaults.string(forKey: Key.voiceCustomLanguages) ?? ""
        self.voiceCustomVocabularyText = defaults.string(forKey: Key.voiceCustomVocabularyText) ?? ""
        self.voiceAutoIncludeWorkspaceTerms = defaults.object(forKey: Key.voiceAutoIncludeWorkspaceTerms) as? Bool ?? true
        self.voiceMicrophoneUID = defaults.string(forKey: Key.voiceMicrophoneUID) ?? ""
        self.voiceAutoDismissDelay = defaults.string(forKey: Key.voiceAutoDismissDelay)
            .flatMap(VoiceAutoDismissDelay.init(rawValue:)) ?? .manual
        self.voiceSoundFeedbackEnabled = defaults.object(forKey: Key.voiceSoundFeedbackEnabled) as? Bool ?? false
        self.screenshotTranslationEnabled = defaults.object(forKey: Key.screenshotTranslationEnabled) as? Bool ?? true
        self.screenshotTargetLanguage = defaults.string(forKey: Key.screenshotTargetLanguage)
            .flatMap(ScreenshotTranslationLanguage.init(rawValue:)) ?? .simplifiedChinese
        self.screenshotTranslationDisplayMode = defaults.string(forKey: Key.screenshotTranslationDisplayMode)
            .flatMap(ScreenshotTranslationDisplayMode.init(rawValue:)) ?? .translationOnly
        self.screenshotPreserveTermsText = defaults.string(forKey: Key.screenshotPreserveTermsText) ?? ""
        self.screenshotShowComposerButton = defaults.object(forKey: Key.screenshotShowComposerButton) as? Bool ?? true
        self.screenshotGlobalHotkeysEnabled = defaults.object(forKey: Key.screenshotGlobalHotkeysEnabled) as? Bool ?? false
        self.screenshotHideMainWindowOnToolbarTrigger = defaults.object(forKey: Key.screenshotHideMainWindowOnToolbarTrigger) as? Bool ?? true
        self.screenshotCopyWhenAttaching = defaults.object(forKey: Key.screenshotCopyWhenAttaching) as? Bool ?? true
        self.screenshotRedactionStyle = defaults.string(forKey: Key.screenshotRedactionStyle)
            .flatMap(ScreenshotRedactionStyle.init(rawValue:)) ?? .mosaic
        self.screenshotSaveDirectoryPath = defaults.string(forKey: Key.screenshotSaveDirectoryPath) ?? ""
        self.shortcuts = ShortcutRegistry(defaults: defaults)

        let savedAvatarPath = defaults.string(forKey: Key.userAvatarCustomPath)
        let loadedAvatarImage: NSImage? = {
            guard let savedAvatarPath, FileManager.default.fileExists(atPath: savedAvatarPath) else {
                return nil
            }
            return NSImage(contentsOfFile: savedAvatarPath)
        }()
        self.customAvatarPath = loadedAvatarImage != nil ? savedAvatarPath : nil
        self.cachedCustomAvatarImage = loadedAvatarImage

        let loadedPreset = defaults.string(forKey: Key.userAvatarPreset).flatMap(UserAvatarPreset.init(rawValue:)) ?? .person
        if loadedPreset == .customImage && loadedAvatarImage == nil {
            self.userAvatarPreset = .person
        } else {
            self.userAvatarPreset = loadedPreset
        }

        self.userMessageColorMode = defaults.string(forKey: Key.userMessageColorMode)
            .flatMap(UserMessageColorMode.init(rawValue:)) ?? .system
        let savedHex = Self.normalizeHex(defaults.string(forKey: Key.userMessageCustomHex) ?? "")
        if let savedHex,
           UserMessageColorSwatch.presets.contains(where: { $0.hex.caseInsensitiveCompare(savedHex) == .orderedSame }) {
            self.userMessageCustomHex = savedHex
        } else {
            self.userMessageCustomHex = UserMessageColorSwatch.presets.first?.hex ?? "#0A7AFF"
        }

        var paths: [Agent: String] = [:]
        var models: [Agent: String] = [:]
        var thoughtLevels: [Agent: String] = [:]
        var speeds: [Agent: String] = [:]
        var modes: [Agent: String] = [:]
        for agent in Agent.allCases {
            if let saved = defaults.string(forKey: Key.executable(agent)), !saved.isEmpty {
                paths[agent] = saved
            }
            if let modelId = defaults.string(forKey: Key.defaultModel(agent)), !modelId.isEmpty {
                models[agent] = modelId
            }
            if let level = defaults.string(forKey: Key.defaultThoughtLevel(agent)), !level.isEmpty {
                thoughtLevels[agent] = level
            }
            if let speed = defaults.string(forKey: Key.defaultSpeed(agent)), !speed.isEmpty {
                speeds[agent] = speed
            }
            if let modeId = defaults.string(forKey: Key.defaultMode(agent)), !modeId.isEmpty {
                modes[agent] = modeId
            }
        }
        self.customExecutablePaths = paths
        self.preferredModelIds = models
        self.preferredThoughtLevels = thoughtLevels
        self.preferredSpeeds = speeds
        self.preferredModeIds = modes
        for agent in Agent.allCases {
            favoriteModelIds[agent] = defaults.stringArray(forKey: Key.favorites(agent)) ?? []
            recentModelIds[agent] = Array((defaults.stringArray(forKey: Key.recent(agent)) ?? []).prefix(5))
        }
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

    func toggleFavorite(_ id: String, for agent: Agent) {
        var ids = favoriteModelIds[agent] ?? []
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        favoriteModelIds[agent] = ids
        defaults.set(ids, forKey: Key.favorites(agent))
    }

    func updateRecentModels(for agent: Agent, available: [ModelOption], selecting id: String? = nil) {
        var remaining = Set(available.map(\.id))
        let candidates = (id.map { [$0] } ?? []) + (recentModelIds[agent] ?? [])
        let recent = Array(candidates.filter { remaining.remove($0) != nil }.prefix(5))
        guard recentModelIds[agent] != recent else { return }
        recentModelIds[agent] = recent
        defaults.set(recent, forKey: Key.recent(agent))
    }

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

    func defaultThoughtLevel(for agent: Agent) -> String? {
        guard let raw = preferredThoughtLevels[agent]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    func setDefaultThoughtLevel(_ level: String?, for agent: Agent) {
        let trimmed = level?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            preferredThoughtLevels.removeValue(forKey: agent)
            defaults.removeObject(forKey: Key.defaultThoughtLevel(agent))
        } else {
            preferredThoughtLevels[agent] = trimmed
            defaults.set(trimmed, forKey: Key.defaultThoughtLevel(agent))
        }
    }

    func defaultSpeed(for agent: Agent) -> String? {
        guard let raw = preferredSpeeds[agent]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    func setDefaultSpeed(_ speed: String?, for agent: Agent) {
        let trimmed = speed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            preferredSpeeds.removeValue(forKey: agent)
            defaults.removeObject(forKey: Key.defaultSpeed(agent))
        } else {
            preferredSpeeds[agent] = trimmed
            defaults.set(trimmed, forKey: Key.defaultSpeed(agent))
        }
    }

    func defaultModeId(for agent: Agent) -> String? {
        guard let raw = preferredModeIds[agent]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    func setDefaultModeId(_ modeId: String?, for agent: Agent) {
        let trimmed = modeId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            preferredModeIds.removeValue(forKey: agent)
            defaults.removeObject(forKey: Key.defaultMode(agent))
        } else {
            preferredModeIds[agent] = trimmed
            defaults.set(trimmed, forKey: Key.defaultMode(agent))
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

        let path = locateBinary(agent.acpBinaryName)
        return (path ?? agent.acpBinaryName, false, path != nil)
    }

    func locateBinary(_ name: String) -> String? {
        let fm = FileManager.default
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let home = NSHomeDirectory()
        let searchDirs = envPath.split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin", "\(home)/.local/share/sololab/bin"]

        var visited = Set<String>()
        for dir in searchDirs where dir.hasPrefix("/") && visited.insert(dir).inserted {
            let candidate = (dir as NSString).appendingPathComponent(name)
            var directory: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &directory), !directory.boolValue,
               fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    // MARK: - Voice Input Derived Configuration

    var resolvedVoiceLanguageCodes: [String] {
        voiceLanguagePreset.resolvedLanguageCodes(customRaw: voiceCustomLanguages)
    }

    var parsedVoiceVocabularyTerms: [String] {
        VoiceVocabularyParser.parseTerms(voiceCustomVocabularyText)
    }

    func resolvedVoiceVocabulary(workspaceProject: String?, agents: [Agent]) -> [String] {
        let userTerms = parsedVoiceVocabularyTerms
        guard voiceAutoIncludeWorkspaceTerms else { return userTerms }
        var extra: [String] = ["Sololab", "ACP"]
        if let project = workspaceProject?.trimmingCharacters(in: .whitespacesAndNewlines), !project.isEmpty {
            extra.append(project)
        }
        extra.append(contentsOf: agents.map(\.rawValue))
        return VoiceVocabularyParser.mergeTerms(userTerms: userTerms, workspaceTerms: extra)
    }
}
