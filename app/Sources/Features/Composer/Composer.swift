import AppKit
import SololabCore
import SwiftUI

struct Composer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Bindable var chat: Conversation
    let engine: any CoreEngineClient
    var catalog: SessionCatalog? = nil
    var projectPath: String? = nil
    let selectAgent: (Agent) -> Void
    var sendShortcut: SendShortcut = .returnKey
    var showScreenshotButton: Bool = false
    var onTriggerScreenshot: (() -> Void)? = nil
    @State private var height: CGFloat = DS.Size.editorMinHeight
    @State private var isFocused = false
    @State private var isDropTargeted = false
    @State private var editorTargeted = false
    @State private var skippedFiles: [String] = []
    @State private var slashPicker = SlashPickerState()
    @State private var dismissedSlashDraft: String?
    @State private var localSkillsRevision = SkillCatalog.localSkillsRevision

    private var busy: Bool { chat.running || chat.waiting }
    private var hasInput: Bool { chat.hasDraftInput }
    private var canAttach: Bool { isEnabled && chat.canAttachFiles }
    private var hasQueueTray: Bool { chat.pendingInterjection != nil || !chat.queuedPrompts.isEmpty }
    private var disabled: Bool {
        chat.requestingBrowser || chat.syncing || chat.syncError != nil || (!busy && (!hasInput || chat.attachmentCheckID != nil))
    }

    private var queueShortcutHint: String {
        sendShortcut == .commandReturn ? "⌘⏎" : "⏎"
    }

    private var interjectShortcutHint: String {
        sendShortcut == .commandReturn ? "⌥⌘⏎" : "⌘⏎"
    }

    private var placeholder: String {
        if busy { return "输入下一条消息：\(queueShortcutHint) 排队，\(interjectShortcutHint) 插话…" }
        return "向 \(chat.agent.rawValue) 提问，输入 / 选择技能，或拖入图片、视频和文件…"
    }

    private var submitTooltip: String {
        if busy { return "停止当前回复" }
        if chat.syncError != nil { return "请先重试加载会话，草稿会保留" }
        return sendShortcut == .commandReturn ? "发送  ⌘⏎" : "发送  ⏎"
    }

    private var idleOrStopVariant: ActionButton.Variant {
        busy ? .destructive : .primary
    }

    private var effectiveProjectPath: String? {
        projectPath ?? chat.native?.cwd
    }

    private var activeSlashQuery: String? {
        guard !chat.isComposerLocked, dismissedSlashDraft != chat.draft else { return nil }
        return SkillCatalog.activeSlashQuery(in: chat.draft)
    }

    private var slashRefreshTrigger: SlashRefreshTrigger {
        guard let query = activeSlashQuery else {
            return SlashRefreshTrigger(
                query: nil,
                agent: chat.agent,
                chatCommands: [],
                catalogCommands: [],
                projectPath: nil,
                localRevision: 0
            )
        }
        return SlashRefreshTrigger(
            query: query,
            agent: chat.agent,
            chatCommands: chat.availableCommands,
            catalogCommands: catalog?.availableCommands ?? [],
            projectPath: effectiveProjectPath,
            localRevision: localSkillsRevision
        )
    }

    private var activeSlashCommandContext: (command: String, argumentHint: String?, showBrowserMCPHint: Bool)? {
        guard !busy, !slashPicker.isVisible else { return nil }
        return SkillCatalog.activeCommandContext(
            in: chat.draft,
            agent: chat.agent,
            chatCommands: chat.availableCommands,
            catalogCommands: catalog?.availableCommands ?? []
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            if chat.agent == .pi && chat.blocks.isEmpty && chat.syncError == nil {
                Text("Pi 的工具审批由扩展控制。未配置审批扩展时，工具可能直接执行。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(2)
            }

            if chat.agent == .pi, let last = chat.piNotices.last {
                DisclosureGroup {
                    ScrollView {
                        Text(chat.piNotices.joined(separator: "\n\n"))
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: DS.Size.editorMaxHeight)
                } label: {
                    Text(last)
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(2)
                        .help(last)
                }
            }

            if chat.piCommandRequest != nil && activeSlashQuery != nil {
                Text("正在读取当前项目的 Pi 命令…")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            if let notice = chat.composerNotice {
                HStack(spacing: DS.Space.sm) {
                    Text(notice)
                        .font(DS.Typography.control)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(3)
                        .help(notice)
                    Spacer(minLength: DS.Space.xs)
                    IconButton("xmark", label: "关闭发送提示") { chat.composerNotice = nil }
                }
            } else if chat.attachmentCheckID != nil {
                Text("正在检查附件与 Pi 适配器能力…")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
            }

            if let fallbackNotice = chat.modelFallbackPrompt, !busy {
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.statusWarning)
                        .accessibilityHidden(true)

                    Text(fallbackNotice)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: DS.Space.xs)

                    if let catalog, !catalog.models.isEmpty {
                        ActionButton(
                            hasInput ? "改用默认模型发送" : "切回默认模型",
                            variant: .secondary,
                            size: .compact
                        ) {
                            chat.fallbackToCatalogDefaultModel(catalog)
                            if hasInput {
                                ComposerInsertionCenter.shared.notifyUserSent()
                                engine.send(chat)
                            }
                        }
                        .fixedSize()
                    }

                    IconButton("xmark", label: "关闭模型提示") {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            chat.modelFallbackPrompt = nil
                        }
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.sm)
                .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
                .transition(.opacity)
            }

            if let commandOutput = chat.commandOutput {
                EphemeralCommandOutputPanel(output: commandOutput) {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        chat.commandOutput = nil
                    }
                }
                .transition(.opacity)
            }

            if slashPicker.isVisible {
                SlashSkillPickerPanel(
                    picker: slashPicker,
                    onSelect: { entry in applySkill(entry) }
                )
                .transition(.opacity)
            }

            if hasQueueTray {
                ComposerQueueTray(
                    pendingInterjection: chat.pendingInterjection,
                    queuedPrompts: chat.queuedPrompts,
                    isBusy: busy,
                    isSyncing: chat.syncing || chat.syncError != nil,
                    onCancelInterjection: {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            chat.cancelPendingInterjection(restoreToDraft: true)
                        }
                    },
                    onSendNext: {
                        engine.sendNextQueued(in: chat)
                    },
                    onClearQueue: {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            chat.clearQueuedPrompts()
                        }
                    },
                    onInterjectItem: { id in
                        engine.sendQueuedNow(id, in: chat)
                    },
                    onEditItem: { id in
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            chat.loadQueuedPromptForEditing(id: id)
                        }
                    },
                    onRemoveItem: { id in
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            chat.removeQueuedPrompt(id: id)
                        }
                    }
                )
                .transition(.opacity)
            }

            if !chat.files.isEmpty {
                AttachmentPreviewStrip(files: chat.files) { file in
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        chat.files.removeAll { $0 == file }
                    }
                }
                .id(chat.id)
            }

            if engine.browser.owns(chat) {
                if let recovery = chat.browserReport?.failure {
                    BrowserRecoveryRow(recovery: recovery)
                } else if chat.browserBlankPageWarning {
                    Text("检测到最新浏览器页面仍为空白页（about:blank），目标站点可能拦截跳转或未完成加载；继续前请先核对实际标签页网址。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.statusWarning)
                        .lineLimit(2)
                }
                let browserLoopCount = chat.running ? chat.currentTurnBrowserCallCount : 0
                let fullAccessBrowserTip = (chat.agent == .agy && chat.modeId == Agent.agyFullAccess)
                    ? "浏览敏感网页时建议切换为「默认权限」，以覆盖对本地临时快照的独立读取。"
                    : nil
                HStack(spacing: DS.Space.sm) {
                    let noRecord = chat.browserReport == .noRecord
                    let baseHelp = noRecord
                        ? "本轮未收到 Chrome 工具记录，无法确认网页操作是否执行。"
                        : "仅当前会话已获得 Chrome 授权。"
                    Label(noRecord ? "Chrome 已授权 · 本轮无操作记录" : "本会话已授权 Chrome", systemImage: "globe")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                        .help(fullAccessBrowserTip.map { "\(baseHelp)\n\($0)" } ?? baseHelp)
                    Spacer()
                    ActionButton(busy ? "停止并撤权" : "撤销授权") {
                        if busy { engine.stop(chat) }
                        engine.browser.revoke(chat)
                    }
                }
                if browserLoopCount >= 10 {
                    Text("当前网页内容较长（本轮已连续操作 \(browserLoopCount) 次），若长时间未定位到目标，可停止后在 Chrome 中滚至目标区域再继续。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(2)
                }
            } else if engine.browser.supports(chat.agent) {
                if engine.browser.status == .unconfirmed {
                    let warning = "无法确认 Chrome 已断开。请关闭 Chrome 远程调试，待旧进程退出后重试。"
                    Text(warning)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(3)
                        .help(warning)
                } else if case .releasing = engine.browser.status {
                    Text("正在释放 Chrome 授权…")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                }
            }

            if chat.agent != .pi, let cmdCtx = activeSlashCommandContext {
                let showBrowserTip = cmdCtx.showBrowserMCPHint
                    && !engine.browser.owns(chat)
                    && engine.browser.supports(chat.agent)
                if showBrowserTip || cmdCtx.argumentHint != nil {
                    HStack(spacing: DS.Space.sm) {
                        if showBrowserTip {
                            Image(systemName: "globe")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .accessibilityHidden(true)
                            Text("也可点击下方地球图标开启本会话 Chrome DevTools MCP 协同")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentSecondary)
                                .lineLimit(1)
                        }
                        if let hint = cmdCtx.argumentHint {
                            if showBrowserTip {
                                Text("·")
                                    .font(DS.Typography.caption)
                                    .foregroundStyle(DS.Color.contentTertiary)
                            }
                            Text("参数：/\(cmdCtx.command) \(hint)")
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DS.Space.xs)
                }
            }

            editor()

            HStack(spacing: DS.Space.xs) {
                IconButton("paperclip", label: "添加图片、视频或文件") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    guard panel.runModal() == .OK else { return }
                    attach(panel.urls)
                }
                .disabled(!canAttach)

                if showScreenshotButton, let onTriggerScreenshot {
                    IconButton("viewfinder", label: "截图并标注") {
                        onTriggerScreenshot()
                    }
                    .disabled(!canAttach)
                    .help("区域截图、标注与翻译")
                }

                if engine.browser.supports(chat.agent), !engine.browser.owns(chat) {
                    BrowserPicker(chat: chat, access: engine.browser)
                        .id(chat.id)
                        .disabled(busy || chat.syncing || engine.browser.pending != nil)
                }

                Rectangle()
                    .fill(DS.Color.borderSubtle)
                    .frame(width: 0.5, height: DS.Size.iconLg)
                    .padding(.horizontal, DS.Space.xs)

                AgentPicker(chat: chat, selectAgent: selectAgent)
                    .disabled(busy || chat.requestingBrowser)

                ModelEffortPicker(chat: chat, catalog: catalog, engine: engine)
                    .id(chat.id)
                    .disabled(busy || chat.syncing)

                if chat.agent != .pi {
                    AccessModePicker(chat: chat, catalog: catalog)
                        .disabled(busy)
                }

                Spacer(minLength: DS.Space.xs)

                if let pct = chat.contextUsagePercent, let ctx = chat.contextUsage {
                    ContextUsageRingView(usage: ctx, percent: pct)
                }

                if busy && hasInput {
                    ActionButton("插话", systemImage: "bolt.fill", variant: .secondary, size: .compact) {
                        ComposerInsertionCenter.shared.notifyUserSent()
                        engine.interject(chat)
                    }
                    .fixedSize()
                    .disabled(chat.syncing)
                    .help(
                        engine.canSteer(for: chat)
                            ? "无损插话：在当前工具完成后注入补充指令  \(interjectShortcutHint)"
                            : chat.agent == .pi ? "在本轮结束后优先发送" : "停止当前回复并立即发送  \(interjectShortcutHint)"
                    )

                    ActionButton("排队", systemImage: "text.append", variant: .primary, size: .compact) {
                        ComposerInsertionCenter.shared.notifyUserSent()
                        engine.enqueue(chat)
                    }
                    .fixedSize()
                    .disabled(chat.syncing)
                    .help("加入排队，当前回复完成后自动发送  \(queueShortcutHint)")

                    ActionButton(
                        systemImage: "stop.fill",
                        accessibilityLabel: "停止",
                        variant: .destructive,
                        size: .regular
                    ) {
                        engine.stop(chat)
                    }
                    .disabled(chat.syncing)
                    .help("停止当前回复")
                } else {
                    ActionButton(
                        systemImage: busy ? "stop.fill" : "arrow.up",
                        accessibilityLabel: busy ? "停止" : "发送",
                        variant: idleOrStopVariant,
                        size: .regular
                    ) {
                        if busy {
                            engine.stop(chat)
                        } else {
                            ComposerInsertionCenter.shared.notifyUserSent()
                            engine.send(chat)
                        }
                    }
                    .disabled(disabled)
                    .help(submitTooltip)
                }
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.top, DS.Space.lg)
        .padding(.bottom, DS.Space.md)
        .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xxl, style: .continuous))
        .overlay {
            if canAttach && (isDropTargeted || editorTargeted) {
                RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
                    .strokeBorder(DS.Color.accent, lineWidth: DS.Size.guideLineWidth)
                    .allowsHitTesting(false)
            } else if isFocused {
                RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
                    .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .task(id: chat.agent == .pi && activeSlashQuery != nil && chat.native == nil
              ? chat.id.uuidString + (effectiveProjectPath ?? "") : nil) {
            if chat.agent == .pi && activeSlashQuery != nil {
                await engine.loadPiCommands(in: chat)
            }
        }
        .task(id: chat.agent == .pi ? nil : effectiveProjectPath) {
            guard chat.agent != .pi else { return }
            let revision = await SkillCatalog.preloadLocalSkills(projectPath: effectiveProjectPath)
            if localSkillsRevision != revision {
                localSkillsRevision = revision
            }
        }
        .onChange(of: chat.draft) { _, newValue in
            if dismissedSlashDraft != nil && dismissedSlashDraft != newValue {
                dismissedSlashDraft = nil
            }
        }
        .onChange(of: slashRefreshTrigger, initial: true) { _, trigger in
            slashPicker.sync(
                query: trigger.query,
                agent: trigger.agent,
                chatCommands: trigger.chatCommands,
                catalogCommands: trigger.catalogCommands,
                projectPath: trigger.projectPath,
                localRevision: trigger.localRevision
            )
        }
        .contentShape(Rectangle())
        .dropDestination(for: DroppedFile.self, isEnabled: canAttach) { items, _ in
            attach(items.map(\.url))
        }
        .onDropSessionUpdated { session in
            isDropTargeted = session.phase == .entering || session.phase == .active
        }
        .sheet(item: $chat.attachmentConfirmation) { confirmation in
            PiAttachmentPreview(confirmation: confirmation) {
                chat.attachmentConfirmation = nil
            } confirm: {
                engine.confirmPiAttachments(confirmation, in: chat)
            }
        }
        .alert("无法添加部分附件", isPresented: Binding(
            get: { !skippedFiles.isEmpty },
            set: { if !$0 { skippedFiles = [] } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请选择可读取的本地文件。已跳过「\(skippedFiles.joined(separator: "」、「"))」。")
        }
    }

    private func editor() -> some View {
        ZStack(alignment: .topLeading) {
            if chat.draft.isEmpty {
                Text(placeholder)
                    .font(DS.Typography.bodyReading)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
            } else if chat.agent == .pi, let hint = activeSlashCommandContext?.argumentHint,
                      !chat.draft.contains("\n") {
                HStack(spacing: DS.Space.xs) {
                    Text(verbatim: chat.draft).hidden()
                    Text(hint).foregroundStyle(DS.Color.contentTertiary)
                }
                .font(DS.Typography.bodyReading)
                .lineLimit(1)
                .allowsHitTesting(false)
                .accessibilityLabel("参数提示，" + hint)
            }
            Editor(
                chatID: chat.id,
                text: $chat.draft,
                height: $height,
                sendShortcut: sendShortcut,
                onFileDrop: canAttach ? { urls in attach(urls) } : nil,
                onFileTargetChange: { editorTargeted = $0 },
                onFocusChange: { focused in
                    withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduceMotion)) {
                        isFocused = focused
                    }
                },
                onSlashKeyCommand: { action in
                    handleSlashKey(action)
                },
                onInterject: {
                    ComposerInsertionCenter.shared.notifyUserSent()
                    if busy {
                        engine.interject(chat)
                    } else {
                        engine.send(chat)
                    }
                }
            ) {
                ComposerInsertionCenter.shared.notifyUserSent()
                engine.send(chat)
            }
            .frame(height: height)
        }
        .padding(.horizontal, DS.Space.xs)
    }

    private func attach(_ urls: [URL]) {
        guard canAttach else { return }
        skippedFiles = chat.attachFiles(urls)
    }

    private func handleSlashKey(_ action: SlashKeyAction) -> Bool {
        guard slashPicker.isVisible else { return false }
        switch action {
        case .moveUp:
            return slashPicker.moveUp()
        case .moveDown:
            return slashPicker.moveDown()
        case .confirm:
            guard let selected = slashPicker.selectedItem() else { return false }
            applySkill(selected)
            return true
        case .dismiss:
            dismissedSlashDraft = chat.draft
            slashPicker.clear()
            return true
        }
    }

    private func applySkill(_ entry: SlashPickerItem) {
        dismissedSlashDraft = nil
        slashPicker.clear()
        chat.draft = SkillCatalog.insertionDraft(for: entry, agent: chat.agent)
    }
}

// MARK: - Circular Context Window Usage Ring Gauge

struct ContextUsageRingView: View {
    let usage: ContextUsage
    let percent: Int
    @State private var hovered = false
    @State private var showingDetail = false

    private var clampedFraction: CGFloat {
        guard usage.size > 0 else { return 0 }
        let ratio = CGFloat(usage.used) / CGFloat(usage.size)
        return min(1.0, max(0.03, ratio))
    }

    private var ringColor: Color {
        if percent >= 85 {
            return DS.Color.statusDanger
        }
        if percent >= 65 {
            return DS.Color.statusWarning
        }
        return DS.Color.accent
    }

    private var tooltipText: String {
        "上下文占用 \(percent)%（\(usage.used) / \(usage.size)）"
    }

    var body: some View {
        Button {
            showingDetail.toggle()
        } label: {
            ZStack {
                Circle()
                    .stroke(DS.Color.borderSubtle, lineWidth: DS.Size.guideLineWidth)
                    .frame(width: DS.Size.iconLg, height: DS.Size.iconLg)

                Circle()
                    .trim(from: 0, to: clampedFraction)
                    .stroke(
                        ringColor,
                        style: StrokeStyle(lineWidth: DS.Size.guideLineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: DS.Size.iconLg, height: DS.Size.iconLg)
            }
            .frame(width: DS.Size.controlSm, height: DS.Size.controlSm)
            .background(
                hovered ? DS.Color.surfaceHover : Color.clear,
                in: Circle()
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltipText)
        .accessibilityLabel("上下文占用")
        .accessibilityValue("\(percent)%")
        .popover(isPresented: $showingDetail, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.sm) {
                    Text("上下文占用")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)
                    Spacer(minLength: DS.Space.md)
                    Text("\(percent)%")
                        .font(DS.Typography.controlSemibold)
                        .monospacedDigit()
                        .foregroundStyle(ringColor)
                }

                Text("\(usage.used) / \(usage.size)")
                    .font(DS.Typography.code)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentPrimary)
            }
            .padding(DS.Space.lg)
        }
    }
}

// MARK: - Ephemeral Slash Command Output Panel

private struct EphemeralCommandOutputPanel: View {
    let output: EphemeralCommandOutput
    let onDismiss: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: output.isError ? "exclamationmark.circle" : "terminal")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(output.isError ? DS.Color.statusWarning : DS.Color.contentSecondary)
                    .accessibilityHidden(true)

                Text(output.command)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("不写入对话")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)

                Spacer(minLength: DS.Space.sm)

                if output.isRunning {
                    HStack(spacing: DS.Space.xs) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("执行中…")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                } else {
                    if !output.text.isEmpty {
                        IconButton(
                            copied ? "checkmark" : "doc.on.doc",
                            label: copied ? "已复制命令输出" : "复制命令输出"
                        ) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(output.text, forType: .string)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(2))
                                copied = false
                            }
                        }
                    }

                    IconButton("xmark", label: "关闭命令输出", action: onDismiss)
                }
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.5)

            BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: false) {
                Group {
                    if output.text.isEmpty && output.isRunning {
                        Text("正在获取命令结果…")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    } else {
                        MarkdownStreamView(text: output.text, isStreaming: output.isRunning)
                    }
                }
                .padding(DS.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
    }
}

// MARK: - Slash `/` Triggered Command & Skill Selection Panel

private struct SlashRefreshTrigger: Equatable {
    let query: String?
    let agent: Agent
    let chatCommands: [SlashCommandItem]
    let catalogCommands: [SlashCommandItem]
    let projectPath: String?
    let localRevision: Int
}

@MainActor @Observable
private final class SlashPickerState {
    private struct SourceKey: Equatable {
        let agent: Agent
        let chatCommands: [SlashCommandItem]
        let catalogCommands: [SlashCommandItem]
        let projectPath: String?
        let localRevision: Int
    }

    private(set) var sections: SlashPickerSections = .empty
    private(set) var selectedIndex: Int = 0
    private(set) var keyboardScrollTick: Int = 0

    @ObservationIgnored private var lastKeyboardNavigationAt: ContinuousClock.Instant?
    @ObservationIgnored private var cachedSourceKey: SourceKey?
    @ObservationIgnored private var mergedAll: SlashPickerSections = .empty

    var isVisible: Bool { !sections.isEmpty }

    func sync(
        query: String?,
        agent: Agent,
        chatCommands: [SlashCommandItem],
        catalogCommands: [SlashCommandItem],
        projectPath: String?,
        localRevision: Int
    ) {
        guard let query else {
            clear()
            return
        }
        let sourceKey = SourceKey(
            agent: agent,
            chatCommands: chatCommands,
            catalogCommands: catalogCommands,
            projectPath: projectPath,
            localRevision: localRevision
        )
        if cachedSourceKey != sourceKey {
            cachedSourceKey = sourceKey
            mergedAll = SkillCatalog.groupedSections(
                agent: agent,
                chatCommands: chatCommands,
                catalogCommands: catalogCommands,
                projectPath: projectPath
            )
        }
        let filtered = SkillCatalog.filter(sections: mergedAll, query: query)
        if filtered != sections {
            sections = filtered
            selectedIndex = 0
            if !filtered.isEmpty {
                keyboardScrollTick &+= 1
            }
        } else if selectedIndex >= filtered.totalCount {
            selectedIndex = max(0, filtered.totalCount - 1)
        }
    }

    func clear() {
        if !sections.isEmpty {
            sections = .empty
        }
        if selectedIndex != 0 {
            selectedIndex = 0
        }
    }

    func moveUp() -> Bool {
        guard !sections.isEmpty else { return false }
        selectedIndex = selectedIndex > 0 ? selectedIndex - 1 : sections.totalCount - 1
        lastKeyboardNavigationAt = .now
        keyboardScrollTick &+= 1
        return true
    }

    func moveDown() -> Bool {
        guard !sections.isEmpty else { return false }
        selectedIndex = (selectedIndex + 1) % sections.totalCount
        lastKeyboardNavigationAt = .now
        keyboardScrollTick &+= 1
        return true
    }

    func selectByHover(_ index: Int) {
        guard index >= 0 && index < sections.totalCount else { return }
        if let last = lastKeyboardNavigationAt, ContinuousClock.now - last < .milliseconds(150) {
            return
        }
        if selectedIndex != index {
            selectedIndex = index
        }
    }

    func selectedItem() -> SlashPickerItem? {
        guard sections.allItems.indices.contains(selectedIndex) else { return nil }
        return sections.allItems[selectedIndex]
    }
}

private struct SlashSkillPickerPanel: View {
    private static let topAnchorID = "slash-picker-top"

    let picker: SlashPickerState
    let onSelect: (SlashPickerItem) -> Void

    private var listViewportHeight: CGFloat {
        let sections = picker.sections
        let commandCount = sections.commands.count
        let skillCount = sections.skills.count
        let hasCommands = commandCount > 0
        let hasSkills = skillCount > 0
        let sectionCount = (hasCommands ? 1 : 0) + (hasSkills ? 1 : 0)
        let hasDivider = hasCommands && hasSkills
        let childCount = commandCount + skillCount + sectionCount + (hasDivider ? 1 : 0)
        let rowHeight = DS.Size.controlSm
        let headerHeight = DS.Space.xxl
        let dividerHeight = DS.Space.md + 0.5
        let verticalPadding = DS.Space.xs * 2
        let spacingTotal = CGFloat(max(0, childCount - 1)) * DS.Space.xxs
        let contentHeight = verticalPadding
            + CGFloat(commandCount + skillCount) * rowHeight
            + CGFloat(sectionCount) * headerHeight
            + (hasDivider ? dividerHeight : 0)
            + spacingTotal
        return min(DS.Size.toolDetailMaxHeight, contentHeight)
    }

    var body: some View {
        let sections = picker.sections
        let selectedIndex = picker.selectedIndex
        let commandCount = sections.commands.count

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Text("命令与技能")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Text("\(sections.totalCount)")
                    .font(DS.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Color.contentTertiary)

                Spacer(minLength: DS.Space.sm)

                Text("↑↓ 选择 · ⏎ 确认 · Esc 关闭")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)

            Rectangle()
                .fill(DS.Color.borderSubtle)
                .frame(height: 0.5)
                .opacity(0.5)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: DS.Space.xxs) {
                        if !sections.commands.isEmpty {
                            SlashSectionHeader(
                                title: "命令",
                                count: sections.commands.count,
                                icon: "terminal"
                            )
                            .id(Self.topAnchorID)

                            ForEach(Array(sections.commands.enumerated()), id: \.element.id) { index, entry in
                                SlashPickerRow(
                                    index: index,
                                    entry: entry,
                                    isSelected: index == selectedIndex,
                                    onHover: { picker.selectByHover($0) },
                                    onSelect: onSelect
                                )
                                .equatable()
                                .id(entry.id)
                            }
                        }

                        if !sections.commands.isEmpty && !sections.skills.isEmpty {
                            Rectangle()
                                .fill(DS.Color.borderSubtle)
                                .frame(height: 0.5)
                                .padding(.horizontal, DS.Space.md)
                                .padding(.vertical, DS.Space.xs)
                        }

                        if !sections.skills.isEmpty {
                            SlashSectionHeader(
                                title: "技能",
                                count: sections.skills.count,
                                icon: "sparkles"
                            )
                            .id(sections.commands.isEmpty ? Self.topAnchorID : "slash-section-skills")

                            ForEach(Array(sections.skills.enumerated()), id: \.element.id) { index, entry in
                                let globalIndex = commandCount + index
                                SlashPickerRow(
                                    index: globalIndex,
                                    entry: entry,
                                    isSelected: globalIndex == selectedIndex,
                                    onHover: { picker.selectByHover($0) },
                                    onSelect: onSelect
                                )
                                .equatable()
                                .id(entry.id)
                            }
                        }
                    }
                    .padding(DS.Space.xs)
                }
                .frame(height: listViewportHeight)
                .onChange(of: picker.keyboardScrollTick) { _, _ in
                    let items = picker.sections.allItems
                    guard items.indices.contains(picker.selectedIndex) else { return }
                    if picker.selectedIndex == 0 {
                        proxy.scrollTo(Self.topAnchorID, anchor: .top)
                    } else {
                        proxy.scrollTo(items[picker.selectedIndex].id)
                    }
                }
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
    }
}

private struct SlashSectionHeader: View {
    let title: String
    let count: Int
    let icon: String

    var body: some View {
        HStack(spacing: DS.Space.xs) {
            Image(systemName: icon)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentTertiary)
                .accessibilityHidden(true)

            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)

            Text("\(count)")
                .font(DS.Typography.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Color.contentTertiary)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.md)
        .frame(height: DS.Space.xxl)
    }
}

private struct SlashPickerRow: View, Equatable {
    let index: Int
    let entry: SlashPickerItem
    let isSelected: Bool
    let onHover: (Int) -> Void
    let onSelect: (SlashPickerItem) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index && lhs.entry == rhs.entry && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        Button {
            onSelect(entry)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                    Text("/\(entry.name)")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                        .layoutPriority(2)

                    if !entry.inputHint.isEmpty {
                        Text(entry.inputHint)
                            .font(DS.Typography.code)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(1)
                    }
                }

                if !entry.description.isEmpty {
                    Text(entry.description)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.md)
            .frame(
                maxWidth: .infinity,
                minHeight: DS.Size.controlSm,
                maxHeight: DS.Size.controlSm,
                alignment: .leading
            )
            .background(
                isSelected ? DS.Color.surfaceSelected : Color.clear,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { onHover(index) }
        }
    }
}

struct BrowserRecoveryRow: View {
    let recovery: BrowserFailure

    private var message: String {
        switch recovery {
        case .fileAccess:
            "macOS 拒绝读取 Chrome 调试信息。请在「隐私与安全性 → 文件与文件夹」检查 SoloLab 的 Chrome 访问权限。"
        case .connection:
            "未能连接 Chrome。请确认 Chrome 已启动、远程调试已开启，并查看连接确认弹窗。"
        case .timeout:
            "Chrome 操作超时。请先查看网页是否已完成操作，避免重复提交。"
        case .pageUnavailable:
            "目标标签页不可用或跨轮页面编号已失效。请让 Agent 重新列出标签页并按完整网址二次核对。"
        case .elementChanged:
            "网页内容已变化。请让 Agent 重新读取页面，再定位要操作的元素。"
        case .dialog:
            "网页有待处理的弹窗。请在 Chrome 中查看并处理后再继续。"
        case .operation:
            "Chrome 操作失败。请查看本轮回复，确认网页状态后再继续。"
        case .interrupted:
            "Chrome 操作已中断。请先确认操作是否生效，再决定是否继续。"
        }
    }

    var body: some View {
        HStack(spacing: DS.Space.sm) {
            // The split view probes the bottom inset at minimum width. An unbounded
            // vertical ideal size here would reserve one line per character.
            Text(message)
                .font(DS.Typography.caption)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(3)
                .help(message)
            Spacer(minLength: DS.Space.xs)
            if recovery == .fileAccess {
                ActionButton("打开隐私设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else if recovery == .connection {
                ActionButton("复制调试地址") { BrowserPicker.copyAddress() }
            }
        }
    }
}

private struct BrowserPicker: View {
    static func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("chrome://inspect/#remote-debugging", forType: .string)
    }

    let chat: Conversation
    let access: BrowserAccess
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        Group {
            IconButton("globe", label: "使用 Chrome") {
                access.refresh()
                if let owner = access.ownerName {
                    error = "请先在「\(owner)」中撤销授权。"
                } else if case .releasing = access.status {
                    error = "正在断开旧连接，请稍后重试。"
                } else {
                    confirming = true
                }
            }
            .help("允许当前会话使用 Chrome")
        }
        .alert("允许本会话使用 Chrome？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("复制调试地址") { Self.copyAddress() }
            Button("允许本会话") {
                Task { error = await access.authorize(chat) }
            }
        } message: {
            Text("请在 Chrome 144 或更高版本打开 chrome://inspect/#remote-debugging，启用远程调试。首次操作时，请在 macOS 和 Chrome 中确认访问请求。\n\nAgent 可读取其他标签页，并以已登录账号操作网站。操作可能无需逐次确认。网页内容可能发送给模型，回复中的内容会随对话保存。停止当前轮次会保留授权。")
        }
        .alert("无法授权 Chrome", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }
}
