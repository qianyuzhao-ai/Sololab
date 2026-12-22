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
                        ContentUnavailableView(
                            "新会话",
                            systemImage: "text.bubble",
                            description: Text(
                                chat.project.map { "在 \($0) 中与 \(chat.agent.rawValue) (\(chat.model)) 对话" }
                                    ?? "在独立聊天中与 \(chat.agent.rawValue) (\(chat.model)) 对话"
                            )
                        )
                        .padding(.top, DS.Space.xxxl)
                    }
                    ForEach(chat.blocks.indices, id: \.self) { i in
                        BlockView(block: chat.blocks[i]) { engine.answer($0, in: chat) }
                    }
                    Color.clear.frame(height: DS.Space.xxl).id("bottom")
                }
                .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                .padding(.horizontal, DS.Space.xxxl)
                .frame(maxWidth: .infinity)
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting { follow = false }
                if phase == .idle {
                    follow = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - DS.Space.xxl
                }
            }
            .onChange(of: chat.blocks.last) {
                if follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !follow {
                    HStack(spacing: 0) {
                        ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary) {
                            follow = true
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                    .dsShadow(DS.Shadow.floating)
                    .padding(DS.Space.sm)
                }
            }
        }
        if let error = chat.syncError {
            Text(error).font(DS.Typography.control).foregroundStyle(DS.Color.contentSecondary)
        }
        Composer(chat: chat, engine: engine, selectAgent: selectAgent)
            .disabled(chat.syncing)
            .frame(maxWidth: DS.Size.readingMaxWidth)
            .padding(.horizontal, DS.Space.xxxl)
            .padding(.top, DS.Space.md)
            .padding(.bottom, DS.Space.xl)
    }
}
