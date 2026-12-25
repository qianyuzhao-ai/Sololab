import SwiftUI

struct WorkspacePreviewSheet: View {
    let controller: RightSidebarController
    let chat: Conversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: DS.Space.md) {
            HStack(spacing: DS.Space.md) {
                Text(controller.selection?.path ?? "任务计划")
                    .font(DS.Typography.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                IconButton("xmark", label: "关闭宽幅查看") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            InspectorEditToggle(controller: controller)
            if let markdown = controller.planMarkdown {
                ScrollView {
                    MarkdownStreamView(text: markdown, isStreaming: false)
                        .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                        .padding(DS.Space.lg)
                        .frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: .all)
            } else if let selection = controller.selection, let preview = controller.preview {
                switch preview {
                case let .diff(sections):
                    InlineCodeView(sections: sections) { step in
                        dismiss()
                        controller.navigation.go(to: .tool(step))
                    }
                case let .source(lines):
                    InlineCodeView(source: lines)
                default:
                    InspectorMediaView(preview: preview) { controller.open(selection, reveal: true) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(DS.Space.xl)
        .frame(width: DS.Size.workspacePreviewSheetWidth, height: DS.Size.workspacePreviewSheetHeight)
        .background(DS.Color.surfaceCanvas)
        .environment(\.markdownWorkspaceRoot, controller.root)
    }
}
