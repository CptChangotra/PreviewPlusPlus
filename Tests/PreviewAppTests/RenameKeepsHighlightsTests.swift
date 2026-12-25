import Foundation
import PreviewCore
@testable import PreviewApp
import XCTest

/// Renaming from the sidebar must not lose highlights, even when the book is open while it happens.
@MainActor
final class RenameKeepsHighlightsTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-highlights-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Books"), withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = coordinator.createWorkspace(name: "Reading", color: .ocean, rootURL: folder)
        session = coordinator.session(for: workspace.id)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        session = nil
        coordinator = nil
    }

    private func openFile(_ name: String) throws -> TabState {
        let file = folder.appendingPathComponent("Books").appendingPathComponent(name)
        try Data("placeholder".utf8).write(to: file)
        let tab = TabState(workspaceID: session.workspace.id, filePath: file.path)
        session.tabs = [tab]
        return tab
    }

    private func addHighlight(to tab: TabState) -> EPUBAnnotation {
        let annotation = EPUBAnnotation(
            filePath: tab.filePath, chapterIndex: 0, startCFI: "a", endCFI: "b", quotedText: "text", kind: .highlight
        )
        session.addEPUBAnnotation(annotation, for: tab.id)
        return annotation
    }

    private func saved(at url: URL) throws -> [EPUBAnnotation] {
        try coordinator.store.fetchEPUBAnnotations(forFilePath: url.path)
    }

    func testEditUndoAndRedoAfterRenameStayWithTheRenamedBook() throws {
        let tab = try openFile("Old.epub")
        let annotation = addHighlight(to: tab)
        let renamed = try session.renameSidebarItem(at: tab.fileURL, to: "New.epub").get()
        XCTAssertEqual(try saved(at: renamed).count, 1)

        var edited = annotation
        edited.noteText = "after the rename"
        session.updateEPUBAnnotation(edited, for: tab.id)
        XCTAssertEqual(try saved(at: renamed).first?.noteText, "after the rename")

        let undoManager = session.undoManager(for: tab.id)
        undoManager.undo()
        XCTAssertEqual(try saved(at: renamed).count, 1)
        XCTAssertNil(try saved(at: renamed).first?.noteText)

        undoManager.redo()
        XCTAssertEqual(try saved(at: renamed).first?.noteText, "after the rename")
        XCTAssertEqual(try saved(at: tab.fileURL).count, 0, "Nothing goes back to the old name")
    }

    func testUndoingADeleteAfterFolderRenameRestoresToTheNewPath() throws {
        let tab = try openFile("Book.epub")
        let annotation = addHighlight(to: tab)
        session.deleteEPUBAnnotation(annotation, for: tab.id)

        let shelf = try session.renameSidebarItem(at: folder.appendingPathComponent("Books"), to: "Shelf").get()
        session.undoManager(for: tab.id).undo()

        XCTAssertEqual(try saved(at: shelf.appendingPathComponent("Book.epub")).map(\.id), [annotation.id])
        XCTAssertEqual(try saved(at: tab.fileURL).count, 0)
    }

    func testNoteWidthFollowsFileAndFolderRenames() throws {
        let tab = try openFile("Note.md")
        session.setMarkdownContentWidth(.fullWidth, for: tab.id)
        XCTAssertNotEqual(coordinator.appSettings.defaultMarkdownContentWidth, .fullWidth)

        _ = try session.renameSidebarItem(at: tab.fileURL, to: "Renamed.md").get()
        XCTAssertEqual(session.markdownContentWidth(for: tab.id), .fullWidth)

        _ = try session.renameSidebarItem(at: folder.appendingPathComponent("Books"), to: "Shelf").get()
        XCTAssertEqual(session.markdownContentWidth(for: tab.id), .fullWidth)
    }

    func testRecentBooksListShowsTheNewPath() throws {
        let tab = try openFile("Old.epub")
        try coordinator.store.saveEPUBBookState(EPUBBookState(chapterIndex: 3), forFilePath: tab.filePath)
        coordinator.refreshRecentWelcomeLists()

        let renamed = try session.renameSidebarItem(at: tab.fileURL, to: "New.epub").get()

        XCTAssertEqual(coordinator.recentEPUBBooks.map(\.filePath), [renamed.path])
    }
}
