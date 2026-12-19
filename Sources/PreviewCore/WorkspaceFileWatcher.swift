import CoreServices
import Foundation

/// Watches a workspace root directory via macOS FSEvents and coalesces external filesystem changes.
@MainActor
public final class WorkspaceFileWatcher {
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private var watchedPath: String?
    private var suppressUntil: Date = .distantPast
    nonisolated(unsafe) private var pendingDebounceTask: Task<Void, Never>?
    private let onChange: @MainActor () -> Void

    public init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    deinit {
        pendingDebounceTask?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    private final class WeakBox: @unchecked Sendable {
        weak var watcher: WorkspaceFileWatcher?
        init(_ watcher: WorkspaceFileWatcher) { self.watcher = watcher }
    }

    public func watch(directoryURL: URL?) {
        let nextPath = directoryURL?.standardizedFileURL.path
        if watchedPath == nextPath { return }
        stop()
        watchedPath = nextPath
        guard let nextPath else { return }

        let box = WeakBox(self)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                _ = Unmanaged<WeakBox>.fromOpaque(ptr).retain()
                return ptr
            },
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<WeakBox>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, clientCallBackInfo, count, eventPaths, eventFlags, _ in
            guard let clientCallBackInfo else { return }
            let box = Unmanaged<WeakBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            // With UseCFTypes, FSEvents owns this array until the callback returns.
            let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String]
            let flags = UnsafeBufferPointer(start: eventFlags, count: count)
            let requiresRescan = flags.contains { ($0 & UInt32(kFSEventStreamEventFlagMustScanSubDirs)) != 0 }
            MainActor.assumeIsolated {
                guard let watcher = box.watcher else { return }
                if !requiresRescan, let paths, let root = watcher.watchedPath,
                   !paths.isEmpty, paths.count == count,
                   paths.allSatisfy({ WorkspaceFileWatcher.isMetadataEvent(path: $0, root: root) }) { return }
                watcher.handleStreamEvent()
            }
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagFileEvents
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [nextPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        ) else {
            return
        }
        stream = created
        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        FSEventStreamStart(created)
    }

    public func stop() {
        pendingDebounceTask?.cancel()
        pendingDebounceTask = nil
        watchedPath = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    /// Suppresses watcher callbacks briefly during in-app file operations to prevent double-refresh flicker.
    public func suppressNotifications(for duration: TimeInterval = 0.5) {
        let candidate = Date().addingTimeInterval(duration)
        if candidate > suppressUntil {
            suppressUntil = candidate
        }
    }

    /// Only skip metadata the sidebar and link index both exclude. A mixed event batch
    /// or an unfamiliar path still reconciles normally, including atomic replacements.
    static func isMetadataEvent(path: String, root: String) -> Bool {
        let prefix = root == "/" ? "/" : root + "/"
        // Foundation shortens /private/var and /private/tmp. FSEvents sends physical paths.
        let relative: Substring
        if path.hasPrefix(prefix) {
            relative = path.dropFirst(prefix.count)
        } else if (prefix.hasPrefix("/var/") || prefix.hasPrefix("/tmp/")), path.hasPrefix("/private" + prefix) {
            relative = path.dropFirst("/private".count + prefix.count)
        } else {
            return false
        }
        return relative == ".DS_Store" || relative.hasSuffix("/.DS_Store")
            || relative.split(separator: "/").contains(".git")
    }

    private func handleStreamEvent() {
        guard Date() >= suppressUntil else { return }
        pendingDebounceTask?.cancel()
        pendingDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled else { return }
            guard Date() >= self.suppressUntil else { return }
            self.onChange()
        }
    }
}
