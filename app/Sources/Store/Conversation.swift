import Foundation
import Observation

enum Agent: String, CaseIterable, Sendable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"

    var defaultModel: String {
        switch self {
        case .codex: "gpt-5.4"
        case .agy: "Gemini Carbon"
        case .grok: "grok-4"
        case .pi: "pi-coding"
        }
    }
}

enum ProjectFolderTint: String, CaseIterable, Sendable {
    case neutral
    case pine
    case iris
    case terracotta
    case cobalt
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

struct WorkspaceProject: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    var folderTint: ProjectFolderTint
    var isPinned: Bool
    var path: String
    var directoryMissing: Bool

    init(
        name: String,
        folderTint: ProjectFolderTint = .neutral,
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
    let id = UUID()
    let project: String
    var title: String
    var agent: Agent
    var model: String
    var origin: SessionOrigin
    var isPinned: Bool
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
    var running = false

    var waiting: Bool {
        if case .question = blocks.last { return true }
        return false
    }

    init(
        _ title: String,
        _ agent: Agent,
        _ blocks: [Block] = [],
        project: String = "Sololab",
        model: String? = nil,
        origin: SessionOrigin = .active,
        isPinned: Bool = false
    ) {
        self.project = project
        self.title = title
        self.agent = agent
        self.model = model ?? agent.defaultModel
        self.origin = origin
        self.isPinned = isPinned
        self.blocks = blocks
    }
}
