import Foundation

// MARK: - Transport Mode

enum ACPTransportMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case mock
    case localStdio

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mock: return "Mock ACP (Prototype)"
        case .localStdio: return "Local CLI (ACP Stdio)"
        }
    }

    var shortBadge: String {
        switch self {
        case .mock: return "MOCK ACP"
        case .localStdio: return "STDIO ACP"
        }
    }
}

// MARK: - Universal ACP Agent Profile

struct ACPAgentProfile: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var tagline: String
    var command: String
    var arguments: [String]
    var environment: [String: String]
    var modelLabel: String
    var accent: AgentAccent
    var symbol: String
    var transportMode: ACPTransportMode
    var isEnabled: Bool
    var supportsStreamingThoughts: Bool
    var supportsFileEdits: Bool
    var supportsTerminal: Bool

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String,
        command: String,
        arguments: [String] = [],
        environment: [String: String] = [:],
        modelLabel: String,
        accent: AgentAccent,
        symbol: String,
        transportMode: ACPTransportMode = .mock,
        isEnabled: Bool = true,
        supportsStreamingThoughts: Bool = true,
        supportsFileEdits: Bool = true,
        supportsTerminal: Bool = true
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.modelLabel = modelLabel
        self.accent = accent
        self.symbol = symbol
        self.transportMode = transportMode
        self.isEnabled = isEnabled
        self.supportsStreamingThoughts = supportsStreamingThoughts
        self.supportsFileEdits = supportsFileEdits
        self.supportsTerminal = supportsTerminal
    }

    var commandLinePreview: String {
        ([command] + arguments).joined(separator: " ")
    }

    static let builtInProfiles: [ACPAgentProfile] = [
        ACPAgentProfile(
            name: "Claude Code",
            tagline: "Architecture, SwiftUI polish & multi-file edits",
            command: "claude-code-acp",
            arguments: ["--stdio"],
            modelLabel: "claude-sonnet-4",
            accent: .amber,
            symbol: "sparkles",
            transportMode: .mock
        ),
        ACPAgentProfile(
            name: "Codex CLI",
            tagline: "Systems concurrency, tests & shell execution",
            command: "codex-acp",
            arguments: ["--sandbox", "workspace-write"],
            modelLabel: "codex-1",
            accent: .emerald,
            symbol: "terminal",
            transportMode: .mock
        ),
        ACPAgentProfile(
            name: "Gemini CLI",
            tagline: "Large-context codebase synthesis & design review",
            command: "gemini",
            arguments: ["--experimental-acp"],
            modelLabel: "gemini-2.5-pro",
            accent: .cerulean,
            symbol: "atom",
            transportMode: .mock
        ),
        ACPAgentProfile(
            name: "OpenCode",
            tagline: "Fast local iterations & customizable model routing",
            command: "opencode",
            arguments: ["acp"],
            modelLabel: "opencode-fast",
            accent: .indigo,
            symbol: "bolt.horizontal",
            transportMode: .mock
        )
    ]
}

// MARK: - Tool Calls & Permissions

enum ACPToolKind: String, Codable, Sendable {
    case read
    case search
    case edit
    case execute
    case fetch
    case mcp

    var icon: String {
        switch self {
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .edit: return "pencil.line"
        case .execute: return "terminal"
        case .fetch: return "globe"
        case .mcp: return "puzzlepiece.extension"
        }
    }

    var label: String {
        switch self {
        case .read: return "Read"
        case .search: return "Search"
        case .edit: return "Edit"
        case .execute: return "Shell"
        case .fetch: return "Fetch"
        case .mcp: return "MCP"
        }
    }
}

enum ACPToolStatus: String, Codable, Sendable {
    case running
    case awaitingApproval
    case completed
    case denied
    case failed
}

struct ACPToolCall: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var kind: ACPToolKind
    var status: ACPToolStatus
    var targetPath: String?
    var commandPreview: String?
    var outputPreview: String?
    var addedLines: Int?
    var removedLines: Int?
    var durationMs: Int?
    var startedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        kind: ACPToolKind,
        status: ACPToolStatus = .running,
        targetPath: String? = nil,
        commandPreview: String? = nil,
        outputPreview: String? = nil,
        addedLines: Int? = nil,
        removedLines: Int? = nil,
        durationMs: Int? = nil,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.status = status
        self.targetPath = targetPath
        self.commandPreview = commandPreview
        self.outputPreview = outputPreview
        self.addedLines = addedLines
        self.removedLines = removedLines
        self.durationMs = durationMs
        self.startedAt = startedAt
    }
}

enum PermissionDecision: String, Codable, Sendable {
    case allowOnce
    case allowSession
    case deny

    var label: String {
        switch self {
        case .allowOnce: return "Allowed once"
        case .allowSession: return "Allowed for session"
        case .deny: return "Denied"
        }
    }
}

enum PermissionRisk: String, Codable, Sendable {
    case low
    case medium
    case high
}

struct ACPPermissionRequest: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var toolCallId: UUID
    var title: String
    var command: String
    var reason: String
    var risk: PermissionRisk
    var decision: PermissionDecision?

    init(
        id: UUID = UUID(),
        toolCallId: UUID,
        title: String,
        command: String,
        reason: String,
        risk: PermissionRisk = .medium,
        decision: PermissionDecision? = nil
    ) {
        self.id = id
        self.toolCallId = toolCallId
        self.title = title
        self.command = command
        self.reason = reason
        self.risk = risk
        self.decision = decision
    }
}

// MARK: - Plan Steps

enum ACPPlanStepStatus: String, Codable, Sendable {
    case pending
    case inProgress
    case completed
}

struct ACPPlanStep: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var title: String
    var detail: String
    var status: ACPPlanStepStatus

    init(id: UUID = UUID(), title: String, detail: String = "", status: ACPPlanStepStatus = .pending) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
    }
}

// MARK: - Session Status & Streaming Events

enum ACPSessionStatus: Equatable, Sendable {
    case idle
    case thinking
    case runningTool(String)
    case awaitingApproval
    case streaming
    case error(String)

    var isActive: Bool {
        switch self {
        case .thinking, .runningTool, .awaitingApproval, .streaming:
            return true
        case .idle, .error:
            return false
        }
    }

    var shortLabel: String {
        switch self {
        case .idle: return "Ready"
        case .thinking: return "Thinking"
        case .runningTool(let name): return name
        case .awaitingApproval: return "Needs Approval"
        case .streaming: return "Writing"
        case .error: return "Error"
        }
    }
}

enum ACPSessionEvent: Sendable {
    case turnStarted(turnId: UUID)
    case planUpdated([ACPPlanStep])
    case thoughtDelta(String)
    case thoughtFinished(durationSeconds: Double)
    case toolCallStarted(ACPToolCall)
    case toolCallUpdated(ACPToolCall)
    case permissionRequested(ACPPermissionRequest)
    case permissionResolved(requestId: UUID, decision: PermissionDecision)
    case messageDelta(String)
    case usageUpdated(inputTokens: Int, outputTokens: Int, latencyMs: Int)
    case turnCompleted
    case turnCancelled
}

// MARK: - Conversation Message Model

enum MessageRole: String, Codable, Sendable {
    case user
    case assistant
}

struct ConversationMessage: Identifiable, Sendable {
    var id: UUID
    var role: MessageRole
    var content: String
    var reasoning: String
    var isReasoningComplete: Bool
    var reasoningDurationSeconds: Double?
    var toolCalls: [ACPToolCall]
    var permissionRequest: ACPPermissionRequest?
    var timestamp: Date
    var agentName: String?
    var agentAccent: AgentAccent?
    var inputTokens: Int
    var outputTokens: Int
    var latencyMs: Int

    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String = "",
        reasoning: String = "",
        isReasoningComplete: Bool = true,
        reasoningDurationSeconds: Double? = nil,
        toolCalls: [ACPToolCall] = [],
        permissionRequest: ACPPermissionRequest? = nil,
        timestamp: Date = Date(),
        agentName: String? = nil,
        agentAccent: AgentAccent? = nil,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        latencyMs: Int = 0
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.isReasoningComplete = isReasoningComplete
        self.reasoningDurationSeconds = reasoningDurationSeconds
        self.toolCalls = toolCalls
        self.permissionRequest = permissionRequest
        self.timestamp = timestamp
        self.agentName = agentName
        self.agentAccent = agentAccent
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.latencyMs = latencyMs
    }
}
