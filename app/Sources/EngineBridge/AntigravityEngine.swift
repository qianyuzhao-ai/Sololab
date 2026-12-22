import Foundation

@MainActor
final class AntigravityEngine: CoreEngineClient {
    private let executable: URL?
    private var sessions: [UUID: AntigravitySession] = [:]
    private weak var store: WorkbenchStore?

    init(store: WorkbenchStore, executable: URL? = ACPProcess.executable()) {
        self.store = store
        self.executable = executable
        store.onRemoveChat = { [weak self] id in
            self?.sessions.removeValue(forKey: id)?.close()
        }
    }

    func send(_ chat: Conversation) {
        let text = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.running, !chat.waiting, chat.agent == .agy else { return }
        guard let executable else {
            chat.blocks.append(.note("未找到 Antigravity CLI。请安装 agy，运行 agy login 后重启 Sololab。"))
            return
        }
        do {
            let prompt = try Self.prompt(text, files: chat.files)
            if sessions[chat.id] == nil {
                let directory: URL
                if let name = chat.project {
                    guard let project = store?.workspaceProjects.first(where: { $0.name == name }) else {
                        chat.blocks.append(.note("找不到项目目录，请重新选择。"))
                        return
                    }
                    directory = URL(fileURLWithPath: (project.path as NSString).expandingTildeInPath)
                } else {
                    directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("Sololab", isDirectory: true)
                        .appendingPathComponent(chat.id.uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                }
                let session = AntigravitySession(chat: chat)
                try session.start(executable: executable, directory: directory)
                let id = chat.id
                session.onClose = { [weak self] in self?.sessions[id] = nil }
                sessions[id] = session
            }
            if !chat.blocks.contains(where: { if case .prompt = $0 { true } else { false } }) {
                chat.title = String(text.prefix(32))
            }
            chat.blocks.append(.prompt(text, chat.files.map { URL(fileURLWithPath: $0).lastPathComponent }))
            chat.draft = ""
            chat.files = []
            chat.running = true
            sessions[chat.id]?.submit(prompt)
        } catch {
            chat.blocks.append(.note("无法发送：\(error.localizedDescription)"))
        }
    }

    private static func prompt(_ text: String, files: [String]) throws -> [[String: Any]] {
        var blocks: [[String: Any]] = [["type": "text", "text": text]]
        var remaining = 256 * 1024
        for path in files {
            let url = URL(fileURLWithPath: path)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: remaining + 1) ?? Data()
            guard data.count <= remaining, let content = String(data: data, encoding: .utf8),
                  !content.contains("\0") else {
                throw NSError(domain: "Sololab", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "请选择总计不超过 256 KB 的 UTF-8 文本附件。"
                ])
            }
            remaining -= data.count
            blocks.append(["type": "resource", "resource": [
                "uri": url.absoluteString, "mimeType": "text/plain", "text": content
            ]])
        }
        return blocks
    }

    func stop(_ chat: Conversation) { sessions[chat.id]?.cancel() }

    func answer(_ choice: String, in chat: Conversation) { sessions[chat.id]?.answer(choice) }

    func shutdown() {
        for session in Array(sessions.values) { session.close() }
    }
}
