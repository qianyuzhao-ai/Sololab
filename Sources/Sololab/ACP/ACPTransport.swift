import Foundation

/// Abstraction over any ACP-compatible backend (Mock prototype engine or real local stdio CLI process).
protocol ACPTransport: Sendable {
    func runTurn(
        sessionId: UUID,
        profile: ACPAgentProfile,
        prompt: String,
        workspacePath: String,
        contextFiles: [String]
    ) -> AsyncThrowingStream<ACPSessionEvent, Error>

    func resolvePermission(requestId: UUID, decision: PermissionDecision) async
    func cancelTurn(sessionId: UUID) async
}
