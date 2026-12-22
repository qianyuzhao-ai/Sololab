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

enum ThinkingEffort: String, CaseIterable, Identifiable, Sendable {
    case auto = "默认"
    case low = "低"
    case medium = "中"
    case high = "高"

    var id: String { rawValue }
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
    var thinkingEffort: ThinkingEffort
    var origin: SessionOrigin
    var isPinned: Bool
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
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
        thinkingEffort: ThinkingEffort = .auto,
        origin: SessionOrigin = .active,
        isPinned: Bool = false,
        id: UUID = UUID()
    ) {
        self.id = id
        self.project = project
        self.title = title
        self.agent = agent
        self.model = model ?? agent.defaultModel
        self.thinkingEffort = thinkingEffort
        self.origin = origin
        self.isPinned = isPinned
        self.blocks = blocks
    }
}
