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
    @State private var selectedSkillIndex = 0
    @State private var dismissedSlashDraft: String?

    private var busy: Bool { chat.running || chat.waiting }
    private var hasInput: Bool { chat.hasDraftInput }
    private var canAttach: Bool { isEnabled && chat.canAttachFiles }
    private var hasQueueTray: Bool { chat.pendingInterjection != nil || !chat.queuedPrompts.isEmpty }
    private var disabled: Bool {
        chat.syncing || chat.syncError != nil || (!busy && !hasInput)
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

    private var activeSlashQuery: String? {
        guard !chat.isComposerLocked, dismissedSlashDraft != chat.draft else { return nil }
        return SkillCatalog.activeSlashQuery(in: chat.draft)
    }

    private var matchingSkills: [SlashCommandItem] {
        guard let query = activeSlashQuery else { return [] }
        let all = SkillCatalog.mergedSkills(
            chatCommands: chat.availableCommands,
            catalogCommands: catalog?.availableCommands ?? [],
            projectPath: projectPath ?? chat.native?.cwd
        )
        return SkillCatalog.filter(skills: all, query: query)
    }

    private var isSkillPanelVisible: Bool {
        activeSlashQuery != nil && !matchingSkills.isEmpty
    }

    var body: some View {
        let skills = matchingSkills
        let clampedSelection = skills.isEmpty ? 0 : min(max(0, selectedSkillIndex), skills.count - 1)

        VStack(alignment: .leading, spacing: DS.Space.md) {
            if chat.agent == .pi && chat.blocks.isEmpty && chat.syncError == nil {
                Text("Pi 的工具审批由扩展控制。未配置审批扩展时，工具可能直接执行。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(2)
            }

            if let commandOutput = chat.commandOutput {
                EphemeralCommandOutputPanel(output: commandOutput) {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        chat.commandOutput = nil
                    }
                }
                .transition(.opacity)
            }

            if isSkillPanelVisible {
                SlashSkillPickerPanel(
                    skills: skills,
                    selectedIndex: clampedSelection,
                    onHoverIndex: { idx in selectedSkillIndex = idx },
                    onSelect: { skill in applySkill(skill) }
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

            editor(skills: skills, selection: clampedSelection)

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

                Rectangle()
                    .fill(DS.Color.borderSubtle)
                    .frame(width: 0.5, height: DS.Size.iconLg)
                    .padding(.horizontal, DS.Space.xs)

                AgentPicker(chat: chat, selectAgent: selectAgent)
                    .disabled(busy)

                ModelEffortPicker(chat: chat, catalog: catalog)
                    .disabled(busy)

                if chat.agent != .pi {
                    AccessModePicker(chat: chat, catalog: catalog)
                        .disabled(busy)
                }

                Spacer(minLength: DS.Space.md)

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
                    .help("停止当前回复并立即发送  \(interjectShortcutHint)")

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
        .onChange(of: chat.draft) { _, newValue in
            selectedSkillIndex = 0
            if dismissedSlashDraft != nil && dismissedSlashDraft != newValue {
                dismissedSlashDraft = nil
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: DroppedFile.self, isEnabled: canAttach) { items, _ in
            attach(items.map(\.url))
        }
        .onDropSessionUpdated { session in
            isDropTargeted = session.phase == .entering || session.phase == .active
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

    private func editor(skills: [SlashCommandItem], selection: Int) -> some View {
        ZStack(alignment: .topLeading) {
            if chat.draft.isEmpty {
                Text(placeholder)
                    .font(DS.Typography.bodyReading)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .foregroundStyle(DS.Color.contentTertiary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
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
                    handleSlashKey(action, skills: skills, currentIndex: selection)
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

    private func handleSlashKey(
        _ action: SlashKeyAction,
        skills: [SlashCommandItem],
        currentIndex: Int
    ) -> Bool {
        guard isSkillPanelVisible, !skills.isEmpty else { return false }
        switch action {
        case .moveUp:
            selectedSkillIndex = currentIndex > 0 ? currentIndex - 1 : skills.count - 1
            return true
        case .moveDown:
            selectedSkillIndex = (currentIndex + 1) % skills.count
            return true
        case .confirm:
            applySkill(skills[currentIndex])
            return true
        case .dismiss:
            dismissedSlashDraft = chat.draft
            return true
        }
    }

    private func applySkill(_ skill: SlashCommandItem) {
        dismissedSlashDraft = nil
        selectedSkillIndex = 0
        chat.draft = "/\(skill.name) "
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

// MARK: - Slash `/` Triggered Skill Selection Panel

private struct SlashSkillPickerPanel: View {
    let skills: [SlashCommandItem]
    let selectedIndex: Int
    let onHoverIndex: (Int) -> Void
    let onSelect: (SlashCommandItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Text("技能与命令")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                Text("\(skills.count)")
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
                BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: false) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        ForEach(Array(skills.enumerated()), id: \.offset) { index, skill in
                            let isSelected = index == selectedIndex
                            Button {
                                onSelect(skill)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: DS.Space.md) {
                                    Text("/\(skill.name)")
                                        .font(DS.Typography.code)
                                        .foregroundStyle(DS.Color.contentPrimary)
                                        .lineLimit(1)

                                    if !skill.description.isEmpty {
                                        Text(skill.description)
                                            .font(DS.Typography.caption)
                                            .foregroundStyle(DS.Color.contentSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }

                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, DS.Space.md)
                                .padding(.vertical, DS.Space.sm)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isSelected ? DS.Color.surfaceSelected : Color.clear,
                                    in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .onHover { hovering in
                                if hovering { onHoverIndex(index) }
                            }
                        }
                    }
                    .padding(DS.Space.xs)
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    proxy.scrollTo(newIdx, anchor: .center)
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
