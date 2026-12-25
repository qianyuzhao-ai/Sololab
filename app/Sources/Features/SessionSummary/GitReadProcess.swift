import Darwin
import Foundation

/// One short-lived read, never a shell. Drain stdout while Git is running (large status
/// results exceed the pipe buffer). Cancellation can race both process launch and timeout.
final class GitReadProcess: @unchecked Sendable {
    enum Request: Sendable {
        case status
        case numstat(against: Base)
        case patch(against: Base, paths: [String])
        case ignored([String])

        enum Base: Sendable {
            case head, index, working
            var arguments: [String] {
                switch self {
                case .head: ["HEAD"]
                case .index: ["--cached"]
                case .working: []
                }
            }
        }

        var arguments: [String] {
            let diff = ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-relative", "--find-renames"]
            switch self {
            case .status:
                return ["status", "--porcelain=v2", "--branch", "--untracked-files=all", "-z", "--", "."]
            case let .numstat(base):
                return diff + ["--numstat", "-z"] + base.arguments + ["--", "."]
            case let .patch(base, paths):
                return diff + ["--patch", "--unified=3"] + base.arguments + ["--"] + paths
            case .ignored:
                return ["check-ignore", "-z", "--stdin"]
            }
        }
    }

    enum Failure: Error { case timeout, unavailable, oversized }
    struct Output {
        let text: String
        let status: Int32
    }

    private let process = Process()
    private let lock = NSLock()
    private var stopped: (any Error)?
    private var finished = false

    static func run(_ request: Request, directory: String, timeout: TimeInterval = 1.5) async throws -> Output {
        let command = GitReadProcess()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try command.execute(request, directory: directory, timeout: timeout) })
                }
            }
        } onCancel: {
            command.stop(CancellationError())
        }
    }

    private func stop(_ error: any Error) {
        lock.withLock {
            guard !finished, stopped == nil else { return }
            let running = process.isRunning
            if case Failure.timeout = error, !running { return }
            stopped = error
            if running { process.terminate() }
        }
    }

    /// Foundation Pipe descriptors have no close-on-exec flag by default. A concurrent
    /// long-lived ACP process must not keep Git's stdin or stdout open after our copy closes.
    /// Process duplicates the requested descriptors onto standard input/output for Git.
    static func isolatedPipe() throws -> Pipe {
        let pipe = Pipe()
        for end in [pipe.fileHandleForWriting, pipe.fileHandleForReading] {
            guard fcntl(end.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.unavailable }
        }
        return pipe
    }

    private func writeInput(_ data: Data, to writer: FileHandle) {
        defer { try? writer.close() }
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            stop(Failure.unavailable)
            return
        }
        do { try writer.write(contentsOf: data) }
        catch { stop(Failure.unavailable) }
    }

    private func execute(_ request: Request, directory: String, timeout: TimeInterval) throws -> Output {
        let output = try Self.isolatedPipe()
        let input: Pipe?
        if case .ignored = request { input = try Self.isolatedPipe() } else { input = nil }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "--no-pager", "-c", "core.fsmonitor=false",
                             "-c", "core.untrackedCache=false", "-c", "submodule.recurse=false",
                             "-C", directory] + request.arguments
        // Do not inherit GIT_DIR, index overrides, credentials, command hooks or external diff helpers.
        var environment = [
            "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LC_ALL": "C",
            "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1",
            "GIT_ALLOW_PROTOCOL": ""
        ]
        if case .patch = request { environment["GIT_LITERAL_PATHSPECS"] = "1" }
        process.environment = environment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        if let input { process.standardInput = input }
        else { process.standardInput = FileHandle.nullDevice }

        try lock.withLock {
            if let stopped { throw stopped }
            try process.run()
        }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { [weak self] in self?.stop(Failure.timeout) }
        timer.resume()
        defer {
            timer.cancel()
            lock.withLock { finished = true }
        }
        if case let .ignored(paths) = request, let input {
            let writer = input.fileHandleForWriting
            let bytes = Data((paths.joined(separator: "\0") + "\0").utf8)
            // A small write fits atomically in an empty pipe. Deliver its EOF immediately,
            // even when other jobs are saturating the utility queue. For larger requests
            // drain stdout concurrently so that neither pipe can block the other.
            if bytes.count <= Int(PIPE_BUF) {
                writeInput(bytes, to: writer)
            } else {
                DispatchQueue.global(qos: .utility).async { self.writeInput(bytes, to: writer) }
            }
        }

        var data = Data()
        let reader = output.fileHandleForReading
        do {
            while let chunk = try reader.read(upToCount: 64 * 1024), !chunk.isEmpty {
                guard data.count + chunk.count <= 32 * 1024 * 1024 else {
                    stop(Failure.oversized)
                    break
                }
                data.append(chunk)
            }
        } catch { stop(error) }
        process.waitUntilExit()
        if let stopped = lock.withLock({ stopped }) { throw stopped }
        guard let text = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
        return Output(text: text, status: process.terminationStatus)
    }
}
