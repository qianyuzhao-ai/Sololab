/// Connections run concurrently. Show the earliest outstanding stage across providers.
enum LaunchStage: CaseIterable {
    case connecting, models, history, quota

    var title: String {
        switch self {
        case .connecting: "正在连接本地 CLI"
        case .models: "正在读取可用模型"
        case .history: "正在同步最近会话"
        case .quota: "正在查询剩余额度"
        }
    }
}

struct LaunchProgress {
    private(set) var stage = LaunchStage.connecting
    private var pending: [LaunchStage: Set<Agent>] = [:]

    init(agents: Set<Agent> = [], autoSync: Bool = false, prefetchQuota: Bool = false) {
        pending[.connecting] = agents
        pending[.models] = agents
        if autoSync { pending[.history] = agents }
        if prefetchQuota { pending[.quota] = agents }
    }

    mutating func finish(_ stage: LaunchStage, for agent: Agent) {
        pending[stage]?.remove(agent)
        updateStage()
    }

    mutating func finishAll(for agent: Agent) {
        for stage in LaunchStage.allCases { pending[stage]?.remove(agent) }
        updateStage()
    }

    private mutating func updateStage() {
        // Keep the final pose until the workspace takes over.
        if let next = LaunchStage.allCases.first(where: { pending[$0]?.isEmpty == false }) {
            stage = next
        }
    }
}
