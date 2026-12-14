import Foundation
@testable import PreviewCore
import XCTest

@MainActor
final class WorkspaceFileWatcherTests: XCTestCase {
    func testWatchWriteAndImmediateDeallocationDoesNotCrash() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("WatcherTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var watcher: WorkspaceFileWatcher? = WorkspaceFileWatcher {}
        watcher?.watch(directoryURL: dir)
        try "change".write(to: dir.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)

        watcher?.stop()
        watcher = nil
        try await Task.sleep(for: .milliseconds(350))
    }
}
