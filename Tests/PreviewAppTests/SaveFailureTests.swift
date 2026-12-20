import Foundation
import PreviewCore
import PreviewEPUB
@testable import PreviewApp
import XCTest

/// A failed save has to reach the user, never disappear.
@MainActor
final class SaveFailureTests: XCTestCase {
    private func makeSession() throws -> (AppCoordinator, WorkspaceSessionController, TabState) {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        coordinator.focusedSession = session
        let tab = TabState(workspaceID: workspace.id, filePath: "/tmp/Novel.epub")
        session.tabs = [tab]
        return (coordinator, session, tab)
    }

    private func highlight(in tab: TabState) -> EPUBAnnotation {
        EPUBAnnotation(
            id: UUID(), filePath: tab.filePath, chapterIndex: 0, startCFI: "a", endCFI: "b", quotedText: "text",
            kind: .highlight, color: .yellow, noteText: nil, createdAt: Date(), updatedAt: Date()
        )
    }

    func testLibraryThatCannotOpenIsReported() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-library-\(UUID().uuidString).sqlite")
        let original = Data(String(repeating: "this is not a database ", count: 100).utf8)
        try original.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let coordinator = AppCoordinator(
            usesPersistentAppServices: false, foreignFileCache: nil, openStore: { try WorkspaceStore(databaseURL: file) }
        )

        XCTAssertNotNil(coordinator.libraryError)
        XCTAssertEqual(coordinator.workspaces.count, 1, "Files can still be opened")
        let alert = try XCTUnwrap(coordinator.libraryUnavailableAlert())
        XCTAssertEqual(alert.buttons.map(\.title), ["Quit", "Continue Without Library"])
        XCTAssertEqual(try Data(contentsOf: file), original, "The unreadable library must be left as it is")
    }

    func testHealthyLibraryShowsNoAlert() throws {
        let (coordinator, _, _) = try makeSession()
        XCTAssertNil(coordinator.libraryError)
        XCTAssertNil(coordinator.libraryUnavailableAlert())
        XCTAssertTrue(coordinator.confirmContinuingWithoutLibrary())
    }

    func testEPUBAnnotationSavesQuietlyWhenItWorks() throws {
        let (coordinator, session, tab) = try makeSession()
        session.addEPUBAnnotation(highlight(in: tab), for: tab.id)
        XCTAssertNil(session.statusMessage)
        XCTAssertEqual(try coordinator.store.fetchEPUBAnnotations(forFilePath: tab.filePath).count, 1)
    }

    func testFailedEPUBAnnotationChangesWarn() throws {
        let (coordinator, session, tab) = try makeSession()
        let annotation = highlight(in: tab)
        try coordinator.store.db.execute("DROP TABLE epub_annotations;")

        session.addEPUBAnnotation(annotation, for: tab.id)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not save your highlight."))
        XCTAssertEqual(session.epubAnnotationsByTab[tab.id]?.count, 1, "It stays on the page")

        session.statusMessage = nil
        var edited = annotation
        edited.noteText = "note"
        session.updateEPUBAnnotation(edited, for: tab.id)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not save your highlight."))

        session.statusMessage = nil
        session.deleteEPUBAnnotation(edited, for: tab.id)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not delete your highlight."))
    }

    func testFailedEPUBAnnotationLoadWarnsAndCanRetry() throws {
        let (coordinator, session, tab) = try makeSession()
        try coordinator.store.saveEPUBAnnotation(highlight(in: tab))
        try coordinator.store.db.execute("ALTER TABLE epub_annotations RENAME TO hidden;")
        session.loadEPUBAnnotationsIfNeeded(for: tab.id)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not load the notes and highlights"))

        try coordinator.store.db.execute("ALTER TABLE hidden RENAME TO epub_annotations;")
        session.loadEPUBAnnotationsIfNeeded(for: tab.id)
        XCTAssertEqual(session.epubAnnotationsByTab[tab.id]?.count, 1)
    }

    func testFailedSettingsGroupAndSignatureSavesWarn() throws {
        let (coordinator, session, _) = try makeSession()
        let group = coordinator.createGroup(name: "Maths", workspaceID: nil, color: .sage)
        XCTAssertNil(coordinator.saveNewSignature(name: "Saved", pngData: Data([1])))
        let saved = try XCTUnwrap(coordinator.savedSignatures.first)
        XCTAssertNil(session.statusMessage)

        // Every write fails from here on, as on a full or read-only disk.
        try coordinator.store.db.execute("PRAGMA query_only = ON;")

        coordinator.updateAppSettings { $0.defaultShowLeftSidebar.toggle() }
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not save your settings."))

        session.addFile(URL(fileURLWithPath: "/tmp/a.md"), toGroup: group)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not save group"), "Must not claim it was added")

        XCTAssertNotNil(coordinator.saveNewSignature(name: "Unsaved", pngData: Data([2])))
        XCTAssertEqual(coordinator.savedSignatures.first?.name, "Unsaved", "A drawn signature stays usable")

        coordinator.deleteSignature(saved)
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Could not delete signature"))
        XCTAssertTrue(coordinator.savedSignatures.contains { $0.id == saved.id })
    }
}
