import SwiftUI

struct ContextPill: View {
    let label: String
    let systemImage: String?
    let onRemove: (() -> Void)?
    @State private var hovered = false

    init(_ label: String, systemImage: String? = nil, onRemove: (() -> Void)? = nil) {
        self.label = label
        self.systemImage = systemImage
        self.onRemove = onRemove
    }

    var body: some View {
        if let onRemove {
            Button(action: onRemove) {
                content(removable: true)
            }
            .buttonStyle(DSPressButtonStyle())
            .onHover { hovered = $0 }
            .accessibilityLabel("移除 \(label)")
        } else {
            content(removable: false)
        }
    }

    private func content(removable: Bool) -> some View {
        HStack(spacing: DS.Space.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(DS.Typography.caption)
            }
            Text(label)
                .font(DS.Typography.captionMedium)
                .lineLimit(1)
                .truncationMode(.middle)
            if removable {
                Image(systemName: "xmark")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(.horizontal, DS.Space.md)
        .padding(.vertical, DS.Space.xs)
        .background(
            hovered && removable ? DS.Color.surfaceHover : DS.Color.surfaceSelected,
            in: Capsule(style: .continuous)
        )
    }
}
