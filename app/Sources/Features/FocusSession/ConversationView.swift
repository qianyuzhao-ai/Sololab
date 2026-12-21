import SwiftUI

struct ConversationView: View {
    let chat: Conversation
    let engine: any CoreEngineClient
    let selectAgent: (Agent) -> Void
    @State private var follow = true
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if chat.blocks.isEmpty {
                        ContentUnavailableView("新会话", systemImage: "text.bubble",
                            description: Text("在 \(chat.project) 中预览 \(chat.agent.rawValue) 的模拟回复"))
                            .padding(.top, 100)
                    }
                    ForEach(chat.blocks.indices, id: \.self) { i in
                        BlockView(block: chat.blocks[i]) { engine.answer($0, in: chat) }
                    }
                    Color.clear.frame(height: 22).id("bottom")
                }
                .frame(maxWidth: WorkbenchStyle.readingWidth, alignment: .leading)
                .padding(.horizontal, 32).frame(maxWidth: .infinity)
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting { follow = false }
                if phase == .idle {
                    follow = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 24
                }
            }
            .onChange(of: chat.blocks.last) {
                if follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !follow {
                    Button("回到最新", systemImage: "arrow.down") {
                        follow = true; proxy.scrollTo("bottom", anchor: .bottom)
                    }.buttonStyle(.bordered).padding(6)
                }
            }
        }
        Composer(chat: chat, engine: engine, selectAgent: selectAgent)
            .frame(maxWidth: WorkbenchStyle.readingWidth).padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 22)
    }
}
