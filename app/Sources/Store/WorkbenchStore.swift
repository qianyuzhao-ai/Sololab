import Observation

@Observable @MainActor final class WorkbenchStore {
    private(set) var chats: [Conversation]
    var current: Conversation
    var query = ""

    init(chats: [Conversation]) {
        let initial = chats.first ?? Conversation("新会话", .codex)
        self.chats = chats.isEmpty ? [initial] : chats
        current = initial
    }

    var projects: [String] {
        var seen = Set<String>()
        return chats.map(\.project).filter { seen.insert($0).inserted }
    }

    var results: [Conversation] {
        chats.filter { chat in
            query.isEmpty || [chat.title, chat.agent.rawValue, chat.project].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    func selectAgent(_ agent: Agent) {
        guard !current.running, !current.waiting, agent != current.agent else { return }
        if current.blocks.isEmpty {
            current.agent = agent
        } else {
            newChat(agent)
        }
    }

    func newChat(_ agent: Agent) {
        let project = current.project
        let index = chats.firstIndex { $0.project == project } ?? 0
        current = Conversation("新会话", agent, project: project)
        chats.insert(current, at: index)
        query = ""
    }
}
