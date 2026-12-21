import SwiftUI

extension Agent {
    var tint: Color {
        switch self {
        case .codex: Color(red: 0.16, green: 0.55, blue: 0.47)
        case .agy: Color(red: 0.83, green: 0.44, blue: 0.28)
        case .grok: .blue
        case .pi: .indigo
        }
    }

    var dot: some View { Circle().fill(tint).frame(width: 7, height: 7) }
}
