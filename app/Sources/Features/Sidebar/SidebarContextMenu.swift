import AppKit
import SwiftUI

extension ProjectFolderTint {
    var swiftUIColor: Color {
        switch self {
        case .gray: DS.Color.folderGray
        case .green: DS.Color.folderGreen
        case .blue: DS.Color.folderBlue
        case .purple: DS.Color.folderPurple
        case .yellow: DS.Color.folderYellow
        case .pink: DS.Color.folderPink
        case .red: DS.Color.folderRed
        case .orange: DS.Color.folderOrange
        }
    }

    var backgroundWash: Color {
        switch self {
        case .gray: DS.Color.folderBgGray
        case .green: DS.Color.folderBgGreen
        case .blue: DS.Color.folderBgBlue
        case .purple: DS.Color.folderBgPurple
        case .yellow: DS.Color.folderBgYellow
        case .pink: DS.Color.folderBgPink
        case .red: DS.Color.folderBgRed
        case .orange: DS.Color.folderBgOrange
        }
    }
}

// MARK: - Native AppKit Context Menu Builders

@MainActor
enum SidebarNativeMenus {
    static func folderMenu(for project: WorkspaceProject, store: WorkbenchStore) -> NSMenu {
        let resolved = store.allWorkspaceProjects.first { $0.name == project.name } ?? project
        let canReveal = store.canRevealInFinder(resolved)
        let hasChats = store.allSessionsCount(in: resolved.name) > 0

        let menu = NSMenu()
        menu.autoenablesItems = false

        let swatchItem = NSMenuItem()
        let swatchView = FolderSwatchMenuItemView(selectedTint: resolved.folderTint) { [weak menu] tint in
            menu?.cancelTracking()
            store.setProjectTint(resolved.name, tint: tint)
        }
        let hosting = NSHostingView(rootView: swatchView)
        let fittingSize = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: fittingSize)
        hosting.autoresizingMask = [.width]
        swatchItem.view = hosting
        menu.addItem(swatchItem)

        menu.addItem(.separator())

        menu.addItem(ActionMenuItem(
            title: resolved.isPinned ? "取消置顶" : "置顶",
            systemImage: resolved.isPinned ? "pin.slash" : "pin"
        ) {
            store.toggleProjectPin(resolved.name)
        })

        menu.addItem(ActionMenuItem(
            title: "重命名",
            systemImage: "character.cursor.ibeam"
        ) {
            store.beginRenamingProject(resolved.name)
        })

        menu.addItem(ActionMenuItem(
            title: "在 Finder 中显示",
            systemImage: "folder",
            enabled: canReveal
        ) {
            store.revealInFinder(resolved)
        })

        menu.addItem(ActionMenuItem(
            title: "归档项目下的所有聊天",
            systemImage: "archivebox",
            enabled: hasChats
        ) {
            store.archiveAllChats(in: resolved.name)
        })

        menu.addItem(.separator())

        menu.addItem(ActionMenuItem(
            title: "移除项目",
            systemImage: "xmark"
        ) {
            store.removeProject(resolved.name)
        })

        return menu
    }

    static func chatMenu(for chat: Conversation, store: WorkbenchStore) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(ActionMenuItem(
            title: chat.isPinned ? "取消置顶" : "置顶",
            systemImage: chat.isPinned ? "pin.slash" : "pin"
        ) {
            store.togglePin(chat)
        })

        if chat.hasUnreadReply {
            menu.addItem(ActionMenuItem(
                title: "标为已读",
                systemImage: "checkmark.circle"
            ) {
                store.markChatRead(chat)
            })
        } else if !chat.blocks.isEmpty && !chat.running && store.current.id != chat.id {
            menu.addItem(ActionMenuItem(
                title: "标为未读",
                systemImage: "circle.fill"
            ) {
                store.markChatUnread(chat)
            })
        }

        menu.addItem(ActionMenuItem(
            title: "重命名",
            systemImage: "character.cursor.ibeam"
        ) {
            store.beginRenamingChat(chat)
        })

        menu.addItem(ActionMenuItem(
            title: "复制标题",
            systemImage: "doc.on.doc"
        ) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(chat.title, forType: .string)
        })

        let sessionId = chat.native?.sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let copySessionIdItem = ActionMenuItem(
            title: "复制会话 ID",
            systemImage: "number",
            enabled: !(sessionId?.isEmpty ?? true)
        ) {
            guard let sessionId, !sessionId.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sessionId, forType: .string)
        }
        if let sessionId, !sessionId.isEmpty {
            copySessionIdItem.toolTip = sessionId
        }
        menu.addItem(copySessionIdItem)

        menu.addItem(ActionMenuItem(
            title: "归档聊天",
            systemImage: "archivebox"
        ) {
            store.archiveChat(chat)
        })

        menu.addItem(.separator())

        menu.addItem(ActionMenuItem(
            title: "删除聊天",
            systemImage: "trash"
        ) {
            store.archiveChat(chat)
        })

        return menu
    }
}

// MARK: - Compact Folder Swatch Row (Hosted inside Native NSMenuItem)

private struct FolderSwatchMenuItemView: View {
    let selectedTint: ProjectFolderTint
    let onSelect: (ProjectFolderTint) -> Void
    @State private var hoveredTint: ProjectFolderTint?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(ProjectFolderTint.allCases.enumerated()), id: \.element.id) { index, tint in
                if index > 0 {
                    Spacer(minLength: DS.Space.xs)
                }
                let isSelected = tint == selectedTint
                let isHovered = tint == hoveredTint
                Button {
                    onSelect(tint)
                } label: {
                    ZStack {
                        if isSelected {
                            Circle()
                                .stroke(DS.Color.accent, lineWidth: 1.5)
                                .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
                        } else if isHovered {
                            Circle()
                                .stroke(DS.Color.contentTertiary, lineWidth: 1)
                                .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
                        }
                        Circle()
                            .fill(tint.swiftUIColor)
                            .frame(width: DS.Size.iconMd, height: DS.Size.iconMd)
                    }
                    .frame(width: DS.Size.swatchDot, height: DS.Size.swatchDot)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredTint = hovering ? tint : (hoveredTint == tint ? nil : hoveredTint)
                }
                .help(tint.rawValue)
                .accessibilityLabel("文件夹颜色：\(tint.rawValue)")
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .frame(height: DS.Size.controlSm)
    }
}

// MARK: - Self-Owned Closure NSMenuItem & Native Responder Anchor

@MainActor
private final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(
        title: String,
        systemImage: String? = nil,
        enabled: Bool = true,
        handler: @escaping () -> Void
    ) {
        self.handler = handler
        super.init(title: title, action: enabled ? #selector(invoke) : nil, keyEquivalent: "")
        self.target = enabled ? self : nil
        self.isEnabled = enabled
        if let systemImage {
            self.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke() {
        handler()
    }
}

private struct NativeContextMenuAnchor: NSViewRepresentable {
    let isEnabled: Bool
    let makeMenu: () -> NSMenu

    final class AnchorNSView: NSView {
        var isEnabled = true
        var makeMenu: (() -> NSMenu)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard isEnabled, !isHiddenOrHasHiddenAncestor else { return nil }
            guard let event = NSApp.currentEvent else { return nil }
            let isContextClick = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            guard isContextClick else { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard isEnabled else { return nil }
            return makeMenu?()
        }
    }

    func makeNSView(context: Context) -> AnchorNSView {
        let view = AnchorNSView()
        view.isEnabled = isEnabled
        view.makeMenu = makeMenu
        return view
    }

    func updateNSView(_ nsView: AnchorNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.makeMenu = makeMenu
    }
}

extension View {
    func nativeContextMenu(isEnabled: Bool = true, makeMenu: @escaping () -> NSMenu) -> some View {
        overlay {
            NativeContextMenuAnchor(isEnabled: isEnabled, makeMenu: makeMenu)
        }
    }
}
