import SwiftUI

struct DesignLab: View {
    @Environment(\.dismiss) private var dismiss
    @State private var examples = Samples.chats()
    @State private var engine = PreviewMockEngine()
    @State private var index = 1
    var body: some View {
        VStack {
            HStack {
                Text("Design Lab").font(.headline)
                Spacer()
                Picker("样本", selection: $index) {
                    ForEach(examples.indices.prefix(4), id: \.self) { i in Text(examples[i].agent.rawValue).tag(i) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("重置") { examples.forEach(engine.stop); examples = Samples.chats() }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            ConversationView(chat: examples[index], engine: engine) { agent in
                index = examples.firstIndex { $0.agent == agent } ?? 0
            }.id(examples[index].id)
        }.frame(width: 780, height: 590)
    }
}
