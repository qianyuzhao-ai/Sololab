import AVFoundation
import QuickLook
import QuickLookThumbnailing
import SwiftUI

struct AttachmentPreviewStrip: View {
    let files: [String]
    let remove: (String) -> Void
    @State private var selection: URL?

    var body: some View {
        let urls = files.map { URL(fileURLWithPath: $0, isDirectory: false) }
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: DS.Space.lg) {
                    ForEach(urls, id: \.self) { url in
                        AttachmentPreviewTile(url: url) {
                            selection = url
                        } remove: {
                            if selection == url { selection = nil }
                            remove(url.path)
                        }
                    }
                }
                .padding(.horizontal, DS.Space.sm)
                .padding(.top, DS.Space.sm)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: urls) { old, new in
                if let last = new.last, !old.contains(last) {
                    reader.scrollTo(last, anchor: .trailing)
                }
            }
        }
        .quickLookPreview($selection, in: urls)
    }
}

private struct AttachmentPreviewTile: View {
    let url: URL
    let preview: () -> Void
    let remove: () -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: CGImage?
    @State private var duration: String?

    var body: some View {
        let attachment = ComposerAttachment(url.path)
        Button(action: preview) {
            VStack(spacing: DS.Space.xs) {
                artwork(attachment)
                Text(verbatim: attachment.name)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Color.contentSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: DS.Size.attachmentPreviewWidth)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressButtonStyle())
        .accessibilityLabel("预览 \(attachment.name)")
        .help(url.path)
        .overlay(alignment: .topTrailing) {
            ZStack {
                IconButton("xmark", label: "移除 \(attachment.name)", size: .mini, action: remove)
            }
            .background(DS.Color.surfaceRaised, in: Circle())
            .dsShadow(DS.Shadow.canvas)
            .offset(x: DS.Space.xs, y: -DS.Space.xs)
        }
        .task(id: displayScale) {
            let image = await AttachmentPreview.thumbnail(for: url, scale: displayScale)
            if !Task.isCancelled { thumbnail = image }
        }
    }

    private func artwork(_ attachment: ComposerAttachment) -> some View {
        RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
            .fill(DS.Color.surfaceSunken)
            .frame(width: DS.Size.attachmentPreviewWidth, height: DS.Size.attachmentPreviewHeight)
            .overlay {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: displayScale)
                        .resizable()
                        .aspectRatio(contentMode: attachment.isImage || attachment.isVideo ? .fill : .fit)
                } else {
                    Image(systemName: attachment.symbol)
                        .font(DS.Typography.title)
                        .foregroundStyle(DS.Color.contentSecondary)
                }
            }
            .clipShape(.rect(cornerRadius: DS.Radius.sm, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if attachment.isVideo {
                    HStack(spacing: DS.Space.xs) {
                        Image(systemName: "play.fill")
                        if let duration { Text(duration).monospacedDigit() }
                    }
                    .font(DS.Typography.captionMedium)
                    .foregroundStyle(DS.Color.contentPrimary)
                    .padding(.vertical, DS.Space.xxs)
                    .padding(.horizontal, DS.Space.sm)
                    .background(DS.Color.surfaceRaised, in: .rect(cornerRadius: DS.Radius.xs, style: .continuous))
                    .padding(DS.Space.xs)
                    .task {
                        let asset = AVURLAsset(url: url)
                        if let time = try? await asset.load(.duration), !Task.isCancelled {
                            duration = AttachmentPreview.durationLabel(seconds: time.seconds)
                        }
                    }
                }
            }
    }
}

enum AttachmentPreview {
    static func thumbnail(for url: URL, scale: CGFloat) async -> CGImage? {
        let size = CGSize(width: DS.Size.attachmentPreviewWidth, height: DS.Size.attachmentPreviewHeight)
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: size, scale: scale, representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }

    static func durationLabel(seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let rounded = seconds.rounded(.up)
        return Duration.seconds(rounded).formatted(.time(pattern: rounded >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
