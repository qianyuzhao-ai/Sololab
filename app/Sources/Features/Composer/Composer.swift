import SwiftUI

struct Composer: View {
    @Bindable var chat: Conversation
    let engine: any CoreEngineClient
    let selectAgent: (Agent) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 28
    private var busy: Bool { chat.running || chat.waiting }
    private var disabled: Bool { !busy && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !chat.files.isEmpty {
                HStack {
                    ForEach(chat.files, id: \.self) { file in
                        Button { chat.files.removeAll { $0 == file } } label: {
                            HStack { Text(file); Image(systemName: "xmark") }.font(.caption).padding(6)
                                .background(.primary.opacity(0.06), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            ZStack(alignment: .topLeading) {
                if chat.draft.isEmpty {
                    Text("向 \(chat.agent.rawValue) 提问…").foregroundStyle(.secondary).font(.system(size: 15))
                        .allowsHitTesting(false)
                }
                Editor(text: $chat.draft, height: $height) { engine.send(chat) }
                    .frame(height: height)
            }.padding(.horizontal, 4)
            HStack(spacing: 12) {
                Menu {
                    ForEach(["MessageView.swift", "App.swift", "Package.swift"], id: \.self) { file in
                        Button(file) { chat.files.append(file) }.disabled(chat.files.contains(file))
                    }
                } label: { Image(systemName: "at").font(.system(size: 16)).frame(width: 26, height: 26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("附加模拟文件")
                AgentPicker(chat: chat, selectAgent: selectAgent).disabled(busy)
                Spacer()
                Button {
                    if busy { engine.stop(chat) } else { engine.send(chat) }
                } label: {
                    Image(systemName: busy ? "stop.fill" : "arrow.up")
                        .font(.system(size: busy ? 12 : 16, weight: .semibold))
                        .foregroundStyle(scheme == .dark ? .black : .white)
                        .frame(width: 32, height: 32)
                        .background(.primary.opacity(disabled ? 0.22 : 0.93), in: Circle())
                }.buttonStyle(.plain).disabled(disabled).accessibilityLabel(busy ? "停止" : "发送")
            }
        }
        .padding(14)
        .background(scheme == .dark ? Color(white: 0.145) : .white, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(scheme == .dark ? 0.10 : 0)))
        .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.075), radius: 15, y: 5)
    }
}
