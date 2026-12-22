import SwiftUI

struct DesignLab: View {
    @Environment(\.dismiss) private var dismiss
    @State private var examples = Samples.chats()
    @State private var engine = PreviewMockEngine()
    @State private var index = 1

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Space.md) {
                Text("Design Lab")
                    .font(DS.Typography.title)
                    .tracking(DS.Typography.titleTracking)
                    .foregroundStyle(DS.Color.contentPrimary)
                Spacer()
                Picker("样本", selection: $index) {
                    ForEach(examples.indices.prefix(4), id: \.self) { i in
                        Text(examples[i].agent.rawValue).tag(i)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer()
                ActionButton("重置", variant: .secondary) {
                    examples.forEach(engine.stop)
                    examples = Samples.chats()
                }
                ActionButton("完成", variant: .primary) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(DS.Space.xl)

            ConversationView(chat: examples[index], engine: engine) { agent in
                index = examples.firstIndex { $0.agent == agent } ?? 0
            }
            .id(examples[index].id)
        }
        .background(DS.Color.surfaceCanvas)
        .frame(width: 780, height: 590)
    }
}
