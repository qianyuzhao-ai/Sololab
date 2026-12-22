import SololabCore
import SwiftUI

struct ConversationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: Conversation
    let engine: any CoreEngineClient
    var catalog: SessionCatalog? = nil
    let selectAgent: (Agent) -> Void
    var autoFollowOutput = true
    var sendShortcut: SendShortcut = .returnKey
    @State private var follow = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if chat.blocks.isEmpty && chat.native != nil {
                        ContentUnavailableView(
                            chat.syncing ? "正在加载会话" : "暂无可显示的消息",
                            systemImage: "text.bubble"
                        )
                        .padding(.top, DS.Space.xxxl)
                    } else if chat.blocks.isEmpty {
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
                    Color.clear
                        .frame(height: DS.Size.conversationBottomBuffer)
                        .id("bottom")
                }
                .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                .padding(.horizontal, DS.Space.xxxl)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting { follow = false }
                if phase == .idle {
                    let threshold = DS.Size.conversationBottomBuffer + DS.Space.xxl
                    let atBottom = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - threshold
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        follow = atBottom
                    }
                }
            }
            .onAppear {
                follow = autoFollowOutput
            }
            .onChange(of: autoFollowOutput) { _, enabled in
                if enabled {
                    follow = true
                    proxy.scrollTo("bottom", anchor: .bottom)
                } else {
                    follow = false
                }
            }
            .onChange(of: chat.blocks.last) {
                if autoFollowOutput && follow { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: DS.Space.md) {
                    VStack(spacing: DS.Space.sm) {
                        if !follow {
                            ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary) {
                                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                                    follow = true
                                }
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }

                        if let error = chat.syncError {
                            Text(error).font(DS.Typography.control).foregroundStyle(DS.Color.contentSecondary)
                        }
                        Composer(
                            chat: chat,
                            engine: engine,
                            catalog: catalog,
                            selectAgent: selectAgent,
                            sendShortcut: sendShortcut
                        )
                            .disabled(chat.syncing && chat.blocks.isEmpty)
                    }
                    .frame(maxWidth: DS.Size.readingMaxWidth)
                    .padding(.horizontal, DS.Space.xxxl)
                    .padding(.top, DS.Space.sm)
                    .padding(.bottom, DS.Space.xl)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}
