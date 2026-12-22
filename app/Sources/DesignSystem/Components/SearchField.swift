import SwiftUI

struct SearchField: View {
    let placeholder: String
    @Binding var text: String
    let shortcut: String?
    var focus: FocusState<Bool>.Binding?
    let onSubmit: () -> Void

    init(
        _ placeholder: String,
        text: Binding<String>,
        shortcut: String? = nil,
        focus: FocusState<Bool>.Binding? = nil,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self._text = text
        self.shortcut = shortcut
        self.focus = focus
        self.onSubmit = onSubmit
    }

    var body: some View {
        HStack(spacing: DS.Space.md) {
            Image(systemName: "magnifyingglass")
                .font(DS.Typography.control)
                .foregroundStyle(DS.Color.contentSecondary)
            field
            if text.isEmpty {
                if let shortcut {
                    Text(shortcut)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                }
            } else {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: DS.Size.controlMd)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(DS.Typography.control)
            .foregroundStyle(DS.Color.contentPrimary)
            .onSubmit(onSubmit)
        if let focus {
            base.focused(focus)
        } else {
            base
        }
    }
}
