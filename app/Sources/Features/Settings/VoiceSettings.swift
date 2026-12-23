import AppKit
import SwiftUI

struct VoiceSettings: View {
    @Bindable var settings: AppSettings
    let secretStore: any SecretStore
    let onOpenShortcuts: () -> Void

    @State private var apiKeyDraft = ""
    @State private var savedMaskedKey: String?
    @State private var revealAPIKey = false
    @State private var saveFeedback: String?
    @State private var connectionState: ConnectionTestState = .idle
    @State private var devices: [VoiceAudioDevice] = []
    @State private var micPermission: MicrophonePermissionState = .notDetermined

    private enum ConnectionTestState: Equatable {
        case idle
        case testing
        case connected
        case failed(String)

        var label: String {
            switch self {
            case .idle: "未测试"
            case .testing: "测试中…"
            case .connected: "连接正常"
            case .failed(let message): message
            }
        }
    }

    private var hasSavedKey: Bool {
        savedMaskedKey != nil
    }

    private var vocabularyCount: Int {
        settings.parsedVoiceVocabularyTerms.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            serviceCard
            recognitionCard
            audioAndInteractionCard
        }
        .onAppear {
            loadKeychainState()
            refreshAudioState()
        }
    }

    // MARK: - 1. Service & API Config

    private var serviceCard: some View {
        settingsGroup("服务与 API 配置（Gemini Transcribe Live 1）") {
            SettingRow("启用语音输入", subtitle: "关闭后不响应语音快捷键，也不初始化音频与网络连接") {
                Toggle("", isOn: $settings.voiceInputEnabled)
                    .labelsHidden()
            }

            rowDivider

            VStack(alignment: .leading, spacing: DS.Space.md) {
                SettingRow("Gemini API Key", subtitle: apiKeyStatusSubtitle) {
                    HStack(spacing: DS.Space.sm) {
                        IconButton(
                            revealAPIKey ? "eye.slash" : "eye",
                            label: revealAPIKey ? "隐藏 API Key" : "显示 API Key"
                        ) {
                            revealAPIKey.toggle()
                        }

                        ActionButton("保存", variant: .primary) {
                            saveAPIKey()
                        }
                        .fixedSize()
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if hasSavedKey {
                            ActionButton("清除", variant: .secondary) {
                                clearAPIKey()
                            }
                            .fixedSize()
                        }
                    }
                }

                Group {
                    if revealAPIKey {
                        VoicePlainLineInput(
                            placeholder: hasSavedKey ? "输入新的 Gemini API Key 以覆盖" : "粘贴 Gemini API Key（AIza…）",
                            text: $apiKeyDraft,
                            onSubmit: { saveAPIKey() }
                        )
                    } else {
                        SecureField(
                            hasSavedKey ? "输入新的 Gemini API Key 以覆盖" : "粘贴 Gemini API Key（AIza…）",
                            text: $apiKeyDraft
                        )
                        .textFieldStyle(.plain)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .onSubmit { saveAPIKey() }
                    }
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.sm)
                .background(
                    DS.Color.surfaceCanvas,
                    in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                )

                if let saveFeedback {
                    Text(saveFeedback)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
            .padding(.bottom, DS.Space.md)

            rowDivider

            SettingRow("连接状态", subtitle: connectionSubtitle) {
                HStack(spacing: DS.Space.sm) {
                    connectionIndicator
                    ActionButton(
                        connectionState == .testing ? "测试中…" : "测试连接",
                        variant: .secondary
                    ) {
                        runConnectionTest()
                    }
                    .fixedSize()
                    .disabled(connectionState == .testing || (!hasSavedKey && apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }

            rowDivider

            HStack(alignment: .top, spacing: DS.Space.sm) {
                Image(systemName: "lock.shield")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .accessibilityHidden(true)
                Text("固定使用 models/gemini-transcribe-live-1 流式转写，密钥仅存于本机 macOS 钥匙串，不读取任何 CLI 登录凭据；官方参考费率约 $0.0064 / 分钟。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, DS.Space.md)
        }
    }

    private var apiKeyStatusSubtitle: String {
        if let masked = savedMaskedKey {
            return "已保存 · \(masked)（独立存储于 macOS 钥匙串）"
        }
        return "未配置 · 仅用于语音转写文本草稿，不发起 ACP 对话"
    }

    private var connectionSubtitle: String {
        if !hasSavedKey && apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "未配置 Gemini API Key"
        }
        switch connectionState {
        case .idle:
            return "发起轻量 setup 握手检测连接与密钥有效性，收到 setupComplete 后立即断开"
        case .testing:
            return "正在连接 Gemini Live WebSocket…"
        case .connected:
            return "连接正常，已通过 gemini-transcribe-live-1 握手校验"
        case .failed(let reason):
            return reason
        }
    }

    @ViewBuilder
    private var connectionIndicator: some View {
        switch connectionState {
        case .idle:
            if !hasSavedKey {
                Text("未配置")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentTertiary)
            }
        case .testing:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("正在测试连接")
        case .connected:
            HStack(spacing: DS.Space.xs) {
                Circle()
                    .fill(DS.Color.statusSuccess)
                    .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                Text("连接正常")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
            }
        case .failed:
            HStack(spacing: DS.Space.xs) {
                Circle()
                    .fill(DS.Color.statusDanger)
                    .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                Text("连接失败")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.statusDanger)
            }
        }
    }

    // MARK: - 2. Recognition & Vocabulary

    private var recognitionCard: some View {
        settingsGroup("识别与内容选项") {
            SettingRow("转写模式", subtitle: "SMART 自动去语气词并规整标点；VERBATIM 逐字保留原话") {
                Picker("转写模式", selection: $settings.voiceTranscriptionMode) {
                    ForEach(VoiceTranscriptionMode.allCases) { mode in
                        Text(mode.shortTitle).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            rowDivider

            SettingRow("识别语言", subtitle: "默认自动检测 88 种语言，支持开发者中英混说") {
                Picker("识别语言", selection: $settings.voiceLanguagePreset) {
                    ForEach(VoiceLanguagePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            if settings.voiceLanguagePreset == .custom {
                rowDivider

                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    Text("自定义 BCP-47 语言代码（逗号分隔，例如 zh-CN, en-US, ja-JP）")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)

                    VoicePlainLineInput(
                        placeholder: "zh-CN, en-US",
                        text: $settings.voiceCustomLanguages
                    )
                    .padding(.horizontal, DS.Space.md)
                    .padding(.vertical, DS.Space.sm)
                    .background(
                        DS.Color.surfaceCanvas,
                        in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
                }
                .padding(.vertical, DS.Space.md)
            }

            rowDivider

            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(alignment: .center, spacing: DS.Space.sm) {
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text("自定义词库（Speech Biasing）")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentPrimary)
                        Text("按行或逗号分隔项目专有名词、缩写与术语，提升中英混说命中率")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }

                    Spacer(minLength: DS.Space.md)

                    Text("\(vocabularyCount) / \(VoiceTranscribeConfig.maxVocabularyEntries)")
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)

                    ActionButton("填入常用开发词", variant: .secondary, size: .compact) {
                        let merged = VoiceVocabularyParser.mergeTerms(
                            userTerms: settings.parsedVoiceVocabularyTerms,
                            workspaceTerms: VoiceVocabularyParser.developerPresets
                        )
                        settings.voiceCustomVocabularyText = merged.joined(separator: ", ")
                    }
                    .fixedSize()

                    ActionButton("清空", variant: .secondary, size: .compact) {
                        settings.voiceCustomVocabularyText = ""
                    }
                    .fixedSize()
                    .disabled(settings.voiceCustomVocabularyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                TextEditor(text: $settings.voiceCustomVocabularyText)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(DS.Space.sm)
                    .frame(height: DS.Size.voiceVocabEditorHeight)
                    .background(
                        DS.Color.surfaceCanvas,
                        in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )
            }
            .padding(.vertical, DS.Space.md)

            rowDivider

            SettingRow("自动附加工作区术语", subtitle: "自动将当前项目名及已接入 Agent 名称并入词库（上限 1,000 词）") {
                Toggle("", isOn: $settings.voiceAutoIncludeWorkspaceTerms)
                    .labelsHidden()
            }
        }
    }

    // MARK: - 3. Audio & Interaction

    private var audioAndInteractionCard: some View {
        settingsGroup("音频与交互选项") {
            SettingRow("麦克风设备", subtitle: microphonePermissionSubtitle) {
                HStack(spacing: DS.Space.sm) {
                    Picker("麦克风设备", selection: $settings.voiceMicrophoneUID) {
                        Text("跟随系统默认").tag("")
                        ForEach(devices) { device in
                            Text(device.name).tag(device.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()

                    IconButton("arrow.clockwise", label: "刷新麦克风设备列表") {
                        refreshAudioState()
                    }

                    if micPermission == .denied {
                        ActionButton("打开系统设置", variant: .secondary, size: .compact) {
                            Self.openSystemMicrophoneSettings()
                        }
                        .fixedSize()
                    }
                }
            }

            rowDivider

            SettingRow("完成后自动收起", subtitle: "填入后在输入框继续打字或发送消息时也会自动收起") {
                Picker("完成后自动收起", selection: $settings.voiceAutoDismissDelay) {
                    ForEach(VoiceAutoDismissDelay.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            rowDivider

            SettingRow("开始 / 结束提示音", subtitle: "进入聆听与完成写入时播放轻微系统反馈音") {
                Toggle("", isOn: $settings.voiceSoundFeedbackEnabled)
                    .labelsHidden()
            }

            rowDivider

            SettingRow("触发快捷键", subtitle: "唯一语音输入入口，支持自定义并自动防冲突校验") {
                HStack(spacing: DS.Space.md) {
                    Text(settings.shortcuts.binding(for: .toggleVoiceInput).displayString)
                        .font(DS.Typography.code.monospacedDigit())
                        .foregroundStyle(DS.Color.contentPrimary)
                        .padding(.horizontal, DS.Space.md)
                        .padding(.vertical, DS.Space.xs)
                        .background(
                            DS.Color.surfaceCanvas,
                            in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                        )

                    ActionButton("在快捷键设置中修改", variant: .secondary, size: .compact, action: onOpenShortcuts)
                        .fixedSize()
                }
            }
        }
    }

    private var microphonePermissionSubtitle: String {
        switch micPermission {
        case .authorized:
            return "当前麦克风权限：已授权"
        case .notDetermined:
            return "当前麦克风权限：未请求（首次语音输入时系统将弹出授权提示）"
        case .denied:
            return "当前麦克风权限：未授权，请前往系统设置开启"
        }
    }

    // MARK: - Actions

    private func loadKeychainState() {
        do {
            if let existing = try secretStore.loadSecret(account: KeychainSecretStore.geminiAPIKeyAccount) {
                savedMaskedKey = KeychainSecretStore.maskedPreview(of: existing)
            } else {
                savedMaskedKey = nil
            }
        } catch {
            saveFeedback = error.localizedDescription
        }
    }

    private func saveAPIKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try secretStore.saveSecret(trimmed, account: KeychainSecretStore.geminiAPIKeyAccount)
            savedMaskedKey = KeychainSecretStore.maskedPreview(of: trimmed)
            apiKeyDraft = ""
            saveFeedback = "已安全保存至 macOS 钥匙串。"
            connectionState = .idle
        } catch {
            saveFeedback = error.localizedDescription
        }
    }

    private func clearAPIKey() {
        do {
            try secretStore.deleteSecret(account: KeychainSecretStore.geminiAPIKeyAccount)
            savedMaskedKey = nil
            apiKeyDraft = ""
            saveFeedback = "已清除钥匙串中的 Gemini API Key。"
            connectionState = .idle
        } catch {
            saveFeedback = error.localizedDescription
        }
    }

    private func runConnectionTest() {
        let candidate: String
        let typed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            candidate = typed
        } else if let stored = try? secretStore.loadSecret(account: KeychainSecretStore.geminiAPIKeyAccount) {
            candidate = stored
        } else {
            connectionState = .failed("未配置 Gemini API Key")
            return
        }

        connectionState = .testing
        Task {
            let result = await GeminiTranscribeClient.testConnection(apiKey: candidate)
            switch result {
            case .success:
                connectionState = .connected
            case .failure(let error):
                connectionState = .failed(error.localizedDescription)
            }
        }
    }

    private func refreshAudioState() {
        devices = AudioCaptureEngine.availableInputDevices()
        micPermission = AudioCaptureEngine().permissionState()
        if !settings.voiceMicrophoneUID.isEmpty,
           !devices.contains(where: { $0.id == settings.voiceMicrophoneUID }) {
            settings.voiceMicrophoneUID = ""
        }
    }

    static func openSystemMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func settingsGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            Text(title)
                .font(DS.Typography.captionMedium)
                .foregroundStyle(DS.Color.contentSecondary)
                .padding(.horizontal, DS.Space.xs)

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, DS.Space.xl)
            .padding(.vertical, DS.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DS.Color.borderSubtle)
            .frame(height: 0.5)
    }
}

/// Native single-line AppKit input used inside Voice Settings for revealed API Key and custom BCP-47 tags.
private struct VoicePlainLineInput: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: VoicePlainLineInput
        init(_ parent: VoicePlainLineInput) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)), let onSubmit = parent.onSubmit {
                onSubmit()
                return true
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = DS.Typography.codeNSFont
        field.textColor = DS.Color.editorNSTextColor
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.placeholderString = placeholder
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }
}
