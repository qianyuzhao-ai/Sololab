import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ShortcutsSettings: View {
    @Bindable var settings: AppSettings
    @State private var recordingAction: ShortcutAction?
    @State private var conflictMessage: String?
    @State private var keyMonitor: Any?

    private var queueShortcutLabel: String {
        settings.sendShortcut == .commandReturn ? "⌘⏎" : "⏎"
    }

    private var interjectShortcutLabel: String {
        settings.sendShortcut == .commandReturn ? "⌥⌘⏎" : "⌘⏎"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xl) {
            if let conflictMessage {
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.statusWarning)
                        .accessibilityHidden(true)
                    Text(conflictMessage)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentPrimary)
                    Spacer(minLength: 0)
                    IconButton("xmark", label: "关闭提示") {
                        self.conflictMessage = nil
                    }
                }
                .padding(.horizontal, DS.Space.lg)
                .padding(.vertical, DS.Space.md)
                .background(
                    DS.Color.surfaceSunken,
                    in: .rect(cornerRadius: DS.Radius.md, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(DS.Color.borderElevated, lineWidth: 0.5)
                )
            }

            settingsGroup("语音输入") {
                editableShortcutRow(.toggleVoiceInput)
                rowDivider
                readOnlyShortcutRow(
                    title: "取消 / 关闭语音面板",
                    subtitle: "语音刘海面板激活期间随时放弃录制或关闭结果面板",
                    badge: "Esc"
                )
            }

            settingsGroup("截图与翻译") {
                editableShortcutRow(.captureScreenshot)
                rowDivider
                editableShortcutRow(.translateScreenshot)
                rowDivider
                readOnlyShortcutRow(
                    title: "截图内快捷操作",
                    subtitle: "1–7 切换绘图与打码工具，⌘Z / ⇧⌘Z 撤销重做，⌘C 复制，⏎ 贴入对话，Esc 取消",
                    badge: "1–7 / ⏎ / Esc"
                )
            }

            settingsGroup("消息发送与编辑") {
                SettingRow("发送消息 / 换行模式", subtitle: "控制输入框按下回车时的默认发送与换行行为") {
                    Picker("发送快捷键", selection: $settings.sendShortcut) {
                        ForEach(SendShortcut.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                rowDivider

                readOnlyShortcutRow(
                    title: "排队发送 / 插话打断",
                    subtitle: "Agent 忙碌时按 \(queueShortcutLabel) 排队发送，按 \(interjectShortcutLabel) 停止当前回复并立即插话",
                    badge: "\(queueShortcutLabel) / \(interjectShortcutLabel)"
                )
            }

            settingsGroup("工作台导航") {
                editableShortcutRow(.newUngroupedChat)
                rowDivider
                editableShortcutRow(.toggleSidebar)
                rowDivider
                editableShortcutRow(.toggleRightSidebar)
                rowDivider
                editableShortcutRow(.toggleSessionSummary)
                rowDivider
                editableShortcutRow(.openDesignLab)
                rowDivider
                readOnlyShortcutRow(
                    title: "打开设置",
                    subtitle: "macOS 系统标准偏好设置快捷键",
                    badge: "⌘,"
                )
            }

            HStack {
                Text("点击快捷键胶囊后直接按下新的组合键；需包含 ⌘、⌥ 或 ⌃，按 Esc 取消录制。")
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)

                Spacer(minLength: DS.Space.md)

                ActionButton("恢复全部默认快捷键", variant: .secondary) {
                    stopRecording()
                    conflictMessage = nil
                    settings.shortcuts.resetAll()
                }
                .fixedSize()
                .disabled(!settings.shortcuts.hasAnyCustomBinding)
            }
            .padding(.horizontal, DS.Space.xs)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func editableShortcutRow(_ action: ShortcutAction) -> some View {
        let isRecording = recordingAction == action
        let binding = settings.shortcuts.binding(for: action)
        let isCustom = settings.shortcuts.isCustom(action)

        return SettingRow(action.title, subtitle: action.subtitle) {
            HStack(spacing: DS.Space.sm) {
                if isCustom && !isRecording {
                    IconButton("arrow.uturn.backward", label: "恢复默认快捷键（\(action.defaultBinding.displayString)）") {
                        conflictMessage = nil
                        settings.shortcuts.reset(action)
                    }
                }

                ShortcutRecorderButton(
                    displayText: binding.displayString,
                    isRecording: isRecording
                ) {
                    if isRecording {
                        stopRecording()
                    } else {
                        startRecording(action)
                    }
                }
            }
        }
    }

    private func readOnlyShortcutRow(title: String, subtitle: String, badge: String) -> some View {
        SettingRow(title, subtitle: subtitle) {
            Text(badge)
                .font(DS.Typography.code.monospacedDigit())
                .foregroundStyle(DS.Color.contentSecondary)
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
        }
    }

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        conflictMessage = nil
        recordingAction = action
        settings.shortcuts.isRecording = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            guard let candidate = ShortcutBinding.from(event: event) else {
                return nil
            }
            switch settings.shortcuts.setBinding(candidate, for: action) {
            case .success:
                conflictMessage = nil
                stopRecording()
            case .failure(let error):
                conflictMessage = error.message
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        recordingAction = nil
        settings.shortcuts.isRecording = false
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

private struct ShortcutRecorderButton: View {
    let displayText: String
    let isRecording: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(isRecording ? "按下快捷键…" : displayText)
                .font(isRecording ? DS.Typography.captionMedium : DS.Typography.code.monospacedDigit())
                .foregroundStyle(isRecording ? DS.Color.accent : DS.Color.contentPrimary)
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.xs)
                .background(
                    isRecording
                        ? DS.Color.surfaceSelected
                        : (hovered ? DS.Color.surfaceHover : DS.Color.surfaceCanvas),
                    in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous)
                        .strokeBorder(
                            isRecording ? DS.Color.accent : DS.Color.borderSubtle,
                            lineWidth: isRecording ? 1 : 0.5
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(isRecording ? "正在录制快捷键，按 Esc 取消" : "修改快捷键，当前为 \(displayText)")
    }
}
