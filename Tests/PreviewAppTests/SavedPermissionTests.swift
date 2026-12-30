import Foundation
@testable import PreviewApp
import XCTest

/// Saved folder and file permissions are restored at every launch, before the first window.
@MainActor
final class SavedPermissionTests: XCTestCase {
    private let key = "PreviewPlusPlus.SecurityBookmarks"
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "saved-permissions-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "SavedPermissionTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func save(_ names: String...) throws -> [URL] {
        var saved: [String: Data] = [:]
        let urls = names.map { folder.appending(path: $0) }
        for url in urls {
            try Data("x".utf8).write(to: url)
            saved[url.path] = try url.bookmarkData(options: [.withSecurityScope])
        }
        defaults.set(saved, forKey: key)
        return urls
    }

    private var active: Set<String> {
        Set(LocationPermissionPrompter.shared.activeScopedURLs.map { $0.resolvingSymlinksInPath().path })
    }

    func testLaunchDoesNotWaitAndFilesThatAreGoneArePassedOver() async throws {
        let files = try save("here.pdf", "gone.pdf")
        try FileManager.default.removeItem(at: files[1])
        let restore = LocationPermissionPrompter.shared.restoreSavedBookmarks(defaults: defaults)
        XCTAssertFalse(active.contains(files[0].path), "Launch goes on before anything is restored")
        await restore.value
        XCTAssertTrue(active.contains(files[0].path))
        XCTAssertFalse(active.contains(files[1].path))
        XCTAssertEqual(defaults.dictionary(forKey: key)?.count, 2, "Its disk may only be unplugged")
    }

    func testAPermissionNeededEarlyIsRestoredOnTheSpot() async throws {
        let files = try save("early.pdf", "other.pdf")
        let prompter = LocationPermissionPrompter.shared
        let restore = prompter.restoreSavedBookmarks(defaults: defaults)
        XCTAssertTrue(prompter.restorePendingBookmarks(covering: files[0]))
        XCTAssertTrue(active.contains(files[0].path))
        XCTAssertFalse(prompter.restorePendingBookmarks(covering: folder.appending(path: "early.pdf-2")), "Only a similar name")
        await restore.value
        XCTAssertTrue(active.contains(files[1].path))
        XCTAssertFalse(prompter.restorePendingBookmarks(covering: files[1]), "Nothing is left once all are restored")
    }

    func testAPermissionThatFollowedAMovedFileIsKept() async throws {
        let file = try save("old name.pdf")[0]
        let moved = folder.appending(path: "new name.pdf")
        try FileManager.default.moveItem(at: file, to: moved)
        // As an earlier launch left it: still under the old path, with the new place inside.
        defaults.set([file.path: try moved.bookmarkData(options: [.withSecurityScope])], forKey: key)
        await LocationPermissionPrompter.shared.restoreSavedBookmarks(defaults: defaults).value
        XCTAssertTrue(active.contains(moved.path))
    }
}
