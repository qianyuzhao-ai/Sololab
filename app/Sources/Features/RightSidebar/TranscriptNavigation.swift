import Foundation
import Observation

enum TranscriptAnchor: Hashable {
    case turn(Int)
    case tool(String)
}

@MainActor @Observable final class TranscriptNavigation {
    struct Jump: Equatable {
        let id = UUID()
        let anchor: TranscriptAnchor
    }

    var tracksViewport = false
    var visibleTurn: Int?
    private(set) var request: Jump?
    private(set) var revealed: Jump?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?

    func go(to anchor: TranscriptAnchor) {
        highlightTask?.cancel()
        revealed = nil
        request = Jump(anchor: anchor)
    }

    // The transcript folds tool calls. Wait for the actual row to mount before scrolling.
    func mounted(_ step: String) {
        guard let request, request.anchor == .tool(step), revealed != request else { return }
        revealed = request
        highlightTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            self?.revealed = nil
            self?.request = nil
        }
    }

    func reset() {
        highlightTask?.cancel()
        request = nil
        revealed = nil
        visibleTurn = nil
    }
}
