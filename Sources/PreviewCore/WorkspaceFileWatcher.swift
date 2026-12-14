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
        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let clientCallBackInfo else { return }
            let box = Unmanaged<WeakBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            MainActor.assumeIsolated {
                box.watcher?.handleStreamEvent()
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
