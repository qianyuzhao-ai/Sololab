import AppKit
import SwiftUI

struct ScreenshotSettings: View {
    @Bindable var settings: AppSettings
    let secretStore: any SecretStore
    let onOpenShortcuts: () -> Void

    @State private var apiKeyDraft = ""
    @State private var savedMaskedKey: String?
    @State private var revealAPIKey = false
    @State private var saveFeedback: String?
    @State private var connectionState: ConnectionTestState = .idle
    @State private var hasScreenRecordingPermission = false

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

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            deepSeekServiceCard
            translationPreferenceCard
            captureAndExportCard
        }
        .onAppear {
            loadKeychainState()
            refreshPermissionState()
        }
    }

    // MARK: - 1. DeepSeek Flash API Config

    private var deepSeekServiceCard: some View {
        settingsGroup("屏幕翻译服务（DeepSeek Flash API）") {
            SettingRow("启用屏幕翻译", subtitle: "关闭后仍可离线使用截图、矢量标注与打码脱敏，仅隐藏翻译入口与快译快捷键") {
                Toggle("", isOn: $settings.screenshotTranslationEnabled)
                    .labelsHidden()
            }

            rowDivider

            VStack(alignment: .leading, spacing: DS.Space.md) {
                SettingRow("DeepSeek API Key", subtitle: apiKeyStatusSubtitle) {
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
                        ScreenshotPlainLineInput(
                            placeholder: hasSavedKey ? "输入新的 DeepSeek API Key 以覆盖" : "粘贴 DeepSeek API Key（sk-…）",
                            text: $apiKeyDraft,
                            onSubmit: { saveAPIKey() }
                        )
                    } else {
                        SecureField(
                            hasSavedKey ? "输入新的 DeepSeek API Key 以覆盖" : "粘贴 DeepSeek API Key（sk-…）",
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
                    .disabled(
                        connectionState == .testing
                            || (!hasSavedKey && apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    )
                }
            }

            rowDivider

            HStack(alignment: .top, spacing: DS.Space.sm) {
                Image(systemName: "lock.shield")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .accessibilityHidden(true)
                Text("固定调用 deepseek-flash 原生多模态模型（关闭思考链以降低首字延迟，单图上限 384 tokens）；打码脱敏区域在上传前已于本机不可逆擦除。密钥独立存于 macOS 钥匙串，不触碰任何 Agent CLI 凭据。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, DS.Space.md)
        }
    }

    // MARK: - 2. Translation Preferences

    private var translationPreferenceCard: some View {
        settingsGroup("翻译偏好") {
            SettingRow("默认目标语言", subtitle: "截图翻译卡片默认使用的输出语言，也可在卡片顶部随时切换") {
                Picker("默认目标语言", selection: $settings.screenshotTargetLanguage) {
                    ForEach(ScreenshotTranslationLanguage.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            rowDivider

            SettingRow("默认展示视图", subtitle: "控制翻译卡片默认仅显示译文还是原文与译文逐段对照") {
                Picker("默认展示视图", selection: $settings.screenshotTranslationDisplayMode) {
                    ForEach(ScreenshotTranslationDisplayMode.allCases) { mode in
                        Text(mode.settingsTitle).tag(mode)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            rowDivider

            VStack(alignment: .leading, spacing: DS.Space.sm) {
                SettingRow("保留专有术语（可选）", subtitle: "使用逗号或换行分隔，翻译时将保持原样不强行意译") {
                    Text("\(settings.parsedScreenshotPreserveTerms.count) 项")
                        .font(DS.Typography.caption.monospacedDigit())
                        .foregroundStyle(DS.Color.contentSecondary)
                }

                ScreenshotPlainLineInput(
                    placeholder: "例如：Sololab, ACP, UniFFI, Codex, Antigravity",
                    text: $settings.screenshotPreserveTermsText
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
            .padding(.bottom, DS.Space.md)
        }
    }

    // MARK: - 3. Capture & Export Behavior

    private var captureAndExportCard: some View {
        settingsGroup("截图与导出行为") {
            SettingRow("屏幕录制权限", subtitle: hasScreenRecordingPermission ? "已授权，可冻结多屏 Retina 画面进行框选与标注" : "尚未授权，截屏需要 macOS「录屏与系统录音」权限") {
                HStack(spacing: DS.Space.sm) {
                    Circle()
                        .fill(hasScreenRecordingPermission ? DS.Color.statusSuccess : DS.Color.statusWarning)
                        .frame(width: DS.Size.agentDot, height: DS.Size.agentDot)
                        .accessibilityHidden(true)
                    if !hasScreenRecordingPermission {
                        ActionButton("打开系统设置", variant: .secondary) {
                            openSystemScreenRecordingSettings()
                        }
                        .fixedSize()
                    } else {
                        Text("已授权")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }
            }

            rowDivider

            SettingRow("在输入框显示截图按钮", subtitle: "在底部 Composer 附件图标旁显示快捷截图按钮") {
                Toggle("", isOn: $settings.screenshotShowComposerButton)
                    .labelsHidden()
            }

            rowDivider

            SettingRow("开启全局截图快捷键", subtitle: "允许在任意其他应用前台通过快捷键唤起截屏与快译（无需辅助功能权限）") {
                Toggle("", isOn: $settings.screenshotGlobalHotkeysEnabled)
                    .labelsHidden()
            }

            rowDivider

            SettingRow("工具栏发起时隐藏主窗口", subtitle: "从输入框点击截图按钮时自动临时隐藏 SoloLab 主窗口，结束后恢复") {
                Toggle("", isOn: $settings.screenshotHideMainWindowOnToolbarTrigger)
                    .labelsHidden()
            }

            rowDivider

            SettingRow("贴入对话时同步复制到剪贴板", subtitle: "挂入当前对话附件栏的同时将标注图写入系统剪贴板") {
                Toggle("", isOn: $settings.screenshotCopyWhenAttaching)
                    .labelsHidden()
            }

            rowDivider

            SettingRow("默认打码样式", subtitle: "隐私脱敏工具默认使用的不可逆擦除效果") {
                Picker("默认打码样式", selection: $settings.screenshotRedactionStyle) {
                    ForEach(ScreenshotRedactionStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            rowDivider

            SettingRow("默认保存目录", subtitle: settings.resolvedScreenshotSaveDirectory.path) {
                HStack(spacing: DS.Space.sm) {
                    if !settings.screenshotSaveDirectoryPath.isEmpty {
                        ActionButton("恢复桌面", variant: .secondary) {
                            settings.screenshotSaveDirectoryPath = ""
                        }
                        .fixedSize()
                    }
                    ActionButton("更改…", variant: .secondary) {
                        chooseSaveDirectory()
                    }
                    .fixedSize()
                }
            }

            rowDivider

            SettingRow(
                "触发快捷键",
                subtitle: "截图与标注：\(settings.shortcuts.binding(for: .captureScreenshot).displayString)  ·  截图即翻译：\(settings.shortcuts.binding(for: .translateScreenshot).displayString)"
            ) {
                ActionButton("在快捷键设置中修改", variant: .secondary) {
                    onOpenShortcuts()
                }
                .fixedSize()
            }
        }
    }

    // MARK: - Helpers

    private var apiKeyStatusSubtitle: String {
        if let masked = savedMaskedKey {
            return "已保存 · \(masked)（独立存储于 macOS 钥匙串）"
        }
        return "未配置（仅屏幕翻译需要，本地截图与绘图可离线使用）"
    }

    private var connectionSubtitle: String {
        switch connectionState {
        case .idle:
            return hasSavedKey ? "点击右侧按钮验证 deepseek-flash 接口连通性与密钥有效性" : "请先保存或输入 DeepSeek API Key"
        case .testing:
            return "正在向 https://api.deepseek.com/chat/completions 发送轻量探活请求…"
        case .connected:
            return "已验证 deepseek-flash（non-thinking）接口可用"
        case .failed(let message):
            return message
        }
    }

    @ViewBuilder
    private var connectionIndicator: some View {
        switch connectionState {
        case .idle:
            EmptyView()
        case .testing:
            ProgressView()
                .controlSize(.small)
        case .connected:
            Image(systemName: "checkmark.circle.fill")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.statusSuccess)
                .accessibilityLabel("连接正常")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.statusDanger)
                .accessibilityLabel("连接失败")
        }
    }

    private func loadKeychainState() {
        do {
            if let key = try secretStore.loadSecret(account: KeychainSecretStore.deepSeekAPIKeyAccount) {
                savedMaskedKey = KeychainSecretStore.maskedPreview(of: key)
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
            try secretStore.saveSecret(trimmed, account: KeychainSecretStore.deepSeekAPIKeyAccount)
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
            try secretStore.deleteSecret(account: KeychainSecretStore.deepSeekAPIKeyAccount)
            savedMaskedKey = nil
            apiKeyDraft = ""
            saveFeedback = "已从钥匙串清除 DeepSeek API Key。"
            connectionState = .idle
        } catch {
            saveFeedback = error.localizedDescription
        }
    }

    private func runConnectionTest() {
        let candidate: String
        let trimmedDraft = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDraft.isEmpty {
            candidate = trimmedDraft
        } else if let saved = try? secretStore.loadSecret(account: KeychainSecretStore.deepSeekAPIKeyAccount) {
            candidate = saved
        } else {
            connectionState = .failed("请先输入或保存 DeepSeek API Key。")
            return
        }

        connectionState = .testing
        Task {
            let client = DeepSeekTranslateClient()
            let result = await client.testConnection(apiKey: candidate)
            switch result {
            case .success:
                connectionState = .connected
            case .failure(let error):
                connectionState = .failed(error.localizedDescription)
            }
        }
    }

    private func refreshPermissionState() {
        hasScreenRecordingPermission = ScreenCaptureService().preflightPermission()
    }

    private func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.resolvedScreenshotSaveDirectory
        if panel.runModal() == .OK, let url = panel.url {
            settings.screenshotSaveDirectoryPath = url.path
        }
    }

    private func openSystemScreenRecordingSettings() {
        _ = ScreenCaptureService().requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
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

private struct ScreenshotPlainLineInput: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ScreenshotPlainLineInput
        init(_ parent: ScreenshotPlainLineInput) { self.parent = parent }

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
