import CoreGraphics
import Foundation

enum ScreenshotTriggerMode: String, Sendable, Equatable {
    case captureAndAnnotate
    case quickTranslate
}

enum ScreenshotTranslationLanguage: String, CaseIterable, Identifiable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case traditionalChinese = "zh-Hant"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        case .japanese: "日本語"
        case .traditionalChinese: "繁體中文"
        }
    }

    var promptDescription: String {
        switch self {
        case .simplifiedChinese: "简体中文（zh-Hans）"
        case .english: "English"
        case .japanese: "日本語（ja）"
        case .traditionalChinese: "繁體中文（zh-Hant）"
        }
    }
}

enum ScreenshotTranslationDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case translationOnly
    case bilingual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translationOnly: "仅译文"
        case .bilingual: "原文对照"
        }
    }

    var settingsTitle: String {
        switch self {
        case .translationOnly: "仅看译文（推荐）"
        case .bilingual: "原文与译文对照"
        }
    }
}

enum ScreenshotRedactionStyle: String, CaseIterable, Identifiable, Sendable {
    case mosaic
    case blur

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mosaic: "像素马赛克"
        case .blur: "高斯模糊"
        }
    }
}

enum ScreenshotPhase: Equatable, Sendable {
    case idle
    case permissionRequired
    case selecting
    case editing
    case translatingInplace
    case quickTranslating

    var isOverlayActive: Bool {
        switch self {
        case .selecting, .editing, .translatingInplace:
            return true
        case .idle, .permissionRequired, .quickTranslating:
            return false
        }
    }

    var isActive: Bool {
        self != .idle
    }
}

struct DeepSeekUsage: Equatable, Sendable, Codable {
    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

enum ScreenshotTranslationState: Equatable, Sendable {
    case idle
    case streaming(text: String, startedAt: Date)
    case completed(text: String, durationSeconds: Double, usage: DeepSeekUsage?, truncated: Bool)
    case missingAPIKey
    case failed(message: String, partialText: String)

    var displayText: String {
        switch self {
        case .idle, .missingAPIKey:
            return ""
        case .streaming(let text, _):
            return text
        case .completed(let text, _, _, _):
            return text
        case .failed(_, let partialText):
            return partialText
        }
    }

    var isStreaming: Bool {
        if case .streaming = self { return true }
        return false
    }

    var hasCopyableText: Bool {
        !displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct CapturedDisplayFrame: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    /// Global AppKit screen frame (bottom-left origin, logical points).
    let screenFrame: CGRect
    /// Global AppKit visible frame excluding menu bar & dock.
    let visibleFrame: CGRect
    let scaleFactor: CGFloat
    let image: CGImage
    /// Front-to-back window bounds in display-local top-left logical points.
    let windowRects: [CGRect]

    var localBounds: CGRect {
        CGRect(origin: .zero, size: screenFrame.size)
    }

    /// Maps a display-local top-left logical rect to a pixel-aligned rect inside `image` and crops it.
    func croppedCGImage(for localRect: CGRect) -> CGImage? {
        let clamped = localRect.standardized.intersection(localBounds)
        guard clamped.width >= 1, clamped.height >= 1 else { return nil }
        let scaleX = CGFloat(image.width) / max(1, screenFrame.width)
        let scaleY = CGFloat(image.height) / max(1, screenFrame.height)
        let pixelRect = CGRect(
            x: floor(clamped.minX * scaleX),
            y: floor(clamped.minY * scaleY),
            width: max(1, ceil(clamped.width * scaleX)),
            height: max(1, ceil(clamped.height * scaleY))
        ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard pixelRect.width >= 1, pixelRect.height >= 1 else { return nil }
        return image.cropping(to: pixelRect)
    }

    /// Samples the sRGB hex color (`#RRGGBB`) at a display-local top-left logical point.
    func samplePixelHex(at localPoint: CGPoint) -> String? {
        guard localBounds.contains(localPoint) else { return nil }
        let scaleX = CGFloat(image.width) / max(1, screenFrame.width)
        let scaleY = CGFloat(image.height) / max(1, screenFrame.height)
        let px = min(max(0, Int(floor(localPoint.x * scaleX))), image.width - 1)
        let py = min(max(0, Int(floor(localPoint.y * scaleY))), image.height - 1)
        guard let pixel = image.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)) else {
            return nil
        }
        var rgba = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", rgba[0], rgba[1], rgba[2])
    }

    /// Samples a small square patch around a display-local point for the 8x pixel loupe.
    func loupePatch(centeredAt localPoint: CGPoint, pixelRadius: Int = 7) -> CGImage? {
        guard localBounds.contains(localPoint) else { return nil }
        let scaleX = CGFloat(image.width) / max(1, screenFrame.width)
        let scaleY = CGFloat(image.height) / max(1, screenFrame.height)
        let cx = Int(floor(localPoint.x * scaleX))
        let cy = Int(floor(localPoint.y * scaleY))
        let side = pixelRadius * 2 + 1
        let x0 = min(max(0, cx - pixelRadius), max(0, image.width - side))
        let y0 = min(max(0, cy - pixelRadius), max(0, image.height - side))
        let rect = CGRect(
            x: x0,
            y: y0,
            width: min(side, image.width - x0),
            height: min(side, image.height - y0)
        )
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        return image.cropping(to: rect)
    }

    /// Returns the topmost visible window frame containing `localPoint`, if any.
    func hitWindowRect(at localPoint: CGPoint) -> CGRect? {
        windowRects.first { $0.contains(localPoint) }
    }
}

enum ScreenshotCacheStore {
    static var cacheDirectory: URL {
        URL.cachesDirectory
            .appending(path: "Sololab", directoryHint: .isDirectory)
            .appending(path: "Screenshots", directoryHint: .isDirectory)
    }

    static func makeAttachmentURL(in directory: URL = cacheDirectory, now: Date = .now) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let filename = "Screenshot-\(formatter.string(from: now))-\(suffix).png"
        return directory.appending(path: filename)
    }

    static func makeExportFilename(now: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "SoloLab-Screenshot-\(formatter.string(from: now)).png"
    }

    /// Removes cached screenshot files older than `maxAgeDays` unless referenced by active drafts.
    static func pruneExpiredCache(
        in directory: URL = cacheDirectory,
        protectedPaths: Set<String> = [],
        maxAgeDays: Int = 7,
        now: Date = .now
    ) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let cutoff = now.addingTimeInterval(-TimeInterval(maxAgeDays) * 86_400)
        for url in entries {
            let standardized = url.standardizedFileURL.path
            guard !protectedPaths.contains(standardized) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff else {
                continue
            }
            try? fm.removeItem(at: url)
        }
    }
}
