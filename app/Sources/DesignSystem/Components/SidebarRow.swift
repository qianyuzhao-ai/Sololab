import SwiftUI

struct SidebarRow<Leading: View, Trailing: View>: View {
    enum Density: Sendable {
        case compact
        case regular
    }

    let title: String
    let selected: Bool
    let density: Density
    let indentation: Int
    let action: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        selected: Bool = false,
        density: Density = .regular,
        indentation: Int = 0,
        action: @escaping () -> Void,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.selected = selected
        self.density = density
        self.indentation = max(0, indentation)
        self.action = action
        self.leading = leading
        self.trailing = trailing
    }

    init(
        _ title: String,
        selected: Bool = false,
        density: Density = .regular,
        indentation: Int = 0,
        action: @escaping () -> Void,
        @ViewBuilder leading: @escaping () -> Leading
    ) where Trailing == EmptyView {
        self.init(
            title,
            selected: selected,
            density: density,
            indentation: indentation,
            action: action,
            leading: leading,
            trailing: { EmptyView() }
        )
    }

    private var rowHeight: CGFloat {
        density == .compact ? DS.Size.controlSm : DS.Size.rowSidebar
    }

    private var backgroundFill: Color {
        guard isEnabled else { return Color.clear }
        if selected { return DS.Color.surfaceSelected }
        if hovered { return DS.Color.surfaceHover }
        return Color.clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.md) {
                if indentation > 0 {
                    Spacer()
                        .frame(width: CGFloat(indentation) * DS.Space.lg)
                }
                leading()
                    .fixedSize()
                Text(title)
                    .font(DS.Typography.control)
                    .foregroundStyle(isEnabled ? DS.Color.contentPrimary : DS.Color.contentTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: DS.Space.xs)
                trailing()
                    .fixedSize()
            }
            .padding(.horizontal, DS.Space.lg)
            .frame(height: rowHeight)
            .background(backgroundFill, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

extension SidebarRow where Leading == AnyView, Trailing == AnyView {
    init(
        _ title: String,
        systemImage: String,
        selected: Bool = false,
        density: Density = .compact,
        indentation: Int = 0,
        badge: String? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            title,
            selected: selected,
            density: density,
            indentation: indentation,
            action: action,
            leading: {
                AnyView(
                    Image(systemName: systemImage)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .frame(width: DS.Size.iconMd)
                )
            },
            trailing: {
                AnyView(
                    Group {
                        if let badge {
                            Text(badge)
                                .font(DS.Typography.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.Color.contentTertiary)
                        }
                    }
                )
            }
        )
    }
}
