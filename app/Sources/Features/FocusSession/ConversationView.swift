import SololabCore
import SwiftUI

struct ConversationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(TranscriptNavigation.self) private var navigation: TranscriptNavigation?
    let chat: Conversation
    let engine: any CoreEngineClient
    var catalog: SessionCatalog? = nil
    var projectInfo: WorkspaceProject? = nil
    let selectAgent: (Agent) -> Void
    var autoFollowOutput = true
    var sendShortcut: SendShortcut = .returnKey
    var showScreenshotButton = false
    var onTriggerScreenshot: (() -> Void)? = nil
    @State private var follow = true
    @State private var manualScroll = false
    @State private var isNearBottom = true
    @State private var isCompactWidth = false

    private var horizontalInset: CGFloat {
        isCompactWidth ? DS.Space.xl : DS.Space.xxxl
    }

    private var activeWorkspaceRoot: String? {
        if let path = projectInfo?.path, !path.isEmpty {
            return (path as NSString).expandingTildeInPath
        }
        if let cwd = chat.native?.cwd, !cwd.isEmpty {
            return (cwd as NSString).expandingTildeInPath
        }
        return nil
    }

    nonisolated static func nearBottom(_ geometry: ScrollGeometry) -> Bool {
        // Pulling down on a conversation that already fits shouldn't show the button.
        guard geometry.contentSize.height > geometry.containerSize.height else { return true }
        // visibleRect extends behind the composer.
        let readingBottom = geometry.visibleRect.maxY - geometry.contentInsets.bottom
        return geometry.contentSize.height - readingBottom <= DS.Space.xxxl * 2
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keep the failure reason visible even when a cached transcript is scrolled to the end.
            if let error = chat.syncError, chat.piBranchStatus == nil {
                SessionSyncFailureView(
                    chat: chat,
                    reason: error,
                    projectMissing: projectInfo?.directoryMissing == true
                )
                .frame(maxWidth: DS.Size.readingMaxWidth)
                .padding(.horizontal, horizontalInset)
                .padding(.top, DS.Space.xl)
            }
            transcript
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width > 0 && proxy.size.width < DS.Size.compactReadingThreshold
        } action: { compact in
            isCompactWidth = compact
        }
    }

    private var transcript: some View {
        let turns = TurnGrouping.split(chat.blocks)
        let running = chat.running
        let tracking = navigation?.tracksViewport == true

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xxl) {
                    if chat.agent == .pi, let environment = chat.piEnvironment {
                        JSONTreeSectionView(
                            title: "Pi 会话环境 · 已加载技能与扩展",
                            rawText: environment,
                            defaultExpanded: false
                        )
                    }
                    if turns.isEmpty && chat.syncError == nil {
                        EmptySessionStageView(chat: chat, projectInfo: projectInfo)
                    }
                    ForEach(turns) { turn in
                        TranscriptTurn(
                            raw: turn,
                            isLastTurn: turn.id == turns.count - 1,
                            running: running && turn.id == turns.count - 1,
                            chat: chat,
                            engine: engine
                        )
                        .equatable()
                        .id(TranscriptAnchor.turn(turn.id))
                        .onGeometryChange(for: Bool.self) { geometry in
                            guard tracking, turn.prompt != nil else { return false }
                            let frame = geometry.frame(in: .scrollView(axis: .vertical))
                            // Include the inter-turn gap, so only one row owns the top reading edge.
                            return frame.minY <= DS.Space.xl && frame.maxY > DS.Space.xl - DS.Space.xxl
                        } action: { current in
                            if current { navigation?.visibleTurn = turn.id }
                        }
                    }

                    if chat.syncError == nil, projectInfo?.directoryMissing == true {
                        SessionStatusBanner(
                            icon: "folder.badge.questionmark",
                            message: "项目原目录不可访问，历史记录保持只读。请在侧边栏右键重新定位目录。",
                            isWarning: true
                        )
                    } else if chat.syncError == nil, chat.origin == .interrupted && !chat.running && !chat.isExternallyLocked {
                        SessionStatusBanner(
                            icon: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90",
                            message: "上一轮对话在完成前中断，已保留最后保存的本地记录。发送新消息将继续会话。"
                        )
                    }

                    if let diagnostic = chat.lastDiagnostic, !diagnostic.isEmpty {
                        JSONTreeSectionView(
                            title: "CLI 脱敏诊断输出（stderr）",
                            rawText: diagnostic,
                            defaultExpanded: false
                        )
                    }

                    Color.clear
                        .frame(height: DS.Space.xxl)
                        .id("bottom")
                }
                .padding(.top, DS.Space.xl)
                .envWorkspaceRoot(activeWorkspaceRoot)
                .frame(maxWidth: DS.Size.readingMaxWidth, alignment: .leading)
                .padding(.horizontal, horizontalInset)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .onScrollGeometryChange(for: Bool.self, of: Self.nearBottom) { _, nearBottom in
                isNearBottom = nearBottom
            }
            .onScrollPhaseChange { _, phase, context in
                if phase == .tracking || phase == .interacting {
                    manualScroll = true
                    follow = false
                }
                if phase == .idle && manualScroll {
                    manualScroll = false
                    follow = Self.nearBottom(context.geometry)
                }
            }
            .onChange(of: navigation?.request) { _, request in
                guard let request else { return }
                manualScroll = false
                follow = false
                if case .turn = request.anchor {
                    withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(request.anchor, anchor: .top)
                    }
                }
            }
            .onChange(of: navigation?.revealed) { _, target in
                guard let target else { return }
                withAnimation(DS.Motion.resolved(DS.Motion.panel, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(target.anchor, anchor: .center)
                }
            }
            .onChange(of: autoFollowOutput) { _, enabled in
                if enabled {
                    follow = true
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { old, new in
                // Most deltas stay on the same line. Follow only actual layout growth.
                guard new > old, chat.running, autoFollowOutput, follow else { return }
                withAnimation(reduceMotion ? nil : DS.Motion.press) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: chat.running) { _, running in
                // The final snapshot can add a footer or replace a partial Markdown block.
                if !running && autoFollowOutput && follow {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: chat.blocks.count) { previous, count in
                // History may arrive after the empty state has already been laid out.
                let loadedHistory = previous == 0 && count > 0
                if !chat.running && follow && (loadedHistory || autoFollowOutput) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: DS.Space.md) {
                    Group {
                        if let branch = chat.piBranchStatus {
                            piBranchPanel(branch)
                        } else if chat.isComposerLocked {
                            lockedComposer
                        } else {
                            Composer(
                                chat: chat,
                                engine: engine,
                                catalog: catalog,
                                projectPath: projectInfo?.path,
                                selectAgent: selectAgent,
                                sendShortcut: sendShortcut,
                                showScreenshotButton: showScreenshotButton,
                                onTriggerScreenshot: onTriggerScreenshot
                            )
                            .disabled((chat.syncing && chat.blocks.isEmpty) || projectInfo?.directoryMissing == true)
                        }
                    }
                    .frame(maxWidth: DS.Size.readingMaxWidth)
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, DS.Space.sm)
                    .padding(.bottom, DS.Space.xl)
                    .frame(maxWidth: .infinity)
                }
                // Keep the scroll inset and the composer's glass surface stable during transitions.
                .overlay(alignment: .top) {
                    ZStack {
                        if !isNearBottom && !turns.isEmpty {
                            ActionButton("回到最新", systemImage: "arrow.down", variant: .secondary) {
                                follow = true
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                            .transition(.opacity)
                        }
                    }
                    .alignmentGuide(.top) { $0[.bottom] }
                    .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion), value: isNearBottom)
                }
            }
        }
    }

    private func piBranchPanel(_ status: PiBranchStatus) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if status == .snapshot {
                Label("Pi 分支快照 · 只读", systemImage: "archivebox")
                    .font(DS.Typography.controlSemibold)
                Text("这里保留了同步前的完整记录。请从侧栏选择原会话或新分支继续。")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
            } else {
                Label("检测到 Pi 扩展切换了会话分支", systemImage: "arrow.triangle.branch")
                    .font(DS.Typography.controlSemibold)
                Text("刷新侧栏可加载新分支。从原分支同步会按原 ID 加载当前记录，并将这里的内容另存为只读快照。草稿和队列会保留。")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let notice = chat.syncError ?? chat.piBranchNotice {
                    Text(verbatim: notice)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .textSelection(.enabled)
                }
                HStack(spacing: DS.Space.md) {
                    ActionButton("刷新侧栏", systemImage: "arrow.clockwise", variant: .primary) {
                        Task { await engine.refreshPiBranches(in: chat) }
                    }
                    ActionButton("从原分支同步") {
                        Task { await engine.recoverOriginalPiSession(chat) }
                    }
                    .disabled(projectInfo?.directoryMissing == true)
                    if chat.syncing { ProgressView().controlSize(.small) }
                }
                .disabled(chat.syncing)
            }
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.Space.xl)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
    }

    private var lockedComposer: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
        return HStack(spacing: DS.Space.lg) {
            Image(systemName: "lock")
                .font(DS.Typography.title)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Text(chat.syncError != nil ? "会话同步失败，暂时无法发送" : "该会话正在其他终端或编辑器中运行")
                    .font(DS.Typography.controlSemibold)
                Text(chat.syncError != nil ? "同步成功后即可继续，已有草稿会保留。" : "关闭后点击重试即可在此继续，已有草稿与附件已完整保留。")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
            .lineLimit(2)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)
            Divider()
                .frame(height: DS.Space.xxl)
            Button {
                Task { await engine.sync(chat, checkAccess: true) }
            } label: {
                Text(chat.syncing ? "检查中…" : "重试")
                    .font(DS.Typography.controlMedium)
                    .padding(.horizontal, DS.Space.md)
                    .frame(minHeight: DS.Size.controlMd)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(chat.syncing)
        }
        .foregroundStyle(DS.Color.contentPrimary)
        .padding(.leading, DS.Space.xxl)
        .padding(.trailing, DS.Space.lg)
        .padding(.vertical, DS.Space.xl)
        .background(DS.Color.surfaceCanvas, in: shape)
        .overlay(shape.strokeBorder(DS.Color.borderElevated, lineWidth: 1))
    }
}

private extension View {
    func envWorkspaceRoot(_ root: String?) -> some View {
        environment(\.markdownWorkspaceRoot, root)
    }
}

// Resolve process groups and copyable Markdown only for turns that changed.
// Observation still tracks changes to the chat's agent and project in body.
private struct TranscriptTurn: View, Equatable {
    let raw: TurnGrouping.RawTurn
    let isLastTurn: Bool
    let running: Bool
    let chat: Conversation
    let engine: any CoreEngineClient
    @State private var historyActionError: String?

    private var canSubmitAnswers: Bool {
        raw.followingPrompt == nil && (!chat.running || engine.canSteer(for: chat)) &&
            !chat.waiting && !chat.syncing && !chat.isComposerLocked && chat.pendingInterjection == nil
    }

    private var questionnaireExternallySuperseded: Bool {
        chat.pendingInterjection != nil || chat.isComposerLocked
    }

    private var canMutateHistory: Bool {
        !chat.running && !chat.waiting && !chat.syncing && !chat.isComposerLocked && chat.native != nil
    }

    private var rewindCursorID: String? {
        guard canMutateHistory,
              let cid = raw.prompt?.cursor?.rewindCursorId,
              !cid.isEmpty else {
            return nil
        }
        return cid
    }

    private var forkTarget: (cursorID: String?, upToBlockCount: Int, prefill: (text: String, files: [String])?)? {
        guard canMutateHistory, let prompt = raw.prompt else { return nil }
        if let cid = prompt.cursor?.forkCursorId, !cid.isEmpty {
            if cid.hasPrefix("before:") {
                return (cid, prompt.blockIndex, (prompt.text, prompt.localPaths))
            }
            return (cid, raw.endBlockIndex, nil)
        }
        if chat.canFork && isLastTurn {
            return (nil, raw.endBlockIndex, nil)
        }
        return nil
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.chat === rhs.chat && lhs.engine === rhs.engine &&
            lhs.isLastTurn == rhs.isLastTurn &&
            lhs.running == rhs.running && lhs.raw == rhs.raw
    }

    var body: some View {
        let activeRewindID = rewindCursorID
        let activeFork = forkTarget

        ConversationTurnView(
            turn: TurnGrouping.render(raw, running: running),
            agent: chat.agent,
            workspaceName: chat.project,
            answer: { engine.answer($0, in: chat) },
            submitAnswers: canSubmitAnswers ? { text in
                guard canSubmitAnswers else { return }
                engine.submitAnswers(text, in: chat)
            } : nil,
            cancelSubagent: running ? { childID in
                engine.cancelSubagent(childID, in: chat)
            } : nil,
            onRewindAndEdit: (activeRewindID != nil && raw.prompt != nil) ? {
                guard let cid = activeRewindID, let prompt = raw.prompt else { return }
                Task {
                    historyActionError = await engine.rewindAndEdit(
                        fromPromptBlockAt: prompt.blockIndex,
                        cursorID: cid,
                        in: chat
                    )
                }
            } : nil,
            onForkFromTurn: activeFork != nil ? {
                guard let target = activeFork else { return }
                Task {
                    historyActionError = await engine.forkSession(
                        from: chat,
                        upToBlockCount: target.upToBlockCount,
                        cursorID: target.cursorID,
                        prefillDraft: target.prefill
                    )
                }
            } : nil,
            isQuestionnaireSuperseded: questionnaireExternallySuperseded
        )
        .alert("操作未完成", isPresented: Binding(
            get: { historyActionError != nil },
            set: { if !$0 { historyActionError = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(historyActionError ?? "")
        }
    }
}
