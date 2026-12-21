import Foundation
import Observation

enum Agent: String, CaseIterable {
    case codex = "Codex", agy = "Antigravity", grok = "Grok Build", pi = "Pi"
}

enum Block: Equatable {
    case prompt(String, [String])
    case activity(String, String, String, String)
    case prose(String)
    case code(String, String)
    case question(String, [String])
    case note(String)
}

@Observable @MainActor final class Conversation: Identifiable {
    let id = UUID()
    let project: String
    var title: String
    var agent: Agent
    var blocks: [Block]
    var draft = ""
    var files: [String] = []
    var running = false
    var waiting: Bool {
        if case .question = blocks.last { return true }
        return false
    }

    init(_ title: String, _ agent: Agent, _ blocks: [Block] = [], project: String = "Sololab") {
        self.project = project
        self.title = title
        self.agent = agent
        self.blocks = blocks
    }
}
