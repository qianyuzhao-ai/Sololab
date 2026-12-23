import AppKit
import SwiftUI

struct ScreenshotTranslationCardActions {
    let onChangeLanguage: (ScreenshotTranslationLanguage) -> Void
    let onChangeDisplayMode: (ScreenshotTranslationDisplayMode) -> Void
    let onRetry: () -> Void
    let onCopyTranslation: () -> Void
    let onInsertTranslation: () -> Void
    let onAttachImageAndTranslation: () -> Void
    let onOpenSettings: () -> Void
    let onTogglePin: (() -> Void)?
    let onClose: () -> Void
}

struct ScreenshotTranslationCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: ScreenshotTranslationState
    let targetLanguage: ScreenshotTranslationLanguage
    let displayMode: ScreenshotTranslationDisplayMode
    let isPinned: Bool
    let hasRedactions: Bool
    let canInsertText: Bool
    let canAttachImage: Bool
    let actions: ScreenshotTranslationCardActions

    @State private var copiedRecently = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.md) {
            headerBar
            contentBody
            footerBar
        }
        .padding(DS.Space.lg)
        .frame(width: DS.Size.translationCardWidth)
        .dsGlass(DS.Glass.floating, in: .rect(cornerRadius: DS.Radius.xl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                .allowsHitTesting(false)
        )
        .dsShadow(DS.Shadow.floating)
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack(spacing: DS.Space.sm) {
            Image(systemName: "translate")
                .font(DS.Typography.controlMedium)
                .foregroundStyle(DS.Color.accent)
                .accessibilityHidden(true)

            Picker("目标语言", selection: Binding(
                get: { targetLanguage },
                set: { actions.onChangeLanguage($0) }
            )) {
                ForEach(ScreenshotTranslationLanguage.allCases) { lang in
                    Text(lang.title).tag(lang)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()

            Picker("展示模式", selection: Binding(
                get: { displayMode },
                set: { actions.onChangeDisplayMode($0) }
            )) {
                ForEach(ScreenshotTranslationDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .fixedSize()

            Spacer(minLength: 0)

            if let onTogglePin = actions.onTogglePin {
                IconButton(
                    isPinned ? "pin.fill" : "pin",
                    label: isPinned ? "取消置顶" : "置顶保留浮窗"
                ) {
                    onTogglePin()
                }
                .help(isPinned ? "已置顶（点击取消）" : "置顶保留，边看译文边工作")
            }

            IconButton("xmark", label: "关闭翻译卡片") {
                actions.onClose()
            }
            .help("关闭  Esc")
        }
    }

    private var contentBody: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            switch state {
            case .idle:
                Text("准备识别选区文字…")
                    .font(DS.Typography.bodyReading)
                    .foregroundStyle(DS.Color.contentSecondary)

            case .missingAPIKey:
                VStack(alignment: .leading, spacing: DS.Space.md) {
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "key.fill")
                            .font(DS.Typography.controlMedium)
                            .foregroundStyle(DS.Color.statusWarning)
                            .accessibilityHidden(true)
                        Text("尚未配置 DeepSeek API Key")
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                    }
                    Text("配置后即可通过 deepseek-flash 直接识别并翻译截图中的文本与报错信息。当前已画好的标注不会丢失。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ActionButton("前往设置", variant: .secondary, size: .compact) {
                        actions.onOpenSettings()
                    }
                    .fixedSize()
                }

            case .streaming(let text, _):
                if text.isEmpty {
                    HStack(spacing: DS.Space.sm) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在通过 deepseek-flash 识别并翻译…")
                            .font(DS.Typography.control)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .padding(.vertical, DS.Space.md)
                } else {
                    scrollableTranslationText(text, isStreaming: true, truncated: false)
                }

            case .completed(let text, _, _, let truncated):
                scrollableTranslationText(
                    text.isEmpty ? "未检测到可翻译的文字" : text,
                    isStreaming: false,
                    truncated: truncated
                )

            case .failed(let message, let partialText):
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    HStack(alignment: .top, spacing: DS.Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.statusDanger)
                            .accessibilityHidden(true)
                        Text(message)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        ActionButton("重试", variant: .secondary, size: .compact) {
                            actions.onRetry()
                        }
                        .fixedSize()
                    }

                    if !partialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Rectangle()
                            .fill(DS.Color.borderSubtle)
                            .frame(height: 0.5)
                        scrollableTranslationText(partialText, isStreaming: false, truncated: false)
                    }
                }
            }
        }
        .padding(DS.Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            DS.Color.surfaceCanvas,
            in: .rect(cornerRadius: DS.Radius.md, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
        )
    }

    private func scrollableTranslationText(_ text: String, isStreaming: Bool, truncated: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                renderedMarkdownText(text)
                    .font(DS.Typography.bodyReading)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isStreaming {
                    HStack(spacing: DS.Space.xs) {
                        if !reduceMotion {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text("生成中…")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                } else if truncated {
                    Text("内容较长已达单次输出上限，可缩小选区分段翻译。")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
        }
        .frame(maxHeight: DS.Size.translationCardMaxHeight)
        .scrollIndicators(.automatic)
    }

    private func renderedMarkdownText(_ raw: String) -> Text {
        if let parsed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(parsed)
        }
        return Text(raw)
    }

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.xs) {
                Text(statusCaption)
                    .font(DS.Typography.caption.monospacedDigit())
                    .foregroundStyle(DS.Color.contentSecondary)
                if hasRedactions {
                    Text("· 已脱敏上传")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                Spacer(minLength: 0)
            }

            if state.hasCopyableText {
                HStack(spacing: DS.Space.sm) {
                    ActionButton(
                        copiedRecently ? "已复制" : "复制译文",
                        systemImage: copiedRecently ? "checkmark" : "doc.on.doc",
                        variant: .secondary,
                        size: .compact
                    ) {
                        actions.onCopyTranslation()
                        triggerCopyFeedback()
                    }
                    .fixedSize()

                    if canInsertText {
                        ActionButton(
                            "插入输入框",
                            systemImage: "text.insert",
                            variant: .secondary,
                            size: .compact
                        ) {
                            actions.onInsertTranslation()
                        }
                        .fixedSize()
                    }

                    Spacer(minLength: 0)

                    if canAttachImage {
                        ActionButton(
                            "图+译文贴入",
                            systemImage: "paperclip",
                            variant: .primary,
                            size: .compact
                        ) {
                            actions.onAttachImageAndTranslation()
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }

    private var statusCaption: String {
        switch state {
        case .idle:
            return "deepseek-flash"
        case .missingAPIKey:
            return "未配置 DeepSeek API Key"
        case .streaming:
            return "翻译中 · deepseek-flash"
        case .completed(_, let duration, _, _):
            return String(format: "%.1fs · deepseek-flash", duration)
        case .failed:
            return "翻译失败 · deepseek-flash"
        }
    }

    private func triggerCopyFeedback() {
        copiedRecently = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled {
                copiedRecently = false
            }
        }
    }
}
