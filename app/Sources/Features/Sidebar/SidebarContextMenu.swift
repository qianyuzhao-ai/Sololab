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

// MARK: - Native Folder Context Menu

struct FolderContextMenuContent: View {
    let project: WorkspaceProject
    @Bindable var store: WorkbenchStore

    private var resolvedProject: WorkspaceProject {
        store.allWorkspaceProjects.first { $0.name == project.name } ?? project
    }

    private var folderTintBinding: Binding<ProjectFolderTint> {
        Binding(
            get: { resolvedProject.folderTint },
            set: { tint in
                store.setProjectTint(project.name, tint: tint)
            }
        )
    }

    private var canReveal: Bool {
        store.canRevealInFinder(resolvedProject)
    }

    private var hasChats: Bool {
        store.allSessionsCount(in: resolvedProject.name) > 0
    }

    var body: some View {
        Picker("文件夹颜色", selection: folderTintBinding) {
            ForEach(ProjectFolderTint.allCases) { tint in
                Label(tint.rawValue, systemImage: "circle.fill")
                    .tint(tint.swiftUIColor)
                    .tag(tint)
            }
        }
        .pickerStyle(.palette)

        Divider()

        Button(
            resolvedProject.isPinned ? "取消置顶" : "置顶",
            systemImage: resolvedProject.isPinned ? "pin.slash" : "pin"
        ) {
            store.toggleProjectPin(resolvedProject.name)
        }

        Button("重命名", systemImage: "character.cursor.ibeam") {
            store.beginRenamingProject(resolvedProject.name)
        }

        Button("在 Finder 中显示", systemImage: "folder") {
            store.revealInFinder(resolvedProject)
        }
        .disabled(!canReveal)

        Button("归档项目下的所有聊天", systemImage: "archivebox") {
            store.archiveAllChats(in: resolvedProject.name)
        }
        .disabled(!hasChats)

        Divider()

        Button("移除项目", systemImage: "xmark") {
            store.removeProject(resolvedProject.name)
        }
    }
}

// MARK: - Native Chat Context Menu

struct ChatContextMenuContent: View {
    let chat: Conversation
    @Bindable var store: WorkbenchStore

    var body: some View {
        Button(
            chat.isPinned ? "取消置顶" : "置顶",
            systemImage: chat.isPinned ? "pin.slash" : "pin"
        ) {
            store.togglePin(chat)
        }

        Button("重命名", systemImage: "character.cursor.ibeam") {
            store.beginRenamingChat(chat)
        }

        Button("复制标题", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(chat.title, forType: .string)
        }

        Button("归档聊天", systemImage: "archivebox") {
            store.archiveChat(chat)
        }

        Divider()

        Button("删除聊天", systemImage: "trash", role: .destructive) {
            store.archiveChat(chat)
        }
    }
}
