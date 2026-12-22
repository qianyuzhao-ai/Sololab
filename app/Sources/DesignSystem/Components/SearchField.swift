import SwiftUI

struct SearchField: View {
    enum Style: Sendable {
        case sunken
        case glass
    }

    let placeholder: String
    @Binding var text: String
    let shortcut: String?
    var focus: FocusState<Bool>.Binding?
    let style: Style
    let onSubmit: () -> Void

    init(
        _ placeholder: String,
        text: Binding<String>,
        shortcut: String? = nil,
        focus: FocusState<Bool>.Binding? = nil,
        style: Style = .sunken,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self._text = text
        self.shortcut = shortcut
        self.focus = focus
        self.style = style
        self.onSubmit = onSubmit
    }

    var body: some View {
        let content = HStack(spacing: style == .glass ? DS.Space.sm : DS.Space.md) {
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
        .padding(.horizontal, style == .glass ? DS.Space.md : DS.Space.lg)
        .frame(height: DS.Size.controlMd)

        switch style {
        case .sunken:
            content
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        case .glass:
            content
                .dsGlass(DS.Glass.control)
        }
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
