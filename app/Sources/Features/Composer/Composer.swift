import SwiftUI

struct Composer: View {
    @Bindable var chat: Conversation
    let engine: any CoreEngineClient
    let selectAgent: (Agent) -> Void
    @State private var height: CGFloat = DS.Size.editorMinHeight

    private var busy: Bool { chat.running || chat.waiting }
    private var disabled: Bool {
        !busy && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if !chat.files.isEmpty {
                HStack(spacing: DS.Space.sm) {
                    ForEach(chat.files, id: \.self) { file in
                        ContextPill(URL(fileURLWithPath: file).lastPathComponent, systemImage: "doc.text") {
                            chat.files.removeAll { $0 == file }
                        }
                    }
                }
                .padding(.horizontal, DS.Space.xs)
                .padding(.top, DS.Space.xs)
            }

            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text("向 \(chat.agent.rawValue) 提问…")
                        .font(DS.Typography.bodyReading)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .allowsHitTesting(false)
                }
                Editor(text: $chat.draft, height: $height) { engine.send(chat) }
                    .frame(height: height)
            }
            .padding(.horizontal, DS.Space.xs)
            .padding(.top, chat.files.isEmpty ? DS.Space.xs : 0)

            HStack(spacing: DS.Space.md) {
                IconButton("at", label: "附加 UTF-8 文本文件（共 256 KB 以内）") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    for url in panel.urls where !chat.files.contains(url.path) {
                        chat.files.append(url.path)
                    }
                }
                .disabled(busy)

                AgentPicker(chat: chat, selectAgent: selectAgent)
                    .disabled(busy)

                Spacer()

                ActionButton(
                    busy ? "停止" : "发送",
                    systemImage: busy ? "stop.fill" : "arrow.up",
                    variant: busy ? .destructive : .primary
                ) {
                    if busy { engine.stop(chat) } else { engine.send(chat) }
                }
                .disabled(disabled)
            }
        }
        .padding(DS.Space.md)
        .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 1)
        )
        .dsShadow(DS.Shadow.floating)
    }
}
