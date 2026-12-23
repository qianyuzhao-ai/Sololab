import Foundation

enum VoiceTranscriptionMode: String, CaseIterable, Identifiable, Sendable {
    case smart = "SMART"
    case verbatim = "VERBATIM"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "智能顺滑（SMART，推荐）"
        case .verbatim: "逐字原样（VERBATIM）"
        }
    }

    var shortTitle: String {
        switch self {
        case .smart: "智能顺滑"
        case .verbatim: "逐字原样"
        }
    }
}

enum VoiceLanguagePreset: String, CaseIterable, Identifiable, Sendable {
    case auto
    case chinesePriority
    case englishPriority
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "自动检测（88 种语言，支持中英混说）"
        case .chinesePriority: "中文优先（zh-CN + en-US）"
        case .englishPriority: "英文优先（en-US）"
        case .custom: "自定义语言列表"
        }
    }

    func resolvedLanguageCodes(customRaw: String) -> [String] {
        switch self {
        case .auto:
            return []
        case .chinesePriority:
            return ["zh-CN", "en-US"]
        case .englishPriority:
            return ["en-US"]
        case .custom:
            return VoiceVocabularyParser.parseLanguageCodes(customRaw)
        }
    }
}

enum VoiceAutoDismissDelay: String, CaseIterable, Identifiable, Sendable {
    case manual
    case after3s
    case after5s

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: "手动关闭（默认）"
        case .after3s: "3 秒后自动收起"
        case .after5s: "5 秒后自动收起"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .manual: nil
        case .after3s: 3
        case .after5s: 5
        }
    }
}

enum VoiceInputError: Equatable, Sendable {
    case missingAPIKey
    case microphoneDenied
    case microphoneUnavailable(String)
    case connectionFailed(String)
    case emptyTranscript
    case disconnectedWithPartial(String)

    var title: String {
        switch self {
        case .missingAPIKey: "未配置 API Key"
        case .microphoneDenied: "需要麦克风权限"
        case .microphoneUnavailable: "麦克风不可用"
        case .connectionFailed: "语音识别连接失败"
        case .emptyTranscript: "未检测到语音"
        case .disconnectedWithPartial: "连接中断"
        }
    }

    var message: String {
        switch self {
        case .missingAPIKey:
            return "尚未配置 Gemini API Key，请前往「设置 → 语音输入」完成配置。"
        case .microphoneDenied:
            return "SoloLab 需要麦克风权限以实时转写语音，请在系统设置中开启。"
        case .microphoneUnavailable(let detail):
            return detail.isEmpty ? "未能启动麦克风输入设备，请检查音频设置后重试。" : detail
        case .connectionFailed(let detail):
            return detail.isEmpty ? "无法连接到 Gemini 语音转写服务，请检查网络或 API Key。" : detail
        case .emptyTranscript:
            return "本次录制未识别到有效语音内容，可重新录制。"
        case .disconnectedWithPartial(let detail):
            return detail.isEmpty ? "连接中断，已保留当前已识别内容。" : "连接中断（\(detail)），已保留已识别内容。"
        }
    }

    var isWarning: Bool {
        switch self {
        case .missingAPIKey, .emptyTranscript, .disconnectedWithPartial:
            return true
        case .microphoneDenied, .microphoneUnavailable, .connectionFailed:
            return false
        }
    }
}

enum VoiceInputPhase: Equatable, Sendable {
    case idle
    case preparing
    case listening
    case finalizing
    case completed
    case copied
    case error(VoiceInputError)

    var isActive: Bool {
        self != .idle
    }

    var isRecordingOrFinalizing: Bool {
        switch self {
        case .preparing, .listening, .finalizing:
            return true
        case .idle, .completed, .copied, .error:
            return false
        }
    }

    var statusTitle: String {
        switch self {
        case .idle: ""
        case .preparing: "正在准备"
        case .listening: "正在聆听"
        case .finalizing: "正在转写"
        case .completed: "已填入输入框"
        case .copied: "已复制到剪贴板"
        case .error(let err): err.title
        }
    }
}

struct VoiceAudioDevice: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
}

struct VoiceTranscribeConfig: Equatable, Sendable {
    static let maxVocabularyEntries = 1_000
    static let modelID = "models/gemini-transcribe-live-1"

    let apiKey: String
    let mode: VoiceTranscriptionMode
    let languageCodes: [String]
    let customVocabulary: [String]

    init(
        apiKey: String,
        mode: VoiceTranscriptionMode = .smart,
        languageCodes: [String] = [],
        customVocabulary: [String] = []
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mode = mode
        self.languageCodes = languageCodes
        self.customVocabulary = VoiceVocabularyParser.deduplicateAndClamp(customVocabulary)
    }
}

enum VoiceVocabularyParser {
    static let developerPresets: [String] = [
        "Sololab", "ACP", "SwiftUI", "Rust", "UniFFI",
        "Codex", "Antigravity", "Grok", "Pi", "Liquid Glass",
        "Keychain", "WebSocket", "Markdown", "Xcode", "macOS"
    ]

    static func parseTerms(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，;\n\r")
        let pieces = raw.components(separatedBy: separators)
        return deduplicateAndClamp(pieces)
    }

    static func parseLanguageCodes(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，;\n\r ")
        let pieces = raw.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        var result: [String] = []
        for code in pieces where seen.insert(code.lowercased()).inserted {
            result.append(code)
        }
        return result
    }

    static func mergeTerms(userTerms: [String], workspaceTerms: [String]) -> [String] {
        deduplicateAndClamp(userTerms + workspaceTerms)
    }

    static func deduplicateAndClamp(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(items.count, VoiceTranscribeConfig.maxVocabularyEntries))
        for raw in items {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
                if result.count >= VoiceTranscribeConfig.maxVocabularyEntries {
                    break
                }
            }
        }
        return result
    }
}

enum VoiceTranscriptPostProcessor {
    /// Joins finalized and interim transcript segments for live preview.
    static func combinedLiveText(committed: String, interim: String) -> String {
        let c = committed.trimmingCharacters(in: .whitespacesAndNewlines)
        let i = interim.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.isEmpty { return i }
        if i.isEmpty { return c }
        if needsSpaceBetween(c, i) {
            return c + " " + i
        }
        return c + i
    }

    /// Cleans spurious streaming spaces between CJK characters and collapses redundant whitespace.
    static func normalizeFinalText(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Collapse multiple horizontal spaces into a single space while preserving intentional newlines.
        let lines = trimmed.components(separatedBy: .newlines).map { line -> String in
            var collapsed = line.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            // Remove stray single spaces between CJK ideographs or CJK punctuation produced by streaming segmentation.
            collapsed = removeCJKInterSpaces(collapsed)
            return collapsed.trimmingCharacters(in: .whitespaces)
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func removeCJKInterSpaces(_ input: String) -> String {
        let scalars = Array(input.unicodeScalars)
        guard scalars.count >= 3 else { return input }
        var output: [UnicodeScalar] = []
        output.reserveCapacity(scalars.count)

        for idx in scalars.indices {
            let scalar = scalars[idx]
            if scalar == " ", idx > 0, idx + 1 < scalars.count {
                let prev = scalars[idx - 1]
                let next = scalars[idx + 1]
                if isCJKOrCJKPunctuation(prev) && isCJKOrCJKPunctuation(next) {
                    continue
                }
            }
            output.append(scalar)
        }
        return String(String.UnicodeScalarView(output))
    }

    private static func needsSpaceBetween(_ left: String, _ right: String) -> Bool {
        guard let last = left.unicodeScalars.last, let first = right.unicodeScalars.first else {
            return false
        }
        return isASCIIWord(last) && isASCIIWord(first)
    }

    private static func isASCIIWord(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39)
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
    }

    private static func isCJKOrCJKPunctuation(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return (v >= 0x4E00 && v <= 0x9FFF) // CJK Unified Ideographs
            || (v >= 0x3400 && v <= 0x4DBF) // CJK Extension A
            || (v >= 0x3000 && v <= 0x303F) // CJK Symbols & Punctuation
            || (v >= 0xFF00 && v <= 0xFFEF) // Fullwidth forms
    }
}
