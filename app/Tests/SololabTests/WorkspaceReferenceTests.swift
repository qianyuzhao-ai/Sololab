import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import Sololab

struct InspectorFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ name: String, _ text: String = "test") throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
}

struct WorkspaceReferenceTests {
    @Test func literalPathsCannotEscapeOrLaunchPackages() throws {
        let workspace = try InspectorFixture()
        let outside = try InspectorFixture()
        defer { workspace.remove(); outside.remove() }
        let root = workspace.root
        let name = "src/a ?# file.swift:12"
        try workspace.file(name)
        let link = try #require(WorkspaceFileLink.resolveFile(name, root: root.path, lines: 4...12))
        #expect(link.relativePath == name)
        #expect(link.copyableReference == name + ":4-12")
        #expect(WorkspaceFileLink.canonicalWorkspaceRoot("/") == nil)
        #expect(WorkspaceFileLink.resolveFile("../other", root: root.path) == nil)
        #expect(WorkspaceFileLink.resolveFile("/etc/hosts", root: root.path) == nil)
        for path in ["Unsafe.app/Contents/binary", "launch.COMMAND", "install.pkg", ".git/config", "unsafe.workflow/data"] {
            try workspace.file(path)
            #expect(WorkspaceFileLink.resolveFile(path, root: root.path) == nil)
        }
        let external = try outside.file("other.swift")
        let manager = FileManager.default
        try manager.createSymbolicLink(at: root.appendingPathComponent("out"), withDestinationURL: outside.root)
        try manager.createSymbolicLink(at: root.appendingPathComponent("out.swift"), withDestinationURL: external)
        #expect(WorkspaceFileLink.resolveDirectory("out", root: root) == nil)
        #expect(WorkspaceFileLink.resolveFile("out.swift", root: root.path) == nil)
        #expect(WorkspaceFileLink.resolveFile("out/other.swift", root: root.path) == nil)
        for editor in WorkspaceFileLink.LineEditor.allCases {
            let destination = try #require(link.lineURL(for: editor))
            #expect(destination.scheme == editor.scheme)
            if editor == .xcode {
                let items = URLComponents(url: destination, resolvingAgainstBaseURL: false)?.queryItems
                #expect(items?.first(where: { $0.name == "line" })?.value == "4")
            } else {
                #expect(destination.path == link.canonicalPath + ":4:1")
            }
        }
    }

    @MainActor @Test func bindingPathCitationSelectionMediaAndExplicitAttachments() throws {
        _ = NSApplication.shared
        let workspace = try InspectorFixture()
        defer { workspace.remove() }
        let root = workspace.root.path
        let source = try workspace.file("src/demo.swift", String(repeating: "x", count: 1_048_577))
        let pdf = try workspace.file("demo.pdf", "%PDF")
        let chat = Conversation("引用", .pi, project: nil)
        let store = WorkbenchStore(chats: [chat], projects: [])
        store.bindWorkspace(workspace.root, to: chat)
        #expect(store.resolvedWorkspacePath(for: chat) == root)
        #expect(store.current === chat)
        chat.draft = "看看"
        #expect(WorkspaceReference.insert("src/demo.swift", root: root, into: chat))
        #expect(chat.draft == "看看 src/demo.swift")
        #expect(chat.files.isEmpty)
        let editor = NSTextView()
        editor.string = chat.draft
        editor.setSelectedRange(NSRange(location: 3, length: 14))
        ComposerInsertionCenter.shared.register(textView: editor, for: chat.id)
        defer { ComposerInsertionCenter.shared.unregister(textView: editor) }
        #expect(WorkspaceReference.insert("src/demo.swift", root: root, into: chat, lines: 42...68))
        #expect(chat.draft == "看看 src/demo.swift:42-68")
        #expect(editor.string == chat.draft)
        #expect(WorkspaceReference.insert("demo.pdf", root: root, into: chat))
        #expect(WorkspaceReference.insert("src/demo.swift", root: root, into: chat, attach: true))
        #expect(chat.files == [pdf.path, source.path])
        chat.isExternallyLocked = true
        #expect(!WorkspaceReference.insert("src/demo.swift", root: root, into: chat))
        #expect(!WorkspaceReference.insert("demo.pdf", root: root, into: chat, attach: true))
        #expect(!WorkspaceReference.insert("../demo.pdf", root: root, into: chat))
    }

    @Test func boundedTextBinaryAndUntrackedPreviews() throws {
        let workspace = try InspectorFixture()
        defer { workspace.remove() }
        let root = workspace.root.path
        try workspace.file("text.swift", "one\ntwo\n")
        try workspace.file("binary", "not\u{0}text")
        try workspace.file("large.txt", String(repeating: "x", count: WorkspaceFileLoader.textLimit + 1))
        for name in ["large.txt", "binary"] {
            guard case let .metadata(info) = WorkspaceFileLoader.read(path: name, root: root, asAddition: true) else {
                Issue.record("应仅返回元信息")
                return
            }
            #expect(info.size > 0)
            #expect(info.modified != nil)
        }
        guard case let .source(lines) = WorkspaceFileLoader.read(path: "text.swift", root: root),
              case let .diff(sections) = WorkspaceFileLoader.read(path: "text.swift", root: root, asAddition: true) else {
            Issue.record("未生成文本和未跟踪文件预览")
            return
        }
        #expect(lines == ["one", "two"])
        #expect(sections.first?.lines.map(\.kind) == [.added, .added])
    }
}

extension WorkspaceReferenceTests {
    @MainActor @Test func imagesKeepOriginalDimensionsAndDragAsComposerFileURLs() async throws {
        let fixture = try InspectorFixture()
        let external = try InspectorFixture()
        defer { fixture.remove(); external.remove() }
        let url = fixture.root.appendingPathComponent("像素 预览.png")
        let space = CGColorSpaceCreateDeviceGray()
        let context = try #require(CGContext(data: nil, width: 2400, height: 1200, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let pixels = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, nil)
        try #require(CGImageDestinationFinalize(destination))
        guard case let .image(thumbnail, width, height, info) = WorkspaceFileLoader.read(
            path: url.lastPathComponent, root: fixture.root.path
        ) else {
            Issue.record("未生成图片缩略图")
            return
        }
        #expect(width == 2400 && height == 1200)
        #expect(thumbnail.width <= 1720 && thumbnail.height * 2 == thumbnail.width)
        #expect(info.size == (try Data(contentsOf: url)).count)
        #expect(info.modified != nil)
        let chat = Conversation("附件", .codex)
        #expect(WorkspaceReference.insert(url.lastPathComponent, root: fixture.root.path, into: chat))
        #expect(chat.files == [url.path])
        #expect(chat.draft.isEmpty)
        let source = try fixture.file("src/带 空格.swift")
        let provider = WorkspaceReference.dragProvider("src/带 空格.swift", root: fixture.root.path, chat: chat)
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        let transferred: DroppedFile = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadTransferable(type: DroppedFile.self) { continuation.resume(with: $0) }
        }
        #expect(transferred.url.path == source.path)
        #expect(chat.attachFiles([transferred.url]).isEmpty)
        #expect(chat.files == [url.path, source.path])
        try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("unsafe"),
                                                   withDestinationURL: external.file("outside"))
        let unsafe = WorkspaceReference.dragProvider("unsafe", root: fixture.root.path, chat: chat)
        #expect(unsafe.registeredTypeIdentifiers.isEmpty)
        chat.isExternallyLocked = true
        let locked = WorkspaceReference.dragProvider("src/带 空格.swift", root: fixture.root.path, chat: chat)
        #expect(locked.registeredTypeIdentifiers.isEmpty)
    }
}
