import Foundation
import Observation

enum Agent: String, CaseIterable, Sendable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"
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

struct ProjectFileNode: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let icon: String
    let gitBadge: String?
    let children: [ProjectFileNode]?

    var isFolder: Bool { children != nil }

    static func folder(_ id: String, _ name: String, children: [ProjectFileNode]) -> ProjectFileNode {
        ProjectFileNode(id: id, name: name, icon: "folder", gitBadge: nil, children: children)
    }

    static func file(_ id: String, _ name: String, icon: String = "swift", gitBadge: String? = nil) -> ProjectFileNode {
        ProjectFileNode(id: id, name: name, icon: icon, gitBadge: gitBadge, children: nil)
    }
}

struct WorkspaceProject: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    var branch: String
    var path: String
    var directoryMissing: Bool
    var files: [ProjectFileNode]

    init(
        name: String,
        branch: String = "main",
        path: String = "",
        directoryMissing: Bool = false,
        files: [ProjectFileNode] = []
    ) {
        self.name = name
        self.branch = branch
        self.path = path.isEmpty ? "~/Developer/\(name)" : path
        self.directoryMissing = directoryMissing
        self.files = files
    }
}

@Observable @MainActor final class Conversation: Identifiable {
    let id = UUID()
    let project: String
    var title: String
    var agent: Agent
    var origin: SessionOrigin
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
        origin: SessionOrigin = .active
    ) {
        self.project = project
        self.title = title
        self.agent = agent
        self.origin = origin
        self.blocks = blocks
    }
}
