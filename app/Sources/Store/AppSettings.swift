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
        static func executable(_ agent: Agent) -> String { "settings.executable.\(agent.rawValue).v1" }
        static func defaultModel(_ agent: Agent) -> String { "settings.defaultModel.\(agent.rawValue).v1" }
    }

    private let defaults: UserDefaults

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

    private(set) var customExecutablePaths: [Agent: String]
    private(set) var preferredModelIds: [Agent: String]

    var colorScheme: ColorScheme? {
        appearance.colorScheme
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        let savedAgent = defaults.string(forKey: Key.defaultAgent).flatMap(Agent.init(rawValue:))
        self.defaultAgent = (savedAgent?.isACPIntegrated == true ? savedAgent : nil) ?? .agy
        self.autoFollowOutput = defaults.object(forKey: Key.autoFollowOutput) as? Bool ?? true
        self.sendShortcut = defaults.string(forKey: Key.sendShortcut).flatMap(SendShortcut.init(rawValue:)) ?? .returnKey
        self.autoRefreshHistory = defaults.object(forKey: Key.autoRefreshHistory) as? Bool ?? true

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
