import CoreServices
import Foundation
import Darwin

/// A stream exists only while its inspector is presented and the application is active.
@MainActor final class WorkspaceFileWatcher {
    private final class Sink: Sendable {
        let root: String
        let receive: @Sendable (Set<String>) -> Void
        init(root: String, receive: @escaping @Sendable (Set<String>) -> Void) {
            self.root = root
            self.receive = receive
        }
    }

    private var stream: FSEventStreamRef?
    private var debounce: Task<Void, Never>?
    private var pending: Set<String> = []
    private var change: ((Set<String>?) -> Void)?
    private var generation = UUID()
    var running: Bool { stream != nil }

    @discardableResult
    func start(root: URL, change: @escaping (Set<String>?) -> Void) -> Bool {
        stop()
        let token = generation
        // FSEvents uses physical paths (/private/var), even when Foundation normalizes
        // the same directory to a shorter alias (/var).
        guard let physical = realpath(root.path, nil) else { return false }
        defer { free(physical) }
        let sink = Sink(root: String(cString: physical)) { [weak self] paths in
            Task { @MainActor in
                guard let self, self.generation == token, self.running else { return }
                self.schedule(paths)
            }
        }
        let created = Self.createStream(root: root, sink: sink)
        guard let created else { return false }
        FSEventStreamSetDispatchQueue(created, DispatchQueue(label: "dev.sololab.workspace.events", qos: .utility))
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        self.change = change
        stream = created
        return true
    }

    // CoreServices calls all three C callbacks on its own queue. Do not inherit MainActor
    // isolation from start(), including in the retain and release callbacks.
    nonisolated private static func createStream(root: URL, sink: Sink) -> FSEventStreamRef? {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                return UnsafeRawPointer(Unmanaged<Sink>.fromOpaque(pointer).retain().toOpaque())
            },
            release: { pointer in
                if let pointer { Unmanaged<Sink>.fromOpaque(pointer).release() }
            },
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        return withExtendedLifetime(sink) {
            FSEventStreamCreate(nil, { _, info, count, rawPaths, eventFlags, _ in
                guard let info else { return }
                let sink = Unmanaged<Sink>.fromOpaque(info).takeUnretainedValue()
                let paths = rawPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var folders = Set<String>()
                for index in 0..<count {
                    let flags = eventFlags[index]
                    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 {
                        folders.insert("*")
                        break
                    }
                    let path = String(cString: paths[index])
                    if path == sink.root {
                        folders.insert("*")
                        break
                    }
                    guard path.hasPrefix(sink.root + "/") else { continue }
                    let relative = String(path.dropFirst(sink.root.count + 1))
                    if let parent = WorkspaceFileWatcher.affectedDirectory(relative) { folders.insert(parent) }
                    if folders.count > 256 { folders = ["*"]; break }
                }
                if !folders.isEmpty { sink.receive(folders) }
            }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.08, flags)
        }
    }

    nonisolated static func affectedDirectory(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard name != ".DS_Store", !path.hasPrefix(".git/objects/"), !path.hasPrefix(".git/logs/"),
              path != ".git/objects", path != ".git/logs", path != ".git/index.lock" else { return nil }
        if name == ".gitignore" || path == ".git" || path.hasPrefix(".git/") { return "*" }
        return (path as NSString).deletingLastPathComponent
    }

    private func schedule(_ folders: Set<String>) {
        pending.formUnion(folders)
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self, self.running else { return }
            let paths = pending
            pending.removeAll()
            change?(paths.contains("*") ? nil : paths)
        }
    }

    func stop() {
        generation = UUID()
        debounce?.cancel()
        debounce = nil
        pending.removeAll()
        change = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    isolated deinit { stop() }
}
