import SololabCore
import Foundation
import Observation

enum Agent: String, CaseIterable, Sendable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"

    var provider: Provider? {
        switch self {
        case .agy: .antigravity
        case .codex: .codex
        case .grok, .pi: nil
        }
    }

    var defaultModel: String {
        switch self {
        case .codex, .agy: "CLI 默认模型"
        case .grok: "grok-4"
        case .pi: "pi-coding"
        }
    }
}

enum ProjectFolderTint: String, Codable, CaseIterable, Identifiable, Sendable {
    case gray = "石墨灰"
    case green = "绿色"
    case blue = "蓝色"
    case purple = "紫色"
    case yellow = "黄色"
    case pink = "粉色"
    case red = "红色"
    case orange = "橙色"

    var id: String { rawValue }
}

enum SessionOrigin: Equatable, Sendable {
    case active
    case cliHistory
    case interrupted
}

enum Block: Equatable {
    case prompt(String, [String])
    case activity(String, String, String, String)
    case prose(String)
    case code(String, String)
    case question(String, [String])
    case note(String)
}

struct WorkspaceProject: Identifiable, Equatable, Sendable, Codable {
    var id: String { name }
    var name: String
    var folderTint: ProjectFolderTint
    var isPinned: Bool
    var path: String
    var directoryMissing: Bool

    init(
        name: String,
        folderTint: ProjectFolderTint = .gray,
        isPinned: Bool = false,
        path: String = "",
        directoryMissing: Bool = false
    ) {
        self.name = name
        self.folderTint = folderTint
        self.isPinned = isPinned
        self.path = path.isEmpty ? "~/Developer/\(name)" : path
        self.directoryMissing = directoryMissing
    }
}

@Observable @MainActor final class Conversation: Identifiable {
    let id: UUID
    var project: String?
    var title: String
    var agent: Agent
    var model: String
    var modelId: String?
    var thoughtLevel: String?
    var thoughtLevelName: String?
    var modeId: String?
    var modeName: String?
    var origin: SessionOrigin
    var isPinned: Bool
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
    var lastReplyAt: TimeInterval?
    var running = false
    var native: NativeSession?
    var pendingInput: (text: String, files: [String])?
    var syncedAt: String?
    var sourceTitle: String?
    var syncing = false
    var syncError: String?

    var waiting: Bool {
        if case .question = blocks.last { return true }
        return false
    }

    init(
        _ title: String,
        _ agent: Agent,
        _ blocks: [Block] = [],
        project: String? = "Sololab",
        model: String? = nil,
        modelId: String? = nil,
        thoughtLevel: String? = nil,
        thoughtLevelName: String? = nil,
        modeId: String? = nil,
        modeName: String? = nil,
        origin: SessionOrigin = .active,
        isPinned: Bool = false,
        id: UUID = UUID()
    ) {
        self.id = id
        self.project = project
        self.title = title
        self.agent = agent
        self.model = model ?? agent.defaultModel
        self.modelId = modelId
        self.thoughtLevel = thoughtLevel
        self.thoughtLevelName = thoughtLevelName
        self.modeId = modeId
        self.modeName = modeName
        self.origin = origin
        self.isPinned = isPinned
        self.blocks = blocks
    }

    func applyCatalogDefaults(
        _ catalog: SessionCatalog,
        preferredModelId: String? = nil,
        onlyIfUnset: Bool
    ) {
        let resolvedModelId: String? = {
            if let preferredModelId,
               catalog.models.contains(where: { $0.id == preferredModelId }) {
                return preferredModelId
            }
            return catalog.currentModelId
        }()
        if let defaultId = resolvedModelId,
           (!onlyIfUnset || modelId == nil) {
            let defaultName = catalog.models.first { $0.id == defaultId }?.name ?? defaultId
            if !onlyIfUnset || model == agent.defaultModel {
                modelId = defaultId
                model = defaultName
            }
        }
        let effort = catalog.effort(for: modelId, agent: agent)
        if !onlyIfUnset || thoughtLevel == nil || !effort.levels.contains(where: { $0.value == thoughtLevel }) {
            thoughtLevel = effort.current
            thoughtLevelName = effort.levels.first { $0.value == effort.current }?.name ?? effort.current
        }
        if let defaultModeId = catalog.currentModeId,
           (!onlyIfUnset || modeId == nil || !catalog.modes.contains(where: { $0.id == modeId })) {
            modeId = defaultModeId
            modeName = catalog.modes.first { $0.id == defaultModeId }?.name ?? defaultModeId
        }
    }
}

extension SessionCatalog {
    func effort(for id: String?, agent: Agent) -> ModelEffort {
        if let effort = models.first(where: { $0.id == id })?.effort { return effort }
        // A single agy session only describes its own model.
        if agent == .agy, let id, id != currentModelId {
            return ModelEffort(current: nil, levels: [])
        }
        return ModelEffort(current: currentThoughtLevel, levels: thoughtLevels)
    }
}
