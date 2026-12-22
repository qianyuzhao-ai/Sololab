import Foundation
import Observation

enum SidebarMode: String, CaseIterable, Sendable {
    case chats = "对话"
    case files = "文件"
}

@Observable @MainActor final class WorkbenchStore {
    private(set) var chats: [Conversation]
    var workspaceProjects: [WorkspaceProject]
    var current: Conversation
    var sidebarMode: SidebarMode = .chats
    var query = ""
    var selectedFileID: String?
    var collapsedProjects: Set<String> = []
    var expandedFolders: Set<String> = []

    init(chats: [Conversation], projects: [WorkspaceProject]? = nil) {
        let initial = chats.first ?? Conversation("新会话", .codex)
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

        // Expand top-level folders by default
        var defaultExpanded = Set<String>()
        for project in self.workspaceProjects {
            for node in project.files where node.isFolder {
                defaultExpanded.insert(node.id)
            }
        }
        self.expandedFolders = defaultExpanded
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

    var results: [Conversation] {
        chats.filter { chat in
            query.isEmpty || [chat.title, chat.agent.rawValue, chat.project].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    var waitingCount: Int {
        chats.filter(\.waiting).count
    }

    var runningCount: Int {
        chats.filter(\.running).count
    }

    func filteredFiles(in project: WorkspaceProject) -> [ProjectFileNode] {
        guard !query.isEmpty else { return project.files }
        func filterNode(_ node: ProjectFileNode) -> ProjectFileNode? {
            if let children = node.children {
                let matchedChildren = children.compactMap(filterNode)
                if !matchedChildren.isEmpty || node.name.localizedCaseInsensitiveContains(query) {
                    return ProjectFileNode(
                        id: node.id,
                        name: node.name,
                        icon: node.icon,
                        gitBadge: node.gitBadge,
                        children: matchedChildren.isEmpty ? children : matchedChildren
                    )
                }
                return nil
            }
            return node.name.localizedCaseInsensitiveContains(query) ? node : nil
        }
        return project.files.compactMap(filterNode)
    }

    func isProjectCollapsed(_ name: String) -> Bool {
        collapsedProjects.contains(name)
    }

    func toggleProject(_ name: String) {
        if collapsedProjects.contains(name) {
            collapsedProjects.remove(name)
        } else {
            collapsedProjects.insert(name)
        }
    }

    func isFolderExpanded(_ id: String) -> Bool {
        if !query.isEmpty { return true }
        return expandedFolders.contains(id)
    }

    func toggleFolder(_ id: String) {
        if expandedFolders.contains(id) {
            expandedFolders.remove(id)
        } else {
            expandedFolders.insert(id)
        }
    }

    func relocateProject(_ name: String) {
        guard let idx = workspaceProjects.firstIndex(where: { $0.name == name }) else { return }
        workspaceProjects[idx].directoryMissing = false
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
        newChat(in: current.project, agent: agent)
    }

    func newChat(in project: String, agent: Agent? = nil) {
        let chosenAgent = agent ?? current.agent
        collapsedProjects.remove(project)
        sidebarMode = .chats
        if !workspaceProjects.contains(where: { $0.name == project }) {
            workspaceProjects.append(WorkspaceProject(name: project))
        }
        let index = chats.firstIndex { $0.project == project } ?? chats.endIndex
        let created = Conversation("新会话", chosenAgent, project: project)
        current = created
        chats.insert(created, at: index)
        query = ""
    }
}
