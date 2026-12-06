import Foundation
import PreviewCore
import PreviewEPUB
@testable import PreviewApp
import XCTest

final class EPUBCommandTests: XCTestCase {
    @MainActor
    func testChapterCommandUsesActiveBookAndStopsAtBothEnds() throws {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let directory = FileManager.default.temporaryDirectory
        let tabs = ["First.epub", "Second.epub"].map {
            TabState(workspaceID: workspace.id, filePath: directory.appendingPathComponent($0).path)
        }
        session.tabs = tabs
        for tab in tabs {
            session.epubDocuments[tab.id] = EPUBDocument(
                sourceURL: tab.fileURL, title: tab.title, author: nil, rootDirectoryURL: directory,
                chapters: (0..<2).map { EPUBChapter(id: "\($0)", title: "Chapter \($0 + 1)", fileURL: tab.fileURL) }
            )
        }

        session.selectTab(tabs[0].id)
        session.stepEPUBChapter(by: -1)
        XCTAssertEqual(session.epubChapterIndices[tabs[0].id], 0)
        session.stepEPUBChapter(by: 1)
        session.stepEPUBChapter(by: 1)
        XCTAssertEqual(session.epubChapterIndices[tabs[0].id], 1)
        XCTAssertNil(session.epubChapterIndices[tabs[1].id])

        session.selectTab(tabs[1].id)
        session.stepEPUBChapter(by: -1)
        XCTAssertEqual(session.epubChapterIndices[tabs[1].id], 0)
        XCTAssertEqual(session.epubChapterIndices[tabs[0].id], 1)
    }
}
