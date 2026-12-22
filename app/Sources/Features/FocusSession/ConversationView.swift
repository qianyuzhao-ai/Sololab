import SololabCore
import SwiftUI

struct ConversationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let chat: Conversation
    let engine: any CoreEngineClient
    var catalog: SessionCatalog? = nil
    var projectInfo: WorkspaceProject? = nil
    let selectAgent: (Agent) -> Void
    var autoFollowOutput = true
    var sendShortcut: SendShortcut = .returnKey
    @State private var follow = true

    var body: some View {
        let turns = TurnGrouping.build(blocks: chat.blocks, isSessionRunning: chat.running)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xxl) {
                    if turns.isEmpty {
                        EmptySessionStageView(chat: chat, projectInfo: projectInfo)
                    } else {
                        ForEach(turns) { turn in
                            ConversationTurnView(
                                turn: turn,
                                agent: chat.agent,
                                workspaceName: chat.project,
                                answer: { choice in engine.answer(choice, in: chat) }
                            )
                        }
                    }

                    if projectInfo?.directoryMissing == true {
                        SessionStatusBanner(
                            icon: "folder.badge.questionmark",
                            message: "项目原目录不可访问，历史记录保持只读。请在侧边栏右键重新定位目录。",
                            isWarning: true
                        )
                    } else if chat.origin == .interrupted && !chat.running {
                        SessionStatusBanner(
                            icon: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90",
                            message: "上一轮对话在完成前中断，已保留最后保存的本地记录。发送新消息将继续会话。"
                        )
                    }

                    Color.clear
                        .frame(height: DS.Space.xxl)
                        .id("bottom")
                }
                .padding(.top, DS.Space.xl)
                .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                .padding(.horizontal, DS.Space.xxxl)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting { follow = false }
                if phase == .idle {
                    let threshold = DS.Space.xxxl * 2
                    let atBottom = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - threshold
                    if follow != atBottom {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            follow = atBottom
                        }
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
            .onChange(of: chat.streamRevision) {
                if autoFollowOutput && follow {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: chat.blocks.count) {
                if autoFollowOutput && follow {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: DS.Space.md) {
                    VStack(spacing: DS.Space.sm) {
                        if !follow && !turns.isEmpty {
                            ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary) {
                                withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                                    follow = true
                                }
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }

                        if let error = chat.syncError {
                            SessionStatusBanner(
                                icon: "exclamationmark.circle",
                                message: error,
                                isWarning: true
                            )
                        }

                        Composer(
                            chat: chat,
                            engine: engine,
                            catalog: catalog,
                            selectAgent: selectAgent,
                            sendShortcut: sendShortcut
                        )
                        .disabled((chat.syncing && chat.blocks.isEmpty) || projectInfo?.directoryMissing == true)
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
