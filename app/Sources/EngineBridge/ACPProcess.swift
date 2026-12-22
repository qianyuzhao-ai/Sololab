import Foundation

/// One newline-delimited JSON-RPC connection per conversation.
@MainActor
final class ACPProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "Sololab.ACP.write")
    private var reader: Task<Void, Never>?
    var onLine: ((String) -> Void)?
    var onFailure: ((String) -> Void)?

    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in paths + [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] where directory.hasPrefix("/") {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("agy")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    func start(executable: URL, directory: URL) throws {
        process.executableURL = executable
        process.arguments = ["acp"]
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let stream = output.fileHandleForReading
        reader = Task.detached { [weak self] in
            do {
                for try await line in stream.bytes.lines {
                    guard !Task.isCancelled else { return }
                    await self?.receive(line)
                }
            } catch {
                guard !Task.isCancelled else { return }
            }
            await self?.disconnected()
        }
    }

    private func receive(_ line: String) { onLine?(line) }

    private func disconnected() {
        onFailure?("Antigravity 连接已断开。请在终端检查 agy acp 和 agy login。")
    }

    func write(_ data: Data) {
        let handle = input.fileHandleForWriting
        writer.async { [weak self] in
            do {
                try handle.write(contentsOf: data)
            } catch {
                Task { @MainActor in self?.disconnected() }
            }
        }
    }

    func close() {
        onFailure = nil
        onLine = nil
        reader?.cancel()
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
        if process.isRunning { process.terminate() }
    }

    deinit {
        reader?.cancel()
        if process.isRunning { process.terminate() }
    }
}
