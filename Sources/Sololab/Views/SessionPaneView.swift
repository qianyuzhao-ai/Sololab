import SwiftUI

struct SessionPaneView: View {
    @Bindable var store: WorkbenchStore
    @Bindable var session: AgentSession
    var isSplitPane: Bool = false
    var showComposer: Bool = true
    var onCloseSplitPane: (() -> Void)? = nil

    @State private var isAgentPickerPresented = false
    @State private var isContextPickerPresented = false
    @State private var composerHeight: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var profile: ACPAgentProfile {
        store.profile(for: session)
    }

    private var workspace: WorkspaceProject {
        store.workspace(for: session)
    }

    private let sampleFiles = [
        "DesignTokens.swift",
        "MotionTokens.swift",
        "ACPTransport.swift",
        "MockACPTransport.swift",
        "WorkbenchStore.swift",
        "SessionPaneView.swift",
        "Package.swift"
    ]

    var body: some View {
        VStack(spacing: 0) {
            paneHeader

            ZStack(alignment: .bottom) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            if session.messages.isEmpty {
                                emptySessionCanvas
                            } else {
                                ForEach(session.messages) { message in
                                    messageRow(message)
                                        .id(message.id)
                                }
                            }

                            Color.clear
                                .frame(height: showComposer ? 132 : 36)
                                .id("bottom-anchor")
                        }
                        .padding(.horizontal, isSplitPane ? 18 : 30)
                        .padding(.top, 18)
                        .frame(maxWidth: isSplitPane ? .infinity : 760, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.automatic)
                    .onChange(of: session.messages.last?.content.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                    .onChange(of: session.messages.count) { _, _ in
                        withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .overlay(alignment: .top) {
                    ScrollEdgeFade(direction: .top, height: 18)
                }

                if showComposer {
                    VStack(spacing: 0) {
                        ScrollEdgeFade(direction: .bottom, height: 34)
                        composerDock
                            .padding(.horizontal, isSplitPane ? 14 : 26)
                            .padding(.bottom, 16)
                            .frame(maxWidth: isSplitPane ? .infinity : 780)
                    }
                }
            }
        }
        .background(SololabPalette.canvas)
    }

    // MARK: - Pane Header

    private var paneHeader: some View {
        HStack(spacing: 10) {
            Button {
                isAgentPickerPresented.toggle()
            } label: {
                HStack(spacing: 6) {
                    AgentBadge(profile: profile, compact: isSplitPane)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkTertiary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 8))
            .popover(isPresented: $isAgentPickerPresented, arrowEdge: .bottom) {
                agentPickerPopover
            }

            if !isSplitPane {
                Divider()
                    .frame(height: 14)
                    .overlay(SololabPalette.hairlineStrong)

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkPrimary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(workspace.name)
                        Text("·")
                        Text(profile.commandLinePreview)
                            .font(SololabType.monoSmall)
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(SololabPalette.inkTertiary)
                    .lineLimit(1)
                }
            } else {
                Text(session.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SololabPalette.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Live status capsule
            if let started = session.activeTurnStartedAt, session.status.isActive {
                ElapsedTimerBadge(
                    startDate: started,
                    accent: session.status == .awaitingApproval ? SololabPalette.statusApproval : profile.accent.color
                )
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else {
                HStack(spacing: 5) {
                    Circle()
                        .fill(profile.accent.color.opacity(0.65))
                        .frame(width: 5.5, height: 5.5)
                    Text(profile.transportMode.shortBadge)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SololabPalette.inkTertiary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(SololabPalette.surfaceSubtle)
                )
            }

            if isSplitPane {
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.selectedSessionId = session.id
                        store.layoutMode = .focus
                    }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                .help("Focus this session")

                if let onCloseSplitPane {
                    Button(action: onCloseSplitPane) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 7))
                    .help("Remove pane from Split")
                }
            } else {
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.fluid, reduceMotion: reduceMotion)) {
                        store.toggleInSplit(session)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 11, weight: .medium))
                        Text("Compare")
                            .font(SololabType.caption)
                    }
                    .foregroundStyle(SololabPalette.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 8))
                .help("Open alongside another agent in Split mode")
            }
        }
        .padding(.horizontal, isSplitPane ? 12 : 18)
        .padding(.vertical, 9)
        .background(SololabPalette.canvasElevated.opacity(0.65))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SololabPalette.hairline)
                .frame(height: 1)
        }
        .animation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion), value: session.status)
    }

    // MARK: - Message Stream Rows

    @ViewBuilder
    private func messageRow(_ message: ConversationMessage) -> some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: isSplitPane ? 24 : 96)
                Text(message.content)
                    .font(SololabType.body)
                    .lineSpacing(3.5)
                    .foregroundStyle(SololabPalette.userBubbleInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(SololabPalette.userBubble)
                    )
                    .textSelection(.enabled)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    let accent = message.agentAccent ?? profile.accent
                    Circle()
                        .fill(accent.color)
                        .frame(width: 7, height: 7)
                    Text(message.agentName ?? profile.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(SololabPalette.inkPrimary)

                    if message.outputTokens > 0 {
                        Text("· \(message.outputTokens) tok")
                            .font(.system(size: 11, weight: .regular, design: .monospaced).monospacedDigit())
                            .foregroundStyle(SololabPalette.inkTertiary)
                            .contentTransition(.numericText())
                    }
                    if message.latencyMs > 0 {
                        Text(String(format: "· %.1fs", Double(message.latencyMs) / 1000.0))
                            .font(.system(size: 11, weight: .regular, design: .monospaced).monospacedDigit())
                            .foregroundStyle(SololabPalette.inkTertiary)
                    }
                    Spacer()
                }

                if !message.reasoning.isEmpty || !message.isReasoningComplete {
                    ReasoningDisclosureCard(
                        text: message.reasoning,
                        isComplete: message.isReasoningComplete,
                        durationSeconds: message.reasoningDurationSeconds
                    )
                }

                if !message.toolCalls.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(message.toolCalls) { call in
                            ToolCallRowView(tool: call)
                        }
                    }
                }

                if let permission = message.permissionRequest {
                    PermissionApprovalCard(request: permission) { decision in
                        store.resolvePermission(for: session, requestId: permission.id, decision: decision)
                    }
                }

                if !message.content.isEmpty {
                    MarkdownRendererView(text: message.content)
                        .padding(.top, 2)
                } else if session.status == .streaming || session.status == .thinking {
                    HStack(spacing: 6) {
                        BreathingStatusDot(color: profile.accent.color, isPulsing: true, size: 6)
                        Text(session.status.shortLabel)
                            .font(SololabType.caption)
                            .foregroundStyle(SololabPalette.inkTertiary)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Empty Session Canvas

    private var emptySessionCanvas: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(profile.accent.softFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(profile.accent.subtleBorder, lineWidth: 1)
                        )
                    Image(systemName: profile.symbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(profile.accent.color)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name)
                        .font(.system(size: 16, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(SololabPalette.inkPrimary)
                    Text(profile.tagline)
                        .font(SololabType.body)
                        .foregroundStyle(SololabPalette.inkSecondary)
                }
            }

            HStack(spacing: 8) {
                Label(profile.commandLinePreview, systemImage: "terminal")
                    .font(SololabType.monoSmall)
                    .foregroundStyle(SololabPalette.inkSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(SololabPalette.surfaceSubtle)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("QUICK PROMPTS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(SololabPalette.inkTertiary)

                let prompts = [
                    "帮我重构 ACP 并发流式传输层，并运行测试验证",
                    "评审当前浅色/深色模式的卡片质感与动效阻尼参数",
                    "设计多 Agent 分栏广播与任务队列调度体验"
                ]

                ForEach(prompts, id: \.self) { prompt in
                    Button {
                        store.sendPrompt(prompt, to: session)
                    } label: {
                        HStack {
                            Text(prompt)
                                .font(SololabType.body)
                                .foregroundStyle(SololabPalette.inkPrimary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(SololabPalette.inkTertiary)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .craftCard(cornerRadius: 11, isHoverable: true)
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.985, cornerRadius: 11, hoverFill: .clear))
                }
            }
        }
        .padding(.top, 36)
    }

    // MARK: - Floating Composer Dock

    private var composerDock: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Context file pills row
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        isContextPickerPresented.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text("Context")
                                .font(SololabType.micro)
                        }
                        .foregroundStyle(SololabPalette.inkSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(SololabPalette.surfaceSubtle)
                                .overlay(Capsule(style: .continuous).strokeBorder(SololabPalette.hairline, lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 12))
                    .popover(isPresented: $isContextPickerPresented, arrowEdge: .top) {
                        contextPickerPopover
                    }

                    ForEach(session.contextFiles, id: \.self) { file in
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 9.5))
                                .foregroundStyle(SololabPalette.inkTertiary)
                            Text(file)
                                .font(SololabType.monoSmall)
                                .foregroundStyle(SololabPalette.inkSecondary)
                            Button {
                                withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                                    session.contextFiles.removeAll(where: { $0 == file })
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(SololabPalette.inkTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(SololabPalette.surfaceSubtle.opacity(0.9))
                                .overlay(Capsule(style: .continuous).strokeBorder(SololabPalette.hairline, lineWidth: 1))
                        )
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
            }

            // Input area + Placeholder
            ZStack(alignment: .topLeading) {
                if session.draftInput.isEmpty {
                    Text("Ask \(profile.name)…  (试试输入「运行测试」体验 ACP 权限审批)")
                        .font(SololabType.body)
                        .foregroundStyle(SololabPalette.inkTertiary)
                        .padding(.top, 5)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }

                ComposerTextView(
                    text: $session.draftInput,
                    placeholder: "",
                    onSubmit: {
                        store.sendPrompt(session.draftInput, to: session)
                    },
                    measuredHeight: $composerHeight
                )
                .frame(height: composerHeight)
            }

            // Bottom composer bar
            HStack(spacing: 8) {
                Text(profile.modelLabel)
                    .font(SololabType.monoSmall)
                    .foregroundStyle(SololabPalette.inkTertiary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(SololabPalette.surfaceSubtle)
                    )

                Text("⏎ Send · ⇧⏎ Newline")
                    .font(SololabType.micro)
                    .foregroundStyle(SololabPalette.inkTertiary)

                Spacer()

                // Dynamic Send <-> Stop morphing button
                if session.status.isActive {
                    Button {
                        store.cancelSession(session)
                    } label: {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(SololabPalette.canvasElevated)
                                .frame(width: 9, height: 9)
                            Text("Stop")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(SololabPalette.canvasElevated)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(SololabPalette.inkPrimary)
                        )
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.95, cornerRadius: 16, hoverFill: .clear))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else {
                    let canSend = !session.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        store.sendPrompt(session.draftInput, to: session)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(canSend ? SololabPalette.canvasElevated : SololabPalette.inkTertiary)
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(canSend ? SololabPalette.inkPrimary : SololabPalette.surfaceSubtle)
                            )
                    }
                    .disabled(!canSend)
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.92, cornerRadius: 14, hoverFill: .clear))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: SololabMetrics.composerRadius, style: .continuous)
                .fill(SololabPalette.composerBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: SololabMetrics.composerRadius, style: .continuous)
                        .strokeBorder(SololabPalette.hairlineStrong, lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: SololabMetrics.composerRadius, style: .continuous)
                        .stroke(
                            LinearGradient(colors: [SololabPalette.specularTop, .clear], startPoint: .top, endPoint: .center),
                            lineWidth: 0.75
                        )
                        .clipShape(RoundedRectangle(cornerRadius: SololabMetrics.composerRadius, style: .continuous))
                )
        )
        .shadow(color: SololabPalette.elevatedShadow, radius: 18, x: 0, y: 8)
        .animation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion), value: session.status.isActive)
    }

    // MARK: - Popovers

    private var agentPickerPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SELECT ACP AGENT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(SololabPalette.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 2)

            ForEach(store.agentProfiles.filter(\.isEnabled)) { candidate in
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        store.switchAgent(for: session, to: candidate)
                    }
                    isAgentPickerPresented = false
                } label: {
                    HStack(spacing: 9) {
                        AgentBadge(profile: candidate, compact: true)
                        Spacer()
                        Text(candidate.command)
                            .font(SololabType.monoSmall)
                            .foregroundStyle(SololabPalette.inkTertiary)
                        if candidate.id == profile.id {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(candidate.accent.color)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
            }

            Divider()
                .padding(.vertical, 4)

            Button {
                isAgentPickerPresented = false
                store.isRegistrySheetPresented = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11))
                    Text("Configure ACP CLI Registry…")
                        .font(SololabType.caption)
                    Spacer()
                }
                .foregroundStyle(SololabPalette.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 7))
        }
        .padding(8)
        .frame(width: 280)
    }

    private var contextPickerPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ATTACH WORKSPACE CONTEXT")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(SololabPalette.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            ForEach(sampleFiles, id: \.self) { file in
                let attached = session.contextFiles.contains(file)
                Button {
                    withAnimation(SololabMotion.resolve(SololabMotion.snappy, reduceMotion: reduceMotion)) {
                        if attached {
                            session.contextFiles.removeAll(where: { $0 == file })
                        } else {
                            session.contextFiles.append(file)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: attached ? "checkmark.circle.fill" : "doc.text")
                            .font(.system(size: 11.5))
                            .foregroundStyle(attached ? SololabPalette.statusSuccess : SololabPalette.inkTertiary)
                        Text(file)
                            .font(SololabType.monoSmall)
                            .foregroundStyle(SololabPalette.inkPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 7))
            }
        }
        .padding(8)
        .frame(width: 240)
    }
}
