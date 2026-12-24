import AppKit
import AVFAudio
import Observation
import SololabCore
import SwiftUI

// MARK: - Inline Multimodal & Resource Block Views

struct MediaBlockView: View {
    @Environment(\.markdownWorkspaceRoot) private var workspaceRoot
    let payload: MediaPayload

    private static let safeImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "heic", "bmp"
    ]
    private static let maxPreviewBytes: UInt64 = 4 * 1024 * 1024

    private var workspaceImagePreview: (image: NSImage, link: WorkspaceFileLink, byteSize: UInt64)? {
        guard payload.dataBase64 == nil,
              payload.kind == .image || payload.kind == .resourceLink,
              let rawURI = payload.uri,
              let safeLink = WorkspaceFileLink.resolveLocation(rawURI, workspaceRoot: workspaceRoot) else {
            return nil
        }
        let ext = (safeLink.fileName as NSString).pathExtension.lowercased()
        guard Self.safeImageExtensions.contains(ext),
              let attrs = try? FileManager.default.attributesOfItem(atPath: safeLink.canonicalPath),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              fileSize > 0, fileSize <= Self.maxPreviewBytes,
              let nsImage = NSImage(contentsOfFile: safeLink.canonicalPath) else {
            return nil
        }
        return (nsImage, safeLink, fileSize)
    }

    var body: some View {
        switch payload.kind {
        case .image:
            ImageAttachmentCard(payload: payload, workspaceFallback: workspaceImagePreview)
        case .audio:
            AudioAttachmentCard(payload: payload)
        case .resource, .resourceLink, .unsupported:
            if let preview = workspaceImagePreview {
                ImageAttachmentCard(payload: payload, workspaceFallback: preview)
            } else {
                ResourceAttachmentCard(payload: payload)
            }
        }
    }
}

private struct ImageAttachmentCard: View {
    let payload: MediaPayload
    var workspaceFallback: (image: NSImage, link: WorkspaceFileLink, byteSize: UInt64)? = nil
    @State private var copied = false

    private var decodedImage: NSImage? {
        if let b64 = payload.dataBase64,
           let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
           let img = NSImage(data: data) {
            return img
        }
        return workspaceFallback?.image
    }

    var body: some View {
        if let nsImage = decodedImage {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: DS.Size.toolDetailMaxHeight, alignment: .leading)
                    .clipShape(.rect(cornerRadius: DS.Radius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                            .strokeBorder(DS.Color.borderSubtle, lineWidth: 0.5)
                    )

                HStack(spacing: DS.Space.sm) {
                    Image(systemName: "photo")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)

                    Text(workspaceFallback?.link.relativePath ?? payload.name ?? payload.mimeType)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .lineLimit(1)

                    if let bytes = payload.byteSize ?? workspaceFallback?.byteSize {
                        Text(formatByteCount(bytes))
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    }

                    Spacer(minLength: DS.Space.sm)

                    if let safeLink = workspaceFallback?.link {
                        IconButton("folder", label: "在访达中显示图片") {
                            safeLink.revealInFinder()
                        }
                        .help("在访达中显示")
                    }

                    IconButton(copied ? "checkmark" : "doc.on.doc", label: copied ? "已复制图片" : "复制图片") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([nsImage])
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }
            }
            .padding(DS.Space.md)
            .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        } else {
            ResourceAttachmentCard(payload: payload, fallbackNote: "未内联解码（未知图片格式或体积超出预览限制）")
        }
    }
}

@Observable @MainActor private final class OnDemandAudioController: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    var durationSeconds: TimeInterval?
    var errorText: String?
    private var player: AVAudioPlayer?

    func toggle(base64: String?) {
        if isPlaying {
            stop()
            return
        }
        guard let base64,
              let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
            errorText = "音频数据不可用"
            return
        }
        do {
            let audioPlayer = try AVAudioPlayer(data: data)
            audioPlayer.delegate = self
            audioPlayer.prepareToPlay()
            durationSeconds = audioPlayer.duration
            if audioPlayer.play() {
                player = audioPlayer
                isPlaying = true
                errorText = nil
            } else {
                errorText = "无法播放该音频格式"
            }
        } catch {
            errorText = "无法解码音频（\(error.localizedDescription)）"
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.player = nil
        }
    }
}

private struct AudioAttachmentCard: View {
    let payload: MediaPayload
    @State private var controller = OnDemandAudioController()

    var body: some View {
        HStack(spacing: DS.Space.md) {
            if payload.dataBase64 != nil {
                ActionButton(
                    controller.isPlaying ? "停止" : "播放音频",
                    systemImage: controller.isPlaying ? "stop.fill" : "play.fill",
                    variant: .secondary
                ) {
                    controller.toggle(base64: payload.dataBase64)
                }
            } else {
                Image(systemName: "waveform")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentTertiary)
            }

            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text(payload.name ?? "音频片段")
                    .font(DS.Typography.controlMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .lineLimit(1)

                HStack(spacing: DS.Space.sm) {
                    Text(payload.mimeType.isEmpty ? "audio" : payload.mimeType)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentSecondary)

                    if let dur = controller.durationSeconds, dur > 0 {
                        Text(String(format: "%.1fs", dur))
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    } else if let bytes = payload.byteSize {
                        Text(formatByteCount(bytes))
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    }

                    if let err = controller.errorText {
                        Text(err)
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.statusDanger)
                    } else if payload.dataBase64 == nil {
                        Text("格式受限或未附带音频字节")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .onDisappear { controller.stop() }
    }
}

private struct ResourceAttachmentCard: View {
    let payload: MediaPayload
    var fallbackNote: String? = nil
    @State private var expanded = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var safeWebURL: URL? {
        guard let raw = payload.uri, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" || scheme == "mailto" else {
            return nil
        }
        return url
    }

    private var displayTitle: String {
        payload.name ?? payload.uri ?? "资源文件"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: payload.kind == .resourceLink ? "link" : "doc.text")
                    .font(DS.Typography.control)
                    .foregroundStyle(DS.Color.contentSecondary)

                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    Text(displayTitle)
                        .font(DS.Typography.controlMedium)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: DS.Space.sm) {
                        if !payload.mimeType.isEmpty {
                            Text(payload.mimeType)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }
                        if let bytes = payload.byteSize {
                            Text(formatByteCount(bytes))
                                .font(DS.Typography.caption)
                                .monospacedDigit()
                                .foregroundStyle(DS.Color.contentTertiary)
                        }
                        if let note = fallbackNote {
                            Text(note)
                                .font(DS.Typography.caption)
                                .foregroundStyle(DS.Color.contentTertiary)
                        }
                    }
                }

                Spacer(minLength: DS.Space.sm)

                if let webURL = safeWebURL {
                    IconButton("arrow.up.right.square", label: "在浏览器中打开链接") {
                        NSWorkspace.shared.open(webURL)
                    }
                }

                if let copyTarget = payload.textPreview ?? payload.uri ?? payload.name {
                    IconButton(copied ? "checkmark" : "doc.on.doc", label: "复制资源信息") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copyTarget, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                }

                if let preview = payload.textPreview, !preview.isEmpty {
                    IconButton(expanded ? "chevron.up" : "chevron.down", label: expanded ? "收起资源预览" : "展开资源预览") {
                        withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                            expanded.toggle()
                        }
                    }
                }
            }

            if expanded, let preview = payload.textPreview, !preview.isEmpty {
                BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                    Text(preview)
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentPrimary)
                        .lineSpacing(DS.Typography.codeLineSpacing)
                        .textSelection(.enabled)
                        .padding(DS.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(DS.Color.surfaceCanvas, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
            }
        }
        .padding(.horizontal, DS.Space.lg)
        .padding(.vertical, DS.Space.md)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
    }
}

private func formatByteCount(_ bytes: u64Alias) -> String {
    if bytes < 1024 {
        return "\(bytes) B"
    } else if bytes < 1024 * 1024 {
        return String(format: "%.1f KB", Double(bytes) / 1024.0)
    }
    return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
}

private typealias u64Alias = UInt64

// MARK: - Interactive Question & Answer Summary Card (Live & Replayed Q&A)

struct QuestionSummaryCardView: View {
    let summary: QuestionSummarySnapshot
    let agent: Agent
    var isExternallyLockedOrInterjected: Bool = false

    var submitAnswers: ((String) -> Void)? = nil

    private var canInteract: Bool {
        summary.acceptsAnswers && !summary.superseded && !isExternallyLockedOrInterjected
    }

    private var statusLabel: String {
        if summary.status == .failed { return "提问失败" }
        if !summary.items.isEmpty && summary.items.allSatisfy({ $0.answer?.isEmpty == false }) {
            return "已回答"
        }
        if summary.superseded || isExternallyLockedOrInterjected || summary.status == .interrupted {
            return "已跳过"
        }
        if canInteract || summary.status == .pending || summary.status == .inProgress {
            return "等待回答"
        }
        return "已结束"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.lg) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: "questionmark.bubble.fill")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.agent(agent))

                Text("扩展问答")
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentSecondary)

                if summary.title != "交互问答" && summary.title != "扩展问答" {
                    Text("·")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                    Text(summary.title)
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: DS.Space.sm)

                Text(statusLabel)
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(statusLabel == "等待回答" ? DS.Color.agent(agent) : DS.Color.contentSecondary)
            }

            if canInteract {
                QuestionnaireView(items: summary.items, agent: agent, submit: submitAnswers)
                    .id(summary.items)
            } else {
                ForEach(Array(summary.items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        Text(item.question)
                            .font(DS.Typography.controlSemibold)
                            .foregroundStyle(DS.Color.contentPrimary)
                        if let answer = item.answer, !answer.isEmpty {
                            let parsedAnswer = Questionnaire.parseOption(answer)
                            HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                                Label(parsedAnswer.title, systemImage: "checkmark.circle.fill")
                                    .font(DS.Typography.controlMedium)
                                    .foregroundStyle(DS.Color.agent(agent))
                                if parsedAnswer.isRecommended {
                                    Text("推荐")
                                        .font(DS.Typography.captionMedium)
                                        .foregroundStyle(DS.Color.agent(agent))
                                        .padding(.horizontal, DS.Space.sm)
                                        .padding(.vertical, DS.Space.xxs)
                                        .background(
                                            DS.Color.surfaceSelected,
                                            in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                                        )
                                }
                            }
                        } else {
                            ForEach(Array(item.options.enumerated()), id: \.offset) { index, option in
                                let parsed = Questionnaire.parseOption(option)
                                HStack(alignment: .firstTextBaseline, spacing: DS.Space.sm) {
                                    Text("[\(index + 1)] \(parsed.title)")
                                        .font(DS.Typography.control)
                                        .foregroundStyle(DS.Color.contentSecondary)
                                    if parsed.isRecommended {
                                        Text("推荐")
                                            .font(DS.Typography.captionMedium)
                                            .foregroundStyle(DS.Color.agent(agent))
                                            .padding(.horizontal, DS.Space.sm)
                                            .padding(.vertical, DS.Space.xxs)
                                            .background(
                                                DS.Color.surfaceSelected,
                                                in: .rect(cornerRadius: DS.Radius.xs, style: .continuous)
                                            )
                                    }
                                }
                            }
                        }
                    }
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(DS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.md, style: .continuous))
        .overlay(alignment: .leading) {
            Capsule()
                .fill(DS.Color.agent(agent))
                .frame(width: DS.Size.accentBarWidth)
                .padding(.vertical, DS.Space.lg)
        }
    }

}

// MARK: - Collapsible Redacted JSON Structure Tree & Segmented Raw Output

enum JSONTreeNodeValue: Sendable {
    case object([(key: String, value: JSONTreeNodeValue)])
    case array([JSONTreeNodeValue])
    case leaf(String)

    static func parse(from raw: String) -> JSONTreeNodeValue? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        guard obj is [String: Any] || obj is [Any] else {
            return nil
        }
        return convert(obj)
    }

    private static func convert(_ any: Any) -> JSONTreeNodeValue {
        if let dict = any as? [String: Any] {
            let pairs = dict.keys.sorted().map { key in
                (key: key, value: convert(dict[key] as Any))
            }
            return .object(pairs)
        }
        if let arr = any as? [Any] {
            return .array(arr.map(convert))
        }
        if let str = any as? String {
            return .leaf("\"\(str)\"")
        }
        if let num = any as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .leaf(num.boolValue ? "true" : "false")
            }
            return .leaf(num.stringValue)
        }
        if any is NSNull {
            return .leaf("null")
        }
        return .leaf(String(describing: any))
    }
}

struct JSONTreeSectionView: View {
    let title: String
    let rawText: String
    var defaultExpanded: Bool = true
    @State private var isExpanded: Bool = true
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, rawText: String, defaultExpanded: Bool = true) {
        self.title = title
        self.rawText = rawText
        self.defaultExpanded = defaultExpanded
        _isExpanded = State(initialValue: defaultExpanded)
    }

    var body: some View {
        let parsedTree = JSONTreeNodeValue.parse(from: rawText)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.sm) {
                Button {
                    withAnimation(DS.Motion.resolved(DS.Motion.disclosure, reduceMotion: reduceMotion)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))

                        Text(title)
                            .font(DS.Typography.captionMedium)
                            .foregroundStyle(DS.Color.contentSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: DS.Space.sm)

                IconButton(copied ? "checkmark" : "doc.on.doc", label: "复制\(title)") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rawText, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
            }
            .padding(.horizontal, DS.Space.md)
            .frame(height: DS.Size.controlSm)

            if isExpanded {
                Rectangle()
                    .fill(DS.Color.borderSubtle)
                    .frame(height: 0.5)
                    .opacity(0.45)

                if let tree = parsedTree {
                    BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            JSONTreeBranchView(label: nil, node: tree, depth: 0)
                        }
                        .padding(DS.Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    SegmentedPlainOutputView(text: rawText)
                }
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }
}

private struct JSONTreeBranchView: View {
    let label: String?
    let node: JSONTreeNodeValue
    let depth: Int
    @State private var expanded: Bool

    init(label: String?, node: JSONTreeNodeValue, depth: Int) {
        self.label = label
        self.node = node
        self.depth = depth
        _expanded = State(initialValue: depth < 2)
    }

    var body: some View {
        switch node {
        case let .leaf(val):
            HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                if let label {
                    Text("\(label):")
                        .font(DS.Typography.code)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
                Text(val)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .textSelection(.enabled)
            }
            .padding(.leading, CGFloat(depth) * DS.Space.lg)

        case let .object(pairs):
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        if let label {
                            Text(label)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }
                        Text("{\(pairs.count)}")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, CGFloat(depth) * DS.Space.lg)

                if expanded {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        JSONTreeBranchView(label: pair.key, node: pair.value, depth: depth + 1)
                    }
                }
            }

        case let .array(items):
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "chevron.right")
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Color.contentTertiary)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        if let label {
                            Text(label)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentSecondary)
                        }
                        Text("[\(items.count)]")
                            .font(DS.Typography.caption)
                            .monospacedDigit()
                            .foregroundStyle(DS.Color.contentTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, CGFloat(depth) * DS.Space.lg)

                if expanded {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, child in
                        JSONTreeBranchView(label: "[\(idx)]", node: child, depth: depth + 1)
                    }
                }
            }
        }
    }
}

struct SegmentedPlainOutputView: View {
    let text: String
    private let pageLines = 200
    @State private var visibleLineLimit = 200

    var body: some View {
        let allLines = text.components(separatedBy: "\n")
        let hasMore = allLines.count > visibleLineLimit
        let displayed = hasMore
            ? allLines.prefix(visibleLineLimit).joined(separator: "\n")
            : text

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            BoundedScrollArea(maxHeight: DS.Size.toolDetailMaxHeight, allowsHorizontalScroll: true) {
                Text(displayed)
                    .font(DS.Typography.code)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineSpacing(DS.Typography.codeLineSpacing)
                    .textSelection(.enabled)
                    .padding(DS.Space.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if hasMore {
                let remaining = allLines.count - visibleLineLimit
                Button {
                    visibleLineLimit += pageLines
                } label: {
                    Text("继续加载（剩余 \(remaining) 行）")
                        .font(DS.Typography.captionMedium)
                        .foregroundStyle(DS.Color.contentSecondary)
                        .padding(.horizontal, DS.Space.md)
                        .padding(.bottom, DS.Space.sm)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ToolLocationsBar: View {
    @Environment(\.markdownWorkspaceRoot) private var workspaceRoot
    let locations: [String]
    @State private var copiedLoc: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            ForEach(locations, id: \.self) { loc in
                let safeLink = WorkspaceFileLink.resolveLocation(loc, workspaceRoot: workspaceRoot)
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: safeLink != nil ? "doc.text" : "mappin.and.ellipse")
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Color.contentTertiary)

                    if let safeLink {
                        Button {
                            safeLink.openInDefaultEditor()
                        } label: {
                            Text(safeLink.copyableReference)
                                .font(DS.Typography.code)
                                .foregroundStyle(DS.Color.contentPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("点击在默认编辑器中打开（按住 Option 在访达中显示）")
                        .contextMenu {
                            Button("在默认编辑器中打开 \(safeLink.pillLabel)") {
                                safeLink.openInDefaultEditor()
                            }
                            if let line = safeLink.startLine {
                                ForEach(WorkspaceFileLink.LineEditor.allCases, id: \.self) { editor in
                                    if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor.rawValue) {
                                        Button("用 \(app.deletingPathExtension().lastPathComponent) 打开第 \(line) 行") {
                                            safeLink.openAtLine(in: editor, application: app)
                                        }
                                    }
                                }
                            }
                            Button("在访达中显示 \(safeLink.fileName)") {
                                safeLink.revealInFinder()
                            }
                            Button("复制 \(safeLink.copyableReference)") {
                                safeLink.copyRelativeReference()
                            }
                        }
                    } else {
                        Text(loc)
                            .font(DS.Typography.code)
                            .foregroundStyle(DS.Color.contentSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    Spacer(minLength: DS.Space.sm)

                    if let safeLink {
                        IconButton("folder", label: "在访达中显示 \(safeLink.fileName)") {
                            safeLink.revealInFinder()
                        }
                        .help("在访达中显示")
                    }

                    IconButton(copiedLoc == loc ? "checkmark" : "doc.on.doc", label: safeLink != nil ? "复制相对路径" : "复制文件路径") {
                        if let safeLink {
                            safeLink.copyRelativeReference()
                        } else {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(loc, forType: .string)
                        }
                        copiedLoc = loc
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            if copiedLoc == loc { copiedLoc = nil }
                        }
                    }
                    .help(safeLink != nil ? "复制 \(safeLink!.copyableReference)" : "复制路径")
                }
                .padding(.horizontal, DS.Space.md)
                .frame(height: DS.Size.controlSm)
            }
        }
        .background(DS.Color.surfaceSunken, in: .rect(cornerRadius: DS.Radius.sm, style: .continuous))
    }
}
