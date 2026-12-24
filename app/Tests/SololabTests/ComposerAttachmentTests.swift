import AppKit
import CoreTransferable
import Testing
@testable import Sololab

@MainActor struct ComposerAttachmentTests {
    @Test func pasteKeepsLocalFilesInOrderAndLeavesTextToAppKit() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let files = [URL(fileURLWithPath: "/tmp/图片.png"), URL(fileURLWithPath: "/tmp/文档 1.pdf")]
        #expect(board.writeObjects(files as [NSURL]))
        #expect(ComposerPaste.supportsAttachments(board))
        #expect(try ComposerPaste.urls(from: board) == files)
        board.clearContents()
        board.setString("https://example.org/image.png", forType: .string)
        #expect(!ComposerPaste.supportsAttachments(board))
        #expect(try ComposerPaste.urls(from: board).isEmpty)
    }

    @Test func pasteCachesOnePNGPerImageEvenWithMultipleRepresentations() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let tiff = try #require(bitmap.tiffRepresentation)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        for includePNG in [false, true] {
            board.clearContents()
            board.setData(tiff, forType: .tiff)
            if includePNG { board.setData(png, forType: .png) }
            #expect(ComposerPaste.supportsAttachments(board))
            let urls = try ComposerPaste.urls(from: board, in: root)
            #expect(urls.count == 1)
            let url = try #require(urls.first)
            let data = try Data(contentsOf: url)
            #expect(data.starts(with: png.prefix(8)))
            #expect(NSBitmapImageRep(data: data)?.pixelsWide == 8)
        }
    }

    @Test func previewDistinguishesMediaAndFormatsVideoTime() {
        #expect(ComposerAttachment("截图.PNG").isImage)
        #expect(ComposerAttachment("录屏.mov").isVideo)
        #expect(!ComposerAttachment("示例.pdf").isVideo)
        #expect(AttachmentPreview.durationLabel(seconds: 0.2) == "0:01")
        #expect(AttachmentPreview.durationLabel(seconds: 76) == "1:16")
        #expect(AttachmentPreview.durationLabel(seconds: 3601) == "1:00:01")
        #expect(AttachmentPreview.durationLabel(seconds: .nan) == nil)
        #expect(AttachmentPreview.durationLabel(seconds: .infinity) == nil)
        #expect(AttachmentPreview.durationLabel(seconds: 0) == nil)
    }

    @Test func thumbnailUsesBoundedResolutionAndHandlesMissingFile() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("示例.png")
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 320, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: url)
        #expect(await AttachmentPreview.isReadable(url))
        let image = try #require(await AttachmentPreview.thumbnail(for: url, scale: 2))
        #expect(image.width > 0 && image.width <= Int(DS.Size.attachmentPreviewWidth * 2))
        #expect(image.height > 0 && image.height <= Int(DS.Size.attachmentPreviewHeight * 2))
        let missing = root.appendingPathComponent("missing.png")
        #expect(await AttachmentPreview.thumbnail(for: missing, scale: 2) == nil)
        #expect(await !AttachmentPreview.isReadable(missing))
        #expect(await !AttachmentPreview.isReadable(root))
    }

    @Test func composerImportsLocalFileURL() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("文档 1.pdf")
        try Data([1]).write(to: url)
        let provider = NSItemProvider(object: url as NSURL)
        let dropped: DroppedFile = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadTransferable(type: DroppedFile.self) { result in
                continuation.resume(with: result)
            }
        }
        #expect(dropped.url.path == url.path)
    }

    @Test func editorAcceptsMixedFilesWithoutChangingText() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = ["截图 1.png", "movie.mp4", "note.txt"].map { root.appendingPathComponent($0) }
        for url in urls { try Data([1]).write(to: url) }
        let drag = FileDrag()
        defer { drag.draggingPasteboard.releaseGlobally() }
        try #require(drag.draggingPasteboard.writeObjects(urls as [NSURL]))

        let chat = Conversation("新聊天", .agy)
        let editor = Editor.ComposerTextView()
        editor.isRichText = false
        editor.string = "原始草稿"
        var targeted = false
        editor.onFileTargetChange = { targeted = $0 }
        editor.onFileDrop = { _ = chat.attachFiles($0) }
        #expect(editor.acceptableDragTypes.contains(.fileURL))
        #expect(editor.draggingEntered(drag) == .copy)
        #expect(targeted)
        #expect(editor.prepareForDragOperation(drag))
        #expect(editor.performDragOperation(drag))
        #expect(!targeted)
        #expect(editor.string == "原始草稿")
        #expect(chat.files == urls.map { $0.standardizedFileURL.path })
        #expect(chat.attachFiles(urls + [root]) == [root.lastPathComponent])
        #expect(chat.files.count == 3)
        #expect(chat.files.map { ComposerAttachment($0).symbol } == ["photo", "film", "doc.text"])
        chat.files.removeAll()
        chat.isExternallyLocked = true
        _ = chat.attachFiles(urls)
        #expect(chat.files.isEmpty)
    }

    @Test(arguments: [true, false], [true, false])
    func attachmentOnlyPromptNegotiatesImageCapability(supportsImage: Bool, oversized: Bool) async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        [ "$#" -eq 1 ] && [ "$1" = "acp" ] || exit 64
        set -eu
        IFS= read -r line
        echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"promptCapabilities":{"image":\(supportsImage)}}}}'
        IFS= read -r line
        touch created
        echo '{"jsonrpc":"2.0","id":2,"result":{"sessionId":"files"}}'
        IFS= read -r line
        printf '%s\\n' "$line" > prompt.json
        echo '{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}'
        IFS= read -r line
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let store = WorkbenchStore(chats: [])
        store.addProject(root)
        store.newChat(in: root.lastPathComponent)
        let engine = RustCoreEngineClient(store: store, executable: executable)
        defer { engine.shutdown() }
        let chat = store.current
        let image = root.appendingPathComponent("截图.png")
        let video = root.appendingPathComponent("clip.mp4")
        let bytes = Data([137, 80, 78, 71, 13, 10, 26, 10])
        try bytes.write(to: image)
        let largeSize: UInt64 = 5 * 1024 * 1024 + 1
        if oversized {
            let handle = try FileHandle(forWritingTo: image)
            defer { try? handle.close() }
            try handle.truncate(atOffset: largeSize)
        }
        try Data([0, 1, 2]).write(to: video)
        #expect(chat.attachFiles([image, video]).isEmpty)
        let files = chat.files
        engine.send(chat)
        try #require(chat.running)
        let shouldSend = oversized || supportsImage
        if !shouldSend { chat.draft = "继续编辑" }
        for _ in 0..<300 {
            if !chat.running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!chat.running)
        if shouldSend {
            let data = try Data(contentsOf: root.appendingPathComponent("prompt.json"))
            let frame = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(frame["method"] as? String == "session/prompt")
            let params = try #require(frame["params"] as? [String: Any])
            let blocks = try #require(params["prompt"] as? [[String: Any]])
            try #require(blocks.count == 2)
            if oversized {
                #expect(blocks[0]["type"] as? String == "resource_link")
                #expect(blocks[0]["size"] as? UInt64 == largeSize)
                #expect(blocks[0]["mimeType"] as? String == "image/png")
                #expect(blocks[0]["data"] == nil)
                let uri = try #require(blocks[0]["uri"] as? String)
                #expect(URL(string: uri)?.path == files[0])
            } else {
                #expect(blocks[0]["type"] as? String == "image")
                #expect(blocks[0]["data"] as? String == bytes.base64EncodedString())
            }
            #expect(blocks[1]["type"] as? String == "resource_link")
            #expect(blocks[1]["mimeType"] as? String == "video/mp4")
            #expect(chat.title == "截图.png")
            #expect(chat.files.isEmpty)
            #expect(chat.blocks == [.prompt("", ["截图.png", "clip.mp4"], localPaths: files)])
        } else {
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("created").path))
            #expect(chat.files == files)
            #expect(chat.draft == "继续编辑")
            #expect(chat.blocks == [.note("当前 ACP 入口不支持图片，请移除图片后重试。")])
        }
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

@MainActor private final class FileDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { nil }
    let draggingSourceOperationMask: NSDragOperation = .copy
    let draggingLocation = NSPoint.zero
    let draggedImageLocation = NSPoint.zero
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    let draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
