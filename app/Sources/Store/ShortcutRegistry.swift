import AppKit
import Carbon.HIToolbox
import Foundation
import Observation
import SwiftUI

struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: UInt

    static let control = ShortcutModifiers(rawValue: 1 << 0)
    static let option = ShortcutModifiers(rawValue: 1 << 1)
    static let shift = ShortcutModifiers(rawValue: 1 << 2)
    static let command = ShortcutModifiers(rawValue: 1 << 3)

    static let relevantNSEventMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    init(nsFlags: NSEvent.ModifierFlags) {
        let masked = nsFlags.intersection(Self.relevantNSEventMask)
        var value: ShortcutModifiers = []
        if masked.contains(.control) { value.insert(.control) }
        if masked.contains(.option) { value.insert(.option) }
        if masked.contains(.shift) { value.insert(.shift) }
        if masked.contains(.command) { value.insert(.command) }
        self = value
    }

    var hasPrimaryModifier: Bool {
        contains(.command) || contains(.option) || contains(.control)
    }

    var swiftUIModifiers: SwiftUI.EventModifiers {
        var result: SwiftUI.EventModifiers = []
        if contains(.control) { result.insert(.control) }
        if contains(.option) { result.insert(.option) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.command) { result.insert(.command) }
        return result
    }

    var displaySymbols: String {
        var out = ""
        if contains(.control) { out.append("⌃") }
        if contains(.option) { out.append("⌥") }
        if contains(.shift) { out.append("⇧") }
        if contains(.command) { out.append("⌘") }
        return out
    }
}

struct ShortcutBinding: Codable, Hashable, Sendable {
    let key: String
    let keyCode: UInt16
    let modifiers: ShortcutModifiers

    var displayKey: String {
        switch keyCode {
        case UInt16(kVK_Space): return "Space"
        case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter): return "⏎"
        case UInt16(kVK_Tab): return "⇥"
        case UInt16(kVK_Delete): return "⌫"
        case UInt16(kVK_ForwardDelete): return "⌦"
        case UInt16(kVK_Escape): return "Esc"
        case UInt16(kVK_UpArrow): return "↑"
        case UInt16(kVK_DownArrow): return "↓"
        case UInt16(kVK_LeftArrow): return "←"
        case UInt16(kVK_RightArrow): return "→"
        case UInt16(kVK_F1): return "F1"
        case UInt16(kVK_F2): return "F2"
        case UInt16(kVK_F3): return "F3"
        case UInt16(kVK_F4): return "F4"
        case UInt16(kVK_F5): return "F5"
        case UInt16(kVK_F6): return "F6"
        case UInt16(kVK_F7): return "F7"
        case UInt16(kVK_F8): return "F8"
        case UInt16(kVK_F9): return "F9"
        case UInt16(kVK_F10): return "F10"
        case UInt16(kVK_F11): return "F11"
        case UInt16(kVK_F12): return "F12"
        default:
            return key.uppercased()
        }
    }

    var displayString: String {
        modifiers.displaySymbols + displayKey
    }

    var swiftUIKeyEquivalent: KeyEquivalent? {
        switch keyCode {
        case UInt16(kVK_Space): return .space
        case UInt16(kVK_Return): return .return
        case UInt16(kVK_Tab): return .tab
        case UInt16(kVK_Delete): return .delete
        case UInt16(kVK_ForwardDelete): return .deleteForward
        case UInt16(kVK_Escape): return .escape
        case UInt16(kVK_UpArrow): return .upArrow
        case UInt16(kVK_DownArrow): return .downArrow
        case UInt16(kVK_LeftArrow): return .leftArrow
        case UInt16(kVK_RightArrow): return .rightArrow
        default:
            guard let ch = key.lowercased().first else { return nil }
            return KeyEquivalent(ch)
        }
    }

    func matches(event: NSEvent) -> Bool {
        let eventMods = ShortcutModifiers(nsFlags: event.modifierFlags)
        guard eventMods == modifiers else { return false }
        if event.keyCode == keyCode {
            return true
        }
        if let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty, !key.isEmpty {
            return chars == key.lowercased()
        }
        return false
    }

    static func from(event: NSEvent) -> ShortcutBinding? {
        let keyCode = event.keyCode
        // Ignore pure modifier keys.
        let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
        guard !modifierKeyCodes.contains(keyCode) else { return nil }

        let modifiers = ShortcutModifiers(nsFlags: event.modifierFlags)
        let key = canonicalKey(for: keyCode, event: event)
        guard !key.isEmpty else { return nil }
        return ShortcutBinding(key: key, keyCode: keyCode, modifiers: modifiers)
    }

    private static func canonicalKey(for keyCode: UInt16, event: NSEvent) -> String {
        if let mapped = ansiKeyCodeMap[keyCode] {
            return mapped
        }
        if let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .controlCharacters),
           let first = raw.first {
            return String(first).lowercased()
        }
        return ""
    }

    private static let ansiKeyCodeMap: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "a", UInt16(kVK_ANSI_B): "b", UInt16(kVK_ANSI_C): "c", UInt16(kVK_ANSI_D): "d",
        UInt16(kVK_ANSI_E): "e", UInt16(kVK_ANSI_F): "f", UInt16(kVK_ANSI_G): "g", UInt16(kVK_ANSI_H): "h",
        UInt16(kVK_ANSI_I): "i", UInt16(kVK_ANSI_J): "j", UInt16(kVK_ANSI_K): "k", UInt16(kVK_ANSI_L): "l",
        UInt16(kVK_ANSI_M): "m", UInt16(kVK_ANSI_N): "n", UInt16(kVK_ANSI_O): "o", UInt16(kVK_ANSI_P): "p",
        UInt16(kVK_ANSI_Q): "q", UInt16(kVK_ANSI_R): "r", UInt16(kVK_ANSI_S): "s", UInt16(kVK_ANSI_T): "t",
        UInt16(kVK_ANSI_U): "u", UInt16(kVK_ANSI_V): "v", UInt16(kVK_ANSI_W): "w", UInt16(kVK_ANSI_X): "x",
        UInt16(kVK_ANSI_Y): "y", UInt16(kVK_ANSI_Z): "z",
        UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2", UInt16(kVK_ANSI_3): "3",
        UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5", UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7",
        UInt16(kVK_ANSI_8): "8", UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_ANSI_Comma): ",", UInt16(kVK_ANSI_Period): ".", UInt16(kVK_ANSI_Slash): "/",
        UInt16(kVK_ANSI_Semicolon): ";", UInt16(kVK_ANSI_Quote): "'",
        UInt16(kVK_ANSI_LeftBracket): "[", UInt16(kVK_ANSI_RightBracket): "]",
        UInt16(kVK_ANSI_Backslash): "\\", UInt16(kVK_ANSI_Minus): "-", UInt16(kVK_ANSI_Equal): "=",
        UInt16(kVK_ANSI_Grave): "`",
        UInt16(kVK_Space): " ",
        UInt16(kVK_Return): "\r",
        UInt16(kVK_Tab): "\t",
        UInt16(kVK_Escape): "esc",
        UInt16(kVK_F1): "f1", UInt16(kVK_F2): "f2", UInt16(kVK_F3): "f3", UInt16(kVK_F4): "f4",
        UInt16(kVK_F5): "f5", UInt16(kVK_F6): "f6", UInt16(kVK_F7): "f7", UInt16(kVK_F8): "f8",
        UInt16(kVK_F9): "f9", UInt16(kVK_F10): "f10", UInt16(kVK_F11): "f11", UInt16(kVK_F12): "f12"
    ]
}

enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case toggleVoiceInput
    case captureScreenshot
    case translateScreenshot
    case newUngroupedChat
    case toggleSidebar
    case toggleRightSidebar
    case toggleSessionSummary
    case openDesignLab

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleVoiceInput: "开始 / 结束语音输入"
        case .captureScreenshot: "区域截图与标注"
        case .translateScreenshot: "截图即翻译"
        case .newUngroupedChat: "新建无项目分组聊天"
        case .toggleSidebar: "折叠 / 展开左侧栏"
        case .toggleRightSidebar: "显示 / 隐藏右侧栏"
        case .toggleSessionSummary: "打开 / 关闭会话摘要"
        case .openDesignLab: "打开设计系统规范总览"
        }
    }

    var subtitle: String {
        switch self {
        case .toggleVoiceInput: "唯一语音触发入口；修改后顶部语音刘海面板内的快捷键徽章同步更新"
        case .captureScreenshot: "冻结多屏画面进入框选、矢量绘图、打码脱敏、翻译或一键贴入对话"
        case .translateScreenshot: "框选松手后立即撤除遮罩并弹出 DeepSeek Flash 悬浮快译卡片"
        case .newUngroupedChat: "在顶部无项目分组中快速新建空白会话"
        case .toggleSidebar: "切换左侧项目与历史会话栏的显示状态"
        case .toggleRightSidebar: "查看会话改动、项目文件与对话大纲"
        case .toggleSessionSummary: "在顶栏下方展开或收起当前会话的工作区、用量与活跃后台进程摘要"
        case .openDesignLab: "查看 DESIGN.md 语义令牌、Liquid Glass 材质与组件状态矩阵"
        }
    }

    var defaultBinding: ShortcutBinding {
        switch self {
        case .toggleVoiceInput:
            ShortcutBinding(key: "d", keyCode: UInt16(kVK_ANSI_D), modifiers: [.option])
        case .captureScreenshot:
            ShortcutBinding(key: "a", keyCode: UInt16(kVK_ANSI_A), modifiers: [.option])
        case .translateScreenshot:
            ShortcutBinding(key: "a", keyCode: UInt16(kVK_ANSI_A), modifiers: [.option, .shift])
        case .newUngroupedChat:
            ShortcutBinding(key: "n", keyCode: UInt16(kVK_ANSI_N), modifiers: [.command])
        case .toggleSidebar:
            ShortcutBinding(key: "s", keyCode: UInt16(kVK_ANSI_S), modifiers: [.command, .control])
        case .toggleRightSidebar:
            ShortcutBinding(key: "i", keyCode: UInt16(kVK_ANSI_I), modifiers: [.option, .command])
        case .toggleSessionSummary:
            ShortcutBinding(key: "i", keyCode: UInt16(kVK_ANSI_I), modifiers: [.option])
        case .openDesignLab:
            ShortcutBinding(key: "d", keyCode: UInt16(kVK_ANSI_D), modifiers: [.command, .shift])
        }
    }
}

enum ShortcutValidationError: Error, Equatable, Sendable {
    case missingPrimaryModifier
    case systemReserved(String)
    case conflictsWithAction(ShortcutAction)

    var message: String {
        switch self {
        case .missingPrimaryModifier:
            return "自定义快捷键必须包含 ⌘、⌥ 或 ⌃ 修饰键，以免与正常打字冲突。"
        case .systemReserved(let label):
            return "该组合键为 macOS 系统保留快捷键（\(label)），请选择其他组合。"
        case .conflictsWithAction(let action):
            return "与「\(action.title)」快捷键冲突，请选择其他组合。"
        }
    }
}

@Observable @MainActor final class ShortcutRegistry {
    private static let storagePrefix = "settings.shortcut.v1."

    private static let systemReservedBindings: [(binding: ShortcutBinding, label: String)] = [
        (ShortcutBinding(key: "q", keyCode: UInt16(kVK_ANSI_Q), modifiers: [.command]), "退出应用 ⌘Q"),
        (ShortcutBinding(key: "w", keyCode: UInt16(kVK_ANSI_W), modifiers: [.command]), "关闭窗口 ⌘W"),
        (ShortcutBinding(key: "h", keyCode: UInt16(kVK_ANSI_H), modifiers: [.command]), "隐藏应用 ⌘H"),
        (ShortcutBinding(key: "m", keyCode: UInt16(kVK_ANSI_M), modifiers: [.command]), "最小化窗口 ⌘M"),
        (ShortcutBinding(key: "c", keyCode: UInt16(kVK_ANSI_C), modifiers: [.command]), "复制 ⌘C"),
        (ShortcutBinding(key: "v", keyCode: UInt16(kVK_ANSI_V), modifiers: [.command]), "粘贴 ⌘V"),
        (ShortcutBinding(key: "x", keyCode: UInt16(kVK_ANSI_X), modifiers: [.command]), "剪切 ⌘X"),
        (ShortcutBinding(key: "a", keyCode: UInt16(kVK_ANSI_A), modifiers: [.command]), "全选 ⌘A"),
        (ShortcutBinding(key: "z", keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command]), "撤销 ⌘Z"),
        (ShortcutBinding(key: ",", keyCode: UInt16(kVK_ANSI_Comma), modifiers: [.command]), "打开设置 ⌘,")
    ]

    private let defaults: UserDefaults
    private(set) var bindings: [ShortcutAction: ShortcutBinding]
    var isRecording = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var loaded: [ShortcutAction: ShortcutBinding] = [:]
        let decoder = JSONDecoder()
        for action in ShortcutAction.allCases {
            if let data = defaults.data(forKey: Self.storagePrefix + action.rawValue),
               let saved = try? decoder.decode(ShortcutBinding.self, from: data) {
                loaded[action] = saved
            } else {
                loaded[action] = action.defaultBinding
            }
        }
        self.bindings = loaded
    }

    func binding(for action: ShortcutAction) -> ShortcutBinding {
        bindings[action] ?? action.defaultBinding
    }

    func isCustom(_ action: ShortcutAction) -> Bool {
        binding(for: action) != action.defaultBinding
    }

    var hasAnyCustomBinding: Bool {
        ShortcutAction.allCases.contains { isCustom($0) }
    }

    func validate(_ candidate: ShortcutBinding, for action: ShortcutAction) -> ShortcutValidationError? {
        guard candidate.modifiers.hasPrimaryModifier else {
            return .missingPrimaryModifier
        }

        if let reserved = Self.systemReservedBindings.first(where: { Self.equivalent($0.binding, candidate) }) {
            return .systemReserved(reserved.label)
        }

        for other in ShortcutAction.allCases where other != action {
            if Self.equivalent(binding(for: other), candidate) {
                return .conflictsWithAction(other)
            }
        }

        return nil
    }

    @discardableResult
    func setBinding(_ candidate: ShortcutBinding, for action: ShortcutAction) -> Result<Void, ShortcutValidationError> {
        if let error = validate(candidate, for: action) {
            return .failure(error)
        }
        bindings[action] = candidate
        persist(candidate, for: action)
        return .success(())
    }

    func reset(_ action: ShortcutAction) {
        bindings[action] = action.defaultBinding
        defaults.removeObject(forKey: Self.storagePrefix + action.rawValue)
    }

    func resetAll() {
        for action in ShortcutAction.allCases {
            reset(action)
        }
    }

    private func persist(_ binding: ShortcutBinding, for action: ShortcutAction) {
        if binding == action.defaultBinding {
            defaults.removeObject(forKey: Self.storagePrefix + action.rawValue)
            return
        }
        if let data = try? JSONEncoder().encode(binding) {
            defaults.set(data, forKey: Self.storagePrefix + action.rawValue)
        }
    }

    private static func equivalent(_ lhs: ShortcutBinding, _ rhs: ShortcutBinding) -> Bool {
        lhs.modifiers == rhs.modifiers &&
            (lhs.keyCode == rhs.keyCode || lhs.key.lowercased() == rhs.key.lowercased())
    }
}
