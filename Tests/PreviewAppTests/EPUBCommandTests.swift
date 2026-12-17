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

    @MainActor
    func testEPUBSharesPDFLayoutModesZoomAndPersistence() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("epub-layout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storeURL = tempRoot.appendingPathComponent("store.sqlite")
        let epubURL = tempRoot.appendingPathComponent("Novel.epub")
        try Data("placeholder".utf8).write(to: epubURL)

        let store = try WorkspaceStore(databaseURL: storeURL)
        let coordinator = AppCoordinator(store: store)
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let tab = TabState(workspaceID: workspace.id, filePath: epubURL.path)
        session.tabs = [tab]
        session.epubDocuments[tab.id] = EPUBDocument(
            sourceURL: epubURL,
            title: "Novel",
            author: nil,
            rootDirectoryURL: tempRoot,
            chapters: [EPUBChapter(id: "c1", title: "Chapter 1", fileURL: epubURL)]
        )
        session.selectTab(tab.id)

        XCTAssertTrue(session.canZoomActiveDocument)
        XCTAssertEqual(session.epubDisplayMode(for: tab), session.defaultPDFDisplayMode)

        // Cycling layout modes matches PDF display mode order
        session.setPDFDisplayMode(.singlePage)
        XCTAssertEqual(session.tabs[0].pdfLayout, .singlePage)
        session.cyclePDFDisplayMode(by: 1)
        XCTAssertEqual(session.tabs[0].pdfLayout, .singlePageContinuous)
        session.cyclePDFDisplayMode(by: 1)
        XCTAssertEqual(session.tabs[0].pdfLayout, .twoUp)
        session.cyclePDFDisplayMode(by: 1)
        XCTAssertEqual(session.tabs[0].pdfLayout, .twoUpContinuous)
        session.cyclePDFDisplayMode(by: -1)
        XCTAssertEqual(session.tabs[0].pdfLayout, .twoUp)

        // Zoom in / out / clamp / reset / fit width / fit height
        session.zoomActiveDocument(by: nil, reset: true)
        XCTAssertEqual(session.tabs[0].zoomMode, .custom)
        XCTAssertEqual(session.tabs[0].zoomScale, 1.0, accuracy: 0.001)

        session.zoomActiveDocument(by: 0.25)
        XCTAssertEqual(session.tabs[0].zoomScale, 1.25, accuracy: 0.001)

        session.zoomActiveDocument(by: -10.0)
        XCTAssertEqual(session.tabs[0].zoomScale, 0.5, accuracy: 0.001)

        session.zoomActiveDocument(by: 10.0)
        XCTAssertEqual(session.tabs[0].zoomScale, 3.0, accuracy: 0.001)

        session.zoomToFitWidth()
        XCTAssertEqual(session.tabs[0].zoomMode, .fitWidth)

        session.zoomToFitHeight()
        XCTAssertEqual(session.tabs[0].zoomMode, .fitPage)

        // Verify persisted round-trip in SQLite for non-temporary workspace
        let wsStore = try WorkspaceStore(databaseURL: storeURL)
        var persistedTab = TabState(workspaceID: workspace.id, filePath: epubURL.path)
        persistedTab.pdfLayout = .twoUp
        try wsStore.saveTabs([persistedTab], for: workspace.id)
        try wsStore.updateTabPosition(tabID: persistedTab.id, pdfPageIndex: 0, scrollOffsetY: 0, zoomScale: 1.5, zoomMode: .fitWidth)
        let fetched = try wsStore.fetchTabs(for: workspace.id)
        XCTAssertEqual(fetched.first?.pdfLayout, .twoUp)
        XCTAssertEqual(fetched.first?.zoomScale ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(fetched.first?.zoomMode, .fitWidth)
    }

    @MainActor
    func testRefreshFileTreeOmitsDeletedExternalAndGroupFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tree-filter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingURL = dir.appendingPathComponent("Exists.md")
        let deletedURL = dir.appendingPathComponent("Deleted.md")
        try Data("# Exists".utf8).write(to: existingURL)
        try Data("# Deleted".utf8).write(to: deletedURL)

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        session.externalFilePaths = [existingURL.path, deletedURL.path]

        try FileManager.default.removeItem(at: deletedURL)
        session.refreshFileTree()

        let paths = Set(session.fileTree.map(\.url.path))
        XCTAssertTrue(paths.contains(existingURL.standardizedFileURL.path))
        XCTAssertFalse(paths.contains(deletedURL.standardizedFileURL.path))

        // Group mode also filters out files that no longer exist on disk
        let group = WorkspaceGroup(name: "Study", workspaceID: workspace.id, filePaths: [existingURL.path, deletedURL.path])
        session.activeGroup = group
        session.refreshFileTree()

        let groupPaths = Set(session.fileTree.map(\.url.path))
        XCTAssertEqual(groupPaths, [existingURL.standardizedFileURL.path])
    }

    @MainActor
    func testEPUBModeZoomCFIAndAppearanceRestoreAcrossRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-restore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let epubURL = dir.appendingPathComponent("Story.epub")
        try Data("placeholder".utf8).write(to: epubURL)
        let dbURL = dir.appendingPathComponent("restore.sqlite")
        let wsID: UUID

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let coordinator = AppCoordinator(store: store)
            let ws = try XCTUnwrap(coordinator.workspaces.first)
            wsID = ws.id
            let session = coordinator.session(for: wsID)
            let tab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "Story.epub", kind: .epub)
            session.tabs = [tab]
            session.selectTab(tab.id)

            session.setPDFDisplayMode(.twoUp)
            session.zoomActiveDocument(by: 0.35)
            session.updateEPUBPosition(chapterIndex: 2, cfi: "epubcfi(/4!3/1:8)", for: tab.id)

            var customAppearance = session.epubAppearance(for: tab.id)
            customAppearance.selectTheme(.paper)
            customAppearance.fontFamily = .newYork
            customAppearance.fontSizePoints = 20
            customAppearance.justified = true
            customAppearance.showCoverAlone = false
            session.setEPUBAppearance(customAppearance, for: tab.id)
        }

        let reopenedStore = try WorkspaceStore(databaseURL: dbURL)
        let reopenedCoordinator = AppCoordinator(store: reopenedStore)
        let reopenedSession = reopenedCoordinator.session(for: wsID)
        XCTAssertEqual(reopenedSession.epubGlobalAppearance.theme, .paper)

        let freshTab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "Story.epub", kind: .epub)
        reopenedSession.tabs = [freshTab]
        reopenedSession.restoreEPUBBookStateIfNeeded(for: freshTab.id)

        XCTAssertEqual(reopenedSession.epubDisplayMode(for: reopenedSession.tabs[0]), .twoUp)
        XCTAssertEqual(reopenedSession.tabs[0].zoomScale, 1.35, accuracy: 0.001)
        XCTAssertEqual(reopenedSession.epubChapterIndices[freshTab.id], 2)
        XCTAssertEqual(reopenedSession.epubBookStates[freshTab.id]?.cfi, "epubcfi(/4!3/1:8)")
        XCTAssertEqual(reopenedSession.epubInitialCFI(for: freshTab.id), "epubcfi(/4!3/1:8)")
        let restoredAppearance = reopenedSession.epubAppearance(for: freshTab.id)
        XCTAssertEqual(restoredAppearance.theme, .paper)
        XCTAssertEqual(restoredAppearance.fontFamily, .newYork)
        XCTAssertEqual(restoredAppearance.fontSizePoints, 20)
        XCTAssertTrue(restoredAppearance.justified)
        XCTAssertFalse(restoredAppearance.showCoverAlone)
    }
}
