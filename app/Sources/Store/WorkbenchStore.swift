import Foundation
import Observation

@Observable @MainActor final class WorkbenchStore {
    private(set) var chats: [Conversation]
    var workspaceProjects: [WorkspaceProject]
    var current: Conversation
    var query = ""
    var expandedProjects: Set<String>

    init(
        chats: [Conversation],
        projects: [WorkspaceProject]? = nil,
        expandedProjects: Set<String>? = nil
    ) {
        let initial = chats.first ?? Conversation("新聊天", .codex)
        let resolvedChats = chats.isEmpty ? [initial] : chats
        self.chats = resolvedChats
        self.current = initial

        if let projects {
            self.workspaceProjects = projects
        } else {
            var seen = Set<String>()
            let names = resolvedChats.map(\.project).filter { seen.insert($0).inserted }
            self.workspaceProjects = names.map { WorkspaceProject(name: $0) }
        }

        if let expandedProjects {
            self.expandedProjects = expandedProjects
        } else {
            self.expandedProjects = [initial.project]
        }
    }

    var projects: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for p in workspaceProjects where seen.insert(p.name).inserted {
            ordered.append(p.name)
        }
        for chat in chats where seen.insert(chat.project).inserted {
            ordered.append(chat.project)
        }
        return ordered
    }

    var allWorkspaceProjects: [WorkspaceProject] {
        var byName: [String: WorkspaceProject] = [:]
        for p in workspaceProjects {
            byName[p.name] = p
        }
        return projects.map { byName[$0] ?? WorkspaceProject(name: $0) }
    }

    var pinnedProjects: [WorkspaceProject] {
        allWorkspaceProjects.filter(\.isPinned)
    }

    var unpinnedProjects: [WorkspaceProject] {
        allWorkspaceProjects.filter { !$0.isPinned }
    }

    var results: [Conversation] {
        chats.filter { chat in
            query.isEmpty || [chat.title, chat.agent.rawValue, chat.model, chat.project].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    var pinnedChats: [Conversation] {
        results.filter(\.isPinned)
    }

    func folderSessions(in project: String) -> [Conversation] {
        results.filter { $0.project == project && !$0.isPinned }
    }

    func isProjectExpanded(_ name: String) -> Bool {
        if !query.isEmpty { return true }
        return expandedProjects.contains(name)
    }

    func toggleProject(_ name: String) {
        if expandedProjects.contains(name) {
            expandedProjects.remove(name)
        } else {
            expandedProjects.insert(name)
        }
    }

    func toggleProjectPin(_ name: String) {
        if let idx = workspaceProjects.firstIndex(where: { $0.name == name }) {
            workspaceProjects[idx].isPinned.toggle()
        } else {
            workspaceProjects.append(WorkspaceProject(name: name, isPinned: true))
        }
    }

    func togglePin(_ chat: Conversation) {
        chat.isPinned.toggle()
    }

    func archiveChat(_ chat: Conversation) {
        guard chats.count > 1 else {
            chat.blocks = []
            chat.title = "新聊天"
            chat.draft = ""
            chat.isPinned = false
            return
        }
        let wasCurrent = current.id == chat.id
        let project = chat.project
        chats.removeAll { $0.id == chat.id }
        if wasCurrent {
            current = chats.first { $0.project == project } ?? chats[0]
        }
    }

    func addDemoProject() {
        let base = "New-Project"
        var index = 1
        var candidate = base
        let existing = Set(projects)
        while existing.contains(candidate) {
            index += 1
            candidate = "\(base)-\(index)"
        }
        let tints: [ProjectFolderTint] = [.neutral, .pine, .iris, .terracotta, .cobalt]
        workspaceProjects.append(
            WorkspaceProject(name: candidate, folderTint: tints[workspaceProjects.count % tints.count])
        )
        newChat(in: candidate)
    }

    func relocateProject(_ name: String) {
        guard let idx = workspaceProjects.firstIndex(where: { $0.name == name }) else { return }
        workspaceProjects[idx].directoryMissing = false
    }

    func selectAgent(_ agent: Agent) {
        guard !current.running, !current.waiting, agent != current.agent else { return }
        if current.blocks.isEmpty {
            current.agent = agent
            current.model = agent.defaultModel
        } else {
            newChat(agent)
        }
    }

    func newChat(_ agent: Agent) {
        newChat(in: current.project, agent: agent)
    }

    func newChat(in project: String, agent: Agent? = nil) {
        let chosenAgent = agent ?? current.agent
        expandedProjects.insert(project)
        if !workspaceProjects.contains(where: { $0.name == project }) {
            workspaceProjects.append(WorkspaceProject(name: project))
        }
        let index = chats.firstIndex { $0.project == project } ?? chats.endIndex
        let created = Conversation("新聊天", chosenAgent, project: project)
        current = created
        chats.insert(created, at: index)
        query = ""
    }
}
