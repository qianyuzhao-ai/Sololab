import SwiftUI

struct VoiceNotchModelSnapshot {
    let phase: VoiceInputPhase
    let displayText: String
    let elapsedSeconds: Int
    let remainingWarningSeconds: Int?
    let audioLevel: Float
    let trailingAudioLevel: Float
    let transitionDate: Date
    let shortcutLabel: String
}

struct VoiceNotchActions {
    let onStopRecording: () -> Void
    let onCopyTranscript: () -> Void
    let onInsertPartial: () -> Void
    let onRetry: () -> Void
    let onOpenVoiceSettings: () -> Void
    let onOpenMicrophoneSettings: () -> Void
    let onDismiss: () -> Void
}

struct VoiceNotchView: View {
    let presentation: NotchPresentation
    let housing: CGSize
    let panelSize: CGSize
    let topClearance: CGFloat
    let snapshot: VoiceNotchModelSnapshot
    let actions: VoiceNotchActions

    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        NotchShell(
            presentation: presentation,
            housing: housing,
            size: panelSize,
            bottomRadius: DS.Radius.xxl,
            solidTop: false
        ) {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: topClearance)

                HStack(alignment: .center, spacing: DS.Space.xl) {
                    VoiceGhostView(
                        phase: snapshot.phase,
                        audioLevel: snapshot.audioLevel,
                        trailingAudioLevel: snapshot.trailingAudioLevel,
                        transitionDate: snapshot.transitionDate
                    )

                    VStack(alignment: .leading, spacing: DS.Space.md) {
                        headerRow
                        transcriptArea
                        Spacer(minLength: 0)
                        actionRow
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, DS.Space.xl)
                .padding(.bottom, DS.Space.xl)
            }
            .frame(width: panelSize.width, height: panelSize.height, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduced), value: snapshot.phase)
    }

    private var headerRow: some View {
        HStack(spacing: DS.Space.sm) {
            Text(snapshot.phase.statusTitle)
                .font(DS.Typography.controlSemibold)
                .foregroundStyle(DS.Color.contentPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: DS.Space.sm)

            if snapshot.phase == .listening {
                HStack(spacing: DS.Space.sm) {
                    if let remaining = snapshot.remainingWarningSeconds {
                        HStack(spacing: DS.Space.xs) {
                            Image(systemName: "clock.badge.exclamationmark")
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.statusWarning)
                                .accessibilityHidden(true)
                            Text("剩余 \(Self.formatTimer(remaining))")
                                .font(DS.Typography.caption.monospacedDigit())
                                .foregroundStyle(DS.Color.contentSecondary)
                        }
                    }

                    HStack(spacing: DS.Space.xs) {
                        Circle()
                            .fill(DS.Color.statusDanger)
                            .frame(width: DS.Size.voiceRecDot, height: DS.Size.voiceRecDot)
                            .accessibilityHidden(true)
                        Text(Self.formatTimer(snapshot.elapsedSeconds))
                            .font(DS.Typography.caption.monospacedDigit())
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("录音时长 \(Self.formatTimer(snapshot.elapsedSeconds))")
            }
        }
    }

    @ViewBuilder
    private var transcriptArea: some View {
        switch snapshot.phase {
        case .idle, .preparing:
            Text("正在唤醒麦克风…")
                .font(DS.Typography.bodyReading)
                .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                .foregroundStyle(DS.Color.contentSecondary)
                .lineLimit(2)

        case .listening:
            if snapshot.displayText.isEmpty {
                Text("说完后，再按 \(snapshot.shortcutLabel) 结束录制。")
                    .font(DS.Typography.bodyReading)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(2)
            } else {
                scrollableTranscript(snapshot.displayText)
            }

        case .finalizing, .completed, .copied:
            if snapshot.displayText.isEmpty {
                Text("正在整理识别结果…")
                    .font(DS.Typography.bodyReading)
                    .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(2)
            } else {
                scrollableTranscript(snapshot.displayText)
            }

        case .error(let err):
            if case .disconnectedWithPartial = err, !snapshot.displayText.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(err.message)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)
                    scrollableTranscript(snapshot.displayText)
                }
            } else {
                Text(err.message)
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func scrollableTranscript(_ text: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text)
                        .font(DS.Typography.bodyReading)
                        .lineSpacing(DS.Typography.bodyReadingLineSpacing)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear
                        .frame(height: 1)
                        .id("transcript-end")
                }
            }
            .frame(maxHeight: DS.Size.voiceTranscriptMaxHeight, alignment: .top)
            .onChange(of: text) { _, _ in
                proxy.scrollTo("transcript-end", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private var actionRow: some View {
        switch snapshot.phase {
        case .idle, .preparing, .finalizing:
            VoiceNotchButton(
                title: "退出",
                keycap: "Esc",
                style: .secondary,
                action: actions.onDismiss
            )

        case .listening:
            HStack(spacing: DS.Space.sm) {
                VoiceNotchButton(
                    title: "结束录制",
                    keycap: snapshot.shortcutLabel,
                    style: .primary,
                    action: actions.onStopRecording
                )
                VoiceNotchButton(
                    title: "退出",
                    keycap: "Esc",
                    style: .secondary,
                    action: actions.onDismiss
                )
            }

        case .completed:
            HStack(spacing: DS.Space.sm) {
                VoiceNotchButton(
                    title: "复制",
                    systemImage: "doc.on.doc",
                    style: .primary,
                    action: actions.onCopyTranscript
                )
                VoiceNotchButton(
                    title: "退出",
                    keycap: "Esc",
                    style: .secondary,
                    action: actions.onDismiss
                )
            }

        case .copied:
            HStack(spacing: DS.Space.sm) {
                VoiceNotchButton(
                    title: "已复制",
                    systemImage: "checkmark",
                    style: .primary,
                    action: actions.onCopyTranscript
                )
                VoiceNotchButton(
                    title: "退出",
                    keycap: "Esc",
                    style: .secondary,
                    action: actions.onDismiss
                )
            }

        case .error(let err):
            switch err {
            case .missingAPIKey:
                HStack(spacing: DS.Space.sm) {
                    VoiceNotchButton(
                        title: "前往设置",
                        style: .primary,
                        action: actions.onOpenVoiceSettings
                    )
                    VoiceNotchButton(
                        title: "退出",
                        keycap: "Esc",
                        style: .secondary,
                        action: actions.onDismiss
                    )
                }

            case .microphoneDenied:
                HStack(spacing: DS.Space.sm) {
                    VoiceNotchButton(
                        title: "打开系统设置",
                        style: .primary,
                        action: actions.onOpenMicrophoneSettings
                    )
                    VoiceNotchButton(
                        title: "退出",
                        keycap: "Esc",
                        style: .secondary,
                        action: actions.onDismiss
                    )
                }

            case .emptyTranscript:
                HStack(spacing: DS.Space.sm) {
                    VoiceNotchButton(
                        title: "重新录制",
                        keycap: snapshot.shortcutLabel,
                        style: .primary,
                        action: actions.onRetry
                    )
                    VoiceNotchButton(
                        title: "退出",
                        keycap: "Esc",
                        style: .secondary,
                        action: actions.onDismiss
                    )
                }

            case .disconnectedWithPartial:
                HStack(spacing: DS.Space.sm) {
                    VoiceNotchButton(
                        title: "填入当前文本",
                        style: .primary,
                        action: actions.onInsertPartial
                    )
                    VoiceNotchButton(
                        title: "复制",
                        style: .secondary,
                        action: actions.onCopyTranscript
                    )
                    VoiceNotchButton(
                        title: "退出",
                        style: .secondary,
                        action: actions.onDismiss
                    )
                }

            case .microphoneUnavailable, .connectionFailed:
                HStack(spacing: DS.Space.sm) {
                    VoiceNotchButton(
                        title: "重试",
                        style: .primary,
                        action: actions.onRetry
                    )
                    VoiceNotchButton(
                        title: "退出",
                        keycap: "Esc",
                        style: .secondary,
                        action: actions.onDismiss
                    )
                }
            }
        }
    }

    static func formatTimer(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

private struct VoiceNotchButton: View {
    enum Style {
        case primary
        case secondary
    }

    let title: String
    var systemImage: String? = nil
    var keycap: String? = nil
    let style: Style
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false

    private var foreground: Color {
        style == .primary ? DS.Color.notchPrimaryInk : DS.Color.contentPrimary
    }

    private var background: Color {
        if style == .primary {
            return DS.Color.notchPrimarySurface
        }
        return hovered ? DS.Color.notchTrack : DS.Color.notchCell
    }

    private var keycapFill: Color {
        style == .primary ? DS.Color.notchKeycapOnPrimary : DS.Color.notchKeycap
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(DS.Typography.captionMedium)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(DS.Typography.controlMedium)
                    .lineLimit(1)
                if let keycap, !keycap.isEmpty {
                    Text(keycap)
                        .font(DS.Typography.captionMedium.monospacedDigit())
                        .padding(.horizontal, DS.Space.sm)
                        .padding(.vertical, DS.Space.xxs)
                        .background(
                            keycapFill,
                            in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                        )
                }
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: DS.Size.controlMd)
            .background(
                background,
                in: .rect(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .opacity(style == .primary && hovered ? 0.92 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DS.Motion.resolved(DS.Motion.press, reduceMotion: reduced)) {
                hovered = hovering
            }
        }
        .accessibilityLabel(keycap.map { "\(title)，快捷键 \($0)" } ?? title)
    }
}
