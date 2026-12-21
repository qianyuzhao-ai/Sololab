import SwiftUI

struct IconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.primary.opacity(hovered ? 0.07 : 0), in: .rect(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(label).accessibilityLabel(label)
    }
}
