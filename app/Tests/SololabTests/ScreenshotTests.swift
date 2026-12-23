import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Sololab

private final class ScreenshotInMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String]

    init(initial: [String: String] = [:]) {
        self.storage = initial
    }

    func saveSecret(_ value: String, account: String) throws {
        lock.withLock { storage[account] = value }
    }

    func loadSecret(account: String) throws -> String? {
        lock.withLock { storage[account] }
    }

    func deleteSecret(account: String) throws {
        _ = lock.withLock { storage.removeValue(forKey: account) }
    }
}

private final class MockScreenCaptureService: ScreenCaptureProviding, @unchecked Sendable {
    var hasPermission: Bool
    var framesToReturn: [CapturedDisplayFrame]
    private(set) var requestCount = 0

    init(hasPermission: Bool = true, frames: [CapturedDisplayFrame] = []) {
        self.hasPermission = hasPermission
        self.framesToReturn = frames
    }

    @MainActor func preflightPermission() -> Bool { hasPermission }

    @MainActor func requestPermission() -> Bool {
        requestCount += 1
        return hasPermission
    }

    @MainActor func captureAllDisplays(excludingWindowNumbers: Set<Int>) async throws -> [CapturedDisplayFrame] {
        guard hasPermission else { throw ScreenCaptureError.permissionDenied }
        return framesToReturn
    }
}

private final class MockDeepSeekTranslateService: DeepSeekTranslateService, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var capturedConfigs: [DeepSeekTranslateConfig] = []
    private(set) var capturedImages: [EncodedTranslationImage] = []
    var eventsToEmit: [DeepSeekTranslateEvent] = [
        .delta("你好，"),
        .delta("世界"),
        .completed(usage: DeepSeekUsage(promptTokens: 320, completionTokens: 12, totalTokens: 332), finishReason: "stop")
    ]
    var errorToThrow: Error?

    func streamTranslate(
        image: EncodedTranslationImage,
        config: DeepSeekTranslateConfig
    ) -> AsyncThrowingStream<DeepSeekTranslateEvent, Error> {
        lock.withLock {
            capturedConfigs.append(config)
            capturedImages.append(image)
        }
        let events = lock.withLock { eventsToEmit }
        let err = lock.withLock { errorToThrow }
        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            if let err {
                continuation.finish(throwing: err)
            } else {
                continuation.finish()
            }
        }
    }

    func testConnection(apiKey: String) async -> Result<Void, DeepSeekTranslateError> {
        apiKey.isEmpty ? .failure(.missingAPIKey) : .success(())
    }
}

private func makeSyntheticCGImage(
    width: Int,
    height: Int,
    leftRGB: (UInt8, UInt8, UInt8) = (240, 20, 20),
    rightRGB: (UInt8, UInt8, UInt8) = (20, 40, 230)
) throws -> CGImage {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            let rgb = x < width / 2 ? leftRGB : rightRGB
            // Add checkerboard pattern on left half so mosaic changes pixel variance cleanly.
            let delta: UInt8 = (x < width / 2 && ((x + y) % 2 == 0)) ? 120 : 0
            pixels[offset] = rgb.0 &- delta
            pixels[offset + 1] = rgb.1 &+ delta
            pixels[offset + 2] = rgb.2
            pixels[offset + 3] = 255
        }
    }
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let data = Data(pixels)
    let provider = try #require(CGDataProvider(data: data as CFData))
    return try #require(CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    ))
}

private func readPixelRGB(from image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
    guard x >= 0, y >= 0, x < image.width, y < image.height,
          let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else {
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
    ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return (rgba[0], rgba[1], rgba[2])
}

struct ScreenshotProtocolAndEncodingTests {
    @Test func deepSeekRequestEncodesFlashNonThinkingVisionPayload() throws {
        let image = try makeSyntheticCGImage(width: 64, height: 64)
        let encoded = try ImageRedactionEncoder.encodeForTranslation(image)
        #expect(encoded.mimeType == "image/png")
        #expect(encoded.dataURI.hasPrefix("data:image/png;base64,"))

        let config = DeepSeekTranslateConfig(
            apiKey: "sk-test-1234",
            targetLanguage: .simplifiedChinese,
            displayMode: .bilingual,
            preserveTerms: ["Sololab", "ACP"]
        )
        let bodyData = try DeepSeekTranslateClient.buildRequestBody(image: encoded, config: config)
        let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        #expect(json["model"] as? String == "deepseek-flash")
        #expect(json["stream"] as? Bool == true)
        let thinking = try #require(json["thinking"] as? [String: Any])
        #expect(thinking["type"] as? String == "disabled")

        let messages = try #require(json["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        let systemContent = try #require(messages[0]["content"] as? String)
        #expect(systemContent.contains("Sololab、ACP"))

        let userParts = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(userParts.count == 2)
        let imageBlock = try #require(userParts[0]["image_url"] as? [String: Any])
        #expect((imageBlock["url"] as? String)?.hasPrefix("data:image/png;base64,") == true)
        let textBlock = try #require(userParts[1]["text"] as? String)
        #expect(textBlock.contains("逐段对照"))
    }

    @Test func deepSeekSSEParserExtractsDeltasUsageFinishAndDone() {
        let deltaLine = #"data: {"choices":[{"delta":{"content":"端口已占用"},"finish_reason":null}]}"#
        #expect(DeepSeekSSEParser.parseLine(deltaLine) == [.delta("端口已占用")])

        let finishLine = #"data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":384,"completion_tokens":28,"total_tokens":412}}"#
        #expect(
            DeepSeekSSEParser.parseLine(finishLine)
                == [.finish(reason: "stop", usage: DeepSeekUsage(promptTokens: 384, completionTokens: 28, totalTokens: 412))]
        )

        #expect(DeepSeekSSEParser.parseLine("data: [DONE]") == [.done])
        #expect(DeepSeekSSEParser.parseLine(": keep-alive").isEmpty)

        #expect(DeepSeekTranslateClient.mapHTTPError(statusCode: 401, body: Data()) == .invalidAPIKey)
        #expect(DeepSeekTranslateClient.mapHTTPError(statusCode: 402, body: Data()) == .insufficientBalance)
        #expect(DeepSeekTranslateClient.mapHTTPError(statusCode: 429, body: Data()) == .rateLimited)
    }

    @Test func encoderDownscalesLargeImageAndFallsBackToJPEG() throws {
        let large = try makeSyntheticCGImage(width: 3200, height: 1600)
        let encoded = try ImageRedactionEncoder.encodeForTranslation(
            large,
            maxLongEdge: 2048,
            maxPNGBytes: 128
        )
        #expect(encoded.width == 2048)
        #expect(encoded.height == 1024)
        #expect(encoded.mimeType == "image/jpeg")
        #expect(encoded.dataURI.hasPrefix("data:image/jpeg;base64,"))
    }

    @Test func displayFrameCropsRetinaSamplesHexAndConvertsWindowCoords() throws {
        let retinaImage = try makeSyntheticCGImage(
            width: 400,
            height: 200,
            leftRGB: (255, 0, 0),
            rightRGB: (0, 255, 0)
        )
        let screenFrame = CGRect(x: 1440, y: 0, width: 200, height: 100)
        let cgWindows = [
            CGRect(x: 1460, y: 810, width: 80, height: 60), // local y = 810 - (900 - 100) = 10
            CGRect(x: 100, y: 100, width: 200, height: 200) // on another screen
        ]
        let localWindows = ScreenCaptureService.localWindowRects(
            for: screenFrame,
            primaryScreenHeight: 900,
            cgWindowRects: cgWindows
        )
        #expect(localWindows.count == 1)
        #expect(localWindows[0] == CGRect(x: 20, y: 10, width: 80, height: 60))

        let frame = CapturedDisplayFrame(
            displayID: 1,
            screenFrame: screenFrame,
            visibleFrame: screenFrame,
            scaleFactor: 2.0,
            image: retinaImage,
            windowRects: localWindows
        )

        let crop = try #require(frame.croppedCGImage(for: CGRect(x: 100, y: 10, width: 50, height: 40)))
        #expect(crop.width == 100)
        #expect(crop.height == 80)

        let rightHex = try #require(frame.samplePixelHex(at: CGPoint(x: 150, y: 50)))
        #expect(rightHex == "#00FF00")
        #expect(frame.hitWindowRect(at: CGPoint(x: 40, y: 30)) == localWindows[0])
        #expect(frame.hitWindowRect(at: CGPoint(x: 5, y: 5)) == nil)
    }

    @Test func redactionFirstCompositorStripsMarkupForTranslationButIncludesBothForExport() throws {
        let base = try makeSyntheticCGImage(
            width: 200,
            height: 100,
            leftRGB: (240, 10, 10),
            rightRGB: (10, 20, 230)
        )
        let redaction = AnnotationItem(
            kind: .redaction(style: .mosaic, rect: CGRect(x: 0, y: 0, width: 100, height: 100), brushPoints: []),
            color: .red,
            weight: .medium
        )
        let markup = AnnotationItem(
            kind: .rectangle(rect: CGRect(x: 110, y: 10, width: 80, height: 80), highlightFill: true),
            color: .green,
            weight: .thick
        )

        // Translation image: redactions baked, green markup EXCLUDED.
        let forTranslation = try #require(ScreenshotImageComposer.render(
            baseCrop: base,
            cropLogicalSize: CGSize(width: 200, height: 100),
            items: [redaction, markup],
            includeMarkup: false
        ))
        let transRightCenter = try #require(readPixelRGB(from: forTranslation, x: 150, y: 50))
        #expect(transRightCenter == (10, 20, 230))

        // Export image: redactions baked AND green highlight markup INCLUDED.
        let forExport = try #require(ScreenshotImageComposer.render(
            baseCrop: base,
            cropLogicalSize: CGSize(width: 200, height: 100),
            items: [redaction, markup],
            includeMarkup: true
        ))
        let exportRightCenter = try #require(readPixelRGB(from: forExport, x: 150, y: 50))
        #expect(exportRightCenter.1 > transRightCenter.1)
    }

    @Test func cachePrunerRemovesExpiredFilesAndPreservesProtectedDraftAttachments() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "sololab-screenshot-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let oldUnreferenced = tempDir.appending(path: "old-unreferenced.png")
        let oldProtected = tempDir.appending(path: "old-protected.png")
        let freshFile = tempDir.appending(path: "fresh.png")
        for url in [oldUnreferenced, oldProtected, freshFile] {
            try Data([0x89, 0x50]).write(to: url)
        }

        let tenDaysAgo = Date.now.addingTimeInterval(-10 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: oldUnreferenced.path)
        try FileManager.default.setAttributes([.modificationDate: tenDaysAgo], ofItemAtPath: oldProtected.path)

        ScreenshotCacheStore.pruneExpiredCache(
            in: tempDir,
            protectedPaths: [oldProtected.standardizedFileURL.path],
            maxAgeDays: 7
        )

        #expect(!FileManager.default.fileExists(atPath: oldUnreferenced.path))
        #expect(FileManager.default.fileExists(atPath: oldProtected.path))
        #expect(FileManager.default.fileExists(atPath: freshFile.path))
    }
}

@MainActor
struct ScreenshotControllerAndDocumentTests {
    @Test func annotationDocumentUndoRedoAndCounterAutoReuse() {
        let doc = AnnotationDocument()
        #expect(doc.nextCounterNumber == 1)

        let c1 = AnnotationItem(kind: .counter(number: doc.nextCounterNumber, anchor: CGPoint(x: 20, y: 20), target: nil), color: .red, weight: .medium)
        doc.add(c1)
        #expect(doc.nextCounterNumber == 2)

        let c2 = AnnotationItem(kind: .counter(number: doc.nextCounterNumber, anchor: CGPoint(x: 60, y: 20), target: CGPoint(x: 90, y: 40)), color: .blue, weight: .medium)
        doc.add(c2, select: true)
        #expect(doc.nextCounterNumber == 3)
        #expect(doc.canUndo == true)
        #expect(doc.canRedo == false)

        doc.undo()
        #expect(doc.items.count == 1)
        #expect(doc.nextCounterNumber == 2)
        #expect(doc.canRedo == true)

        doc.redo()
        #expect(doc.items.count == 2)
        #expect(doc.nextCounterNumber == 3)

        let hit = doc.hitTestTopmost(at: CGPoint(x: 60, y: 20))
        #expect(hit?.id == c2.id)

        doc.selectedID = c2.id
        doc.deleteSelected()
        #expect(doc.items.count == 1)
        #expect(doc.nextCounterNumber == 2)
    }

    @Test func controllerHandlesMissingKeyPreservesAnnotationsAndStreamsTranslation() async throws {
        let suite = "dev.sololab.tests.screenshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = WorkbenchStore(chats: [])
        store.current.draft = "请帮我看这个错误："

        let secretStore = ScreenshotInMemorySecretStore()
        let notch = NotchCoordinator()
        let translateMock = MockDeepSeekTranslateService()

        let baseImage = try makeSyntheticCGImage(width: 400, height: 200)
        let frame = CapturedDisplayFrame(
            displayID: 42,
            screenFrame: CGRect(x: 0, y: 0, width: 200, height: 100),
            visibleFrame: CGRect(x: 0, y: 0, width: 200, height: 100),
            scaleFactor: 2.0,
            image: baseImage,
            windowRects: []
        )

        let controller = ScreenshotController(
            store: store,
            settings: settings,
            deepSeekSecretStore: secretStore,
            notchCoordinator: notch,
            captureService: MockScreenCaptureService(hasPermission: true, frames: [frame]),
            translateService: translateMock
        )

        controller.beginSelectionSession(with: [frame])
        #expect(controller.phase == .selecting)
        #expect(notch.isQuotaHoverSuppressed == true)

        controller.finishInitialSelection(CGRect(x: 10, y: 10, width: 120, height: 60), on: 42)
        #expect(controller.phase == .editing)

        // Draw an annotation before attempting translation with missing API key.
        let arrow = AnnotationItem(kind: .arrow(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 60, y: 40)), color: .red, weight: .medium)
        controller.annotationDocument.add(arrow)

        controller.toggleInplaceTranslation()
        #expect(controller.phase == .translatingInplace)
        #expect(controller.translationState == .missingAPIKey)
        // Drawn annotations must remain intact when API key is missing!
        #expect(controller.annotationDocument.items.count == 1)

        // Now save DeepSeek API key and retry translation.
        try secretStore.saveSecret("sk-valid-key", account: KeychainSecretStore.deepSeekAPIKeyAccount)
        controller.retryTranslation()

        // Wait briefly for the async stream task to complete on MainActor.
        for _ in 0..<40 {
            if case .completed = controller.translationState { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        if case .completed(let text, _, let usage, let truncated) = controller.translationState {
            #expect(text == "你好，世界")
            #expect(usage?.totalTokens == 332)
            #expect(truncated == false)
        } else {
            Issue.record("Expected completed translation state, got \(controller.translationState)")
        }

        // Attach both composed image and translation into current Composer without overwriting draft.
        let attached = controller.attachScreenshotAndTranslationToComposer()
        #expect(attached == true)
        #expect(controller.phase == .idle)
        #expect(notch.isQuotaHoverSuppressed == false)
        #expect(store.current.draft == "请帮我看这个错误：你好，世界")
        #expect(store.current.files.count == 1)
        if let path = store.current.files.first {
            #expect(FileManager.default.fileExists(atPath: path))
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    @Test func screenshotShortcutsRegisterDefaultsAndRejectConflicts() {
        let suite = "dev.sololab.tests.screenshot.shortcuts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registry = ShortcutRegistry(defaults: defaults)
        #expect(registry.binding(for: .captureScreenshot).displayString == "⌥A")
        #expect(registry.binding(for: .translateScreenshot).displayString == "⌥⇧A")

        let optA = registry.binding(for: .captureScreenshot)
        #expect(registry.validate(optA, for: .translateScreenshot) == .conflictsWithAction(.captureScreenshot))
    }

    @Test func permissionDeniedMovesToPermissionRequiredState() {
        let suite = "dev.sololab.tests.screenshot.perm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let store = WorkbenchStore(chats: [])
        let captureMock = MockScreenCaptureService(hasPermission: false)
        let controller = ScreenshotController(
            store: store,
            settings: settings,
            deepSeekSecretStore: ScreenshotInMemorySecretStore(),
            captureService: captureMock,
            translateService: MockDeepSeekTranslateService()
        )

        controller.triggerCapture(mode: .captureAndAnnotate, fromComposerToolbar: false)
        #expect(controller.phase == .permissionRequired)
        #expect(captureMock.requestCount == 1)
        controller.cancel()
        #expect(controller.phase == .idle)
    }
}
