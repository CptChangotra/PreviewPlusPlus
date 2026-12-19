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

extension WorkspaceFileWatcherTests {
    func testOnlyKnownMetadataInsideWatchedFolderCanBeSkipped() {
        let root = "/tmp/Class"
        XCTAssertTrue(WorkspaceFileWatcher.isMetadataEvent(path: "/private/tmp/Class/.git/index", root: root))
        XCTAssertFalse(WorkspaceFileWatcher.isMetadataEvent(path: "/private/tmp/Class/Note.md", root: root))
        for path in [".DS_Store", "Notes/.DS_Store", ".git/index", "sub/.git/refs/main"] {
            XCTAssertTrue(WorkspaceFileWatcher.isMetadataEvent(path: root + "/" + path, root: root))
        }
        for path in [root, root + "/.git.md", root + "/.notes/file.png", root + "/Notes.md",
                     root + "/.tmp", "/tmp/Class2/.git/index"] {
            XCTAssertFalse(WorkspaceFileWatcher.isMetadataEvent(path: path, root: root))
        }
    }
}
