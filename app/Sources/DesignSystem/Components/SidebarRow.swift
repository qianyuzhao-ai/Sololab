import SwiftUI

struct SidebarRow<Leading: View, Trailing: View>: View {
    enum Density: Sendable {
        case compact
        case regular
    }

    enum SelectionAppearance: Sendable {
        case subtle
        case elevatedCard
        case headerOnly
    }

    let title: String
    let selected: Bool
    let emphasized: Bool
    let muted: Bool
    let density: Density
    let selectionAppearance: SelectionAppearance
    let fadesOverflow: Bool
    let indentation: Int
    let truncation: Text.TruncationMode
    let isEditing: Bool
    let editingText: Binding<String>?
    let onCommitEdit: (() -> Void)?
    let onCancelEdit: (() -> Void)?
    let onHoverChange: ((Bool) -> Void)?
    let action: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovered = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        selected: Bool = false,
        emphasized: Bool = false,
        muted: Bool = false,
        density: Density = .regular,
        selectionAppearance: SelectionAppearance = .subtle,
        fadesOverflow: Bool = false,
        indentation: Int = 0,
        truncation: Text.TruncationMode = .tail,
        isEditing: Bool = false,
        editingText: Binding<String>? = nil,
        onCommitEdit: (() -> Void)? = nil,
        onCancelEdit: (() -> Void)? = nil,
        onHoverChange: ((Bool) -> Void)? = nil,
        action: @escaping () -> Void,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.selected = selected
        self.emphasized = emphasized
        self.muted = muted
        self.density = density
        self.selectionAppearance = selectionAppearance
        self.fadesOverflow = fadesOverflow
        self.indentation = max(0, indentation)
        self.truncation = truncation
        self.isEditing = isEditing
        self.editingText = editingText
        self.onCommitEdit = onCommitEdit
        self.onCancelEdit = onCancelEdit
        self.onHoverChange = onHoverChange
        self.action = action
        self.leading = leading
        self.trailing = trailing
    }

    init(
        _ title: String,
        selected: Bool = false,
        emphasized: Bool = false,
        muted: Bool = false,
        density: Density = .regular,
        selectionAppearance: SelectionAppearance = .subtle,
        fadesOverflow: Bool = false,
        indentation: Int = 0,
        truncation: Text.TruncationMode = .tail,
        isEditing: Bool = false,
        editingText: Binding<String>? = nil,
        onCommitEdit: (() -> Void)? = nil,
        onCancelEdit: (() -> Void)? = nil,
        onHoverChange: ((Bool) -> Void)? = nil,
        action: @escaping () -> Void,
        @ViewBuilder leading: @escaping () -> Leading
    ) where Trailing == EmptyView {
        self.init(
            title,
            selected: selected,
            emphasized: emphasized,
            muted: muted,
            density: density,
            selectionAppearance: selectionAppearance,
            fadesOverflow: fadesOverflow,
            indentation: indentation,
            truncation: truncation,
            isEditing: isEditing,
            editingText: editingText,
            onCommitEdit: onCommitEdit,
            onCancelEdit: onCancelEdit,
            onHoverChange: onHoverChange,
            action: action,
            leading: leading,
            trailing: { EmptyView() }
        )
    }

    private var rowHeight: CGFloat {
        density == .compact ? DS.Size.controlSm : DS.Size.rowSidebar
    }

    private var itemSpacing: CGFloat {
        density == .compact ? DS.Space.sm : DS.Space.md
    }

    private var indentOffset: CGFloat {
        CGFloat(min(indentation, 5)) * DS.Space.md
    }

    private var titleForeground: Color {
        guard isEnabled, !muted || selected || hovered else { return DS.Color.contentTertiary }
        if selectionAppearance == .elevatedCard {
            return (selected || hovered || emphasized) ? DS.Color.contentPrimary : DS.Color.contentSecondary
        }
        return DS.Color.contentPrimary
    }

    private var backgroundFill: Color {
        guard isEnabled else { return Color.clear }
        switch selectionAppearance {
        case .headerOnly:
            return Color.clear
        case .subtle:
            if selected { return DS.Color.surfaceSelected }
            if hovered { return DS.Color.surfaceHover }
            return Color.clear
        case .elevatedCard:
            if selected { return DS.Color.surfaceRaised }
            if hovered { return DS.Color.surfaceSelected }
            return Color.clear
        }
    }

    var body: some View {
        HStack(spacing: itemSpacing) {
            if isEditing, let editingText {
                HStack(spacing: itemSpacing) {
                    leading()
                        .fixedSize()
                        .padding(.leading, indentOffset)
                    TextField("", text: editingText)
                        .textFieldStyle(.plain)
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .focused($fieldFocused)
                        .onSubmit { onCommitEdit?() }
                        .onExitCommand { onCancelEdit?() }
                        .padding(.horizontal, DS.Space.xs)
                        .padding(.vertical, DS.Space.xxs)
                        .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                .strokeBorder(DS.Color.accent, lineWidth: 1)
                        )
                }
                .onAppear {
                    fieldFocused = true
                }
                .onChange(of: fieldFocused) { _, focused in
                    if !focused && isEditing {
                        onCommitEdit?()
                    }
                }
            } else {
                Button(action: action) {
                    HStack(spacing: itemSpacing) {
                        leading()
                            .fixedSize()
                            .padding(.leading, indentOffset)
                        titleLabel
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !isEditing {
                trailing()
                    .fixedSize()
            }
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: rowHeight)
        .background(backgroundFill, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
        .contentShape(.rect(cornerRadius: DS.Radius.sm, style: .continuous))
        .overlay {
            if selected && selectionAppearance == .elevatedCard {
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
            }
        }
        .onHover { isHovering in
            hovered = isHovering
            onHoverChange?(isHovering)
        }
    }

    @ViewBuilder
    private var titleLabel: some View {
        if fadesOverflow {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .leading) {
                    Text(title)
                        .font(emphasized && !selected ? DS.Typography.controlSemibold : DS.Typography.controlMedium)
                        .foregroundStyle(titleForeground)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .clipped()
                .mask(
                    HStack(spacing: 0) {
                        Color.primary
                        LinearGradient(
                            colors: [Color.primary, Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: DS.Space.xl)
                    }
                )
        } else {
            Text(title)
                .font(emphasized && !selected ? DS.Typography.controlSemibold : (selectionAppearance == .headerOnly ? DS.Typography.controlMedium : DS.Typography.control))
                .foregroundStyle(titleForeground)
                .lineLimit(1)
                .truncationMode(truncation)
        }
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
            truncation: .middle,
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
