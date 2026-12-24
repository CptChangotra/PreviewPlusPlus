import Foundation
import PreviewCore
import PreviewEPUB
import PreviewPDF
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
    func testEPUBZoomAndPersistence() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("epub-zoom-\(UUID().uuidString)")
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

        // Zoom in / out / clamp / reset
        session.zoomActiveDocument(by: nil, reset: true)
        XCTAssertEqual(session.tabs[0].zoomMode, .custom)
        XCTAssertEqual(session.tabs[0].zoomScale, 1.0, accuracy: 0.001)

        session.zoomActiveDocument(by: 0.25)
        XCTAssertEqual(session.tabs[0].zoomScale, 1.25, accuracy: 0.001)

        session.zoomActiveDocument(by: -10.0)
        XCTAssertEqual(session.tabs[0].zoomScale, 0.5, accuracy: 0.001)

        session.zoomActiveDocument(by: 10.0)
        XCTAssertEqual(session.tabs[0].zoomScale, 3.0, accuracy: 0.001)

        // Verify persisted round-trip in SQLite for non-temporary workspace
        let wsStore = try WorkspaceStore(databaseURL: storeURL)
        let persistedTab = TabState(workspaceID: workspace.id, filePath: epubURL.path)
        try wsStore.saveTabs([persistedTab], for: workspace.id)
        try wsStore.updateTabPosition(tabID: persistedTab.id, pdfPageIndex: 0, scrollOffsetY: 0, zoomScale: 1.5, zoomMode: .custom)
        let fetched = try wsStore.fetchTabs(for: workspace.id)
        XCTAssertEqual(fetched.first?.zoomScale ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(fetched.first?.zoomMode, .custom)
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

    @MainActor
    func testEPUBChapterSwitchWithoutCFIClearsPreviousChapterCFI() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-cfi-clear-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let epubURL = dir.appendingPathComponent("Book.epub")
        try Data("placeholder".utf8).write(to: epubURL)
        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let ws = try XCTUnwrap(coordinator.workspaces.first)
        let session = coordinator.session(for: ws.id)
        let tab = TabState(workspaceID: ws.id, filePath: epubURL.path, title: "Book.epub", kind: .epub)
        session.tabs = [tab]
        session.epubDocuments[tab.id] = EPUBDocument(
            sourceURL: epubURL,
            title: "Book",
            author: nil,
            rootDirectoryURL: dir,
            chapters: (0..<3).map { EPUBChapter(id: "c\($0)", title: "Chapter \($0 + 1)", fileURL: epubURL) }
        )
        session.selectTab(tab.id)

        session.updateEPUBPosition(chapterIndex: 0, cfi: "epubcfi(/4!2:0)", for: tab.id)
        XCTAssertEqual(session.epubInitialCFI(for: tab.id), "epubcfi(/4!2:0)")

        // Jumping chapter via command or chapter change clears stale chapter-0 CFI
        session.stepEPUBChapter(by: 1)
        XCTAssertEqual(session.epubChapterIndices[tab.id], 1)
        XCTAssertNil(session.epubInitialCFI(for: tab.id))

        session.updateEPUBPosition(chapterIndex: 1, cfi: "epubcfi(/4!5:1)", for: tab.id)
        XCTAssertEqual(session.epubInitialCFI(for: tab.id), "epubcfi(/4!5:1)")

        session.updateEPUBPosition(chapterIndex: 2, cfi: nil, for: tab.id)
        XCTAssertNil(session.epubInitialCFI(for: tab.id))
        XCTAssertNil(session.epubBookStates[tab.id]?.cfi)

        // Back returns to the place in the chapter it goes to, not the one in the chapter it leaves
        session.stepEPUBChapter(by: -1)
        session.updateEPUBPosition(chapterIndex: 1, cfi: "epubcfi(/4!9:0)", for: tab.id)
        session.stepEPUBChapter(by: 1)
        XCTAssertEqual(session.epubChapterIndices[tab.id], 2)
        session.updateEPUBPosition(chapterIndex: 2, cfi: "epubcfi(/4!3:0)", for: tab.id)
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(session.epubChapterIndices[tab.id], 1)
        XCTAssertEqual(session.epubInitialCFI(for: tab.id), "epubcfi(/4!9:0)")
    }

    @MainActor
    func testEPUBAnnotationToolsColorCycleUndoRedoAndRelaunchPersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-ann-cmd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("ann.sqlite")
        let epubURL = dir.appendingPathComponent("NotesBook.epub")
        try Data("placeholder".utf8).write(to: epubURL)
        let wsID: UUID

        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let coordinator = AppCoordinator(store: store)
            let ws = try XCTUnwrap(coordinator.workspaces.first)
            wsID = ws.id
            let session = coordinator.session(for: wsID)
            let tab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "NotesBook.epub", kind: .epub)
            session.tabs = [tab]
            session.epubDocuments[tab.id] = EPUBDocument(
                sourceURL: epubURL, title: "NotesBook", author: nil, rootDirectoryURL: dir,
                chapters: (0..<2).map { EPUBChapter(id: "c\($0)", title: "Ch \($0 + 1)", fileURL: epubURL) }
            )
            session.selectTab(tab.id)

            // Arm Highlight, cycle color, apply selection request, Esc disarms.
            session.triggerAnnotationTool(.highlight)
            XCTAssertEqual(session.activeEPUBAnnotationTool, .highlight)
            XCTAssertTrue(session.cycleActiveAnnotationColor(by: 1))
            XCTAssertEqual(session.activeEPUBAnnotationColor, .green)

            session.epubSelectionStates[tab.id] = true
            session.triggerAnnotationTool(.underline)
            XCTAssertEqual(session.epubApplyAnnotationRequest?.kind, .underline)

            session.disarmAllTools()
            XCTAssertNil(session.activeEPUBAnnotationTool)

            // Create, update, delete with Undo/Redo
            let ann = EPUBAnnotation(
                filePath: epubURL.path,
                chapterIndex: 1,
                startCFI: "epubcfi(/4!2:0)",
                endCFI: "epubcfi(/4!2:6)",
                quotedText: "Sample",
                kind: .note,
                color: .blue,
                noteText: "First draft"
            )
            session.addEPUBAnnotation(ann, for: tab.id)
            XCTAssertEqual(session.activeEPUBAnnotations().count, 1)
            XCTAssertTrue(session.canUndoActiveDocument)

            var updated = ann
            updated.noteText = "Revised note"
            session.updateEPUBAnnotation(updated, for: tab.id)
            XCTAssertEqual(session.activeEPUBAnnotations().first?.noteText, "Revised note")

            session.undoActiveDocument()
            XCTAssertEqual(session.activeEPUBAnnotations().first?.noteText, "First draft")
            session.redoActiveDocument()
            XCTAssertEqual(session.activeEPUBAnnotations().first?.noteText, "Revised note")

            session.jumpToEPUBAnnotation(updated, openEditor: true)
            XCTAssertEqual(session.epubChapterIndices[tab.id], 1)
            XCTAssertEqual(session.epubRevealAnnotationRequest?.annotationID, ann.id)
            XCTAssertEqual(session.epubRevealAnnotationRequest?.openEditor, true)
        }

        // Verify relaunch restores EPUB annotations from SQLite
        let reopenedStore = try WorkspaceStore(databaseURL: dbURL)
        let reopenedCoordinator = AppCoordinator(store: reopenedStore)
        let reopenedSession = reopenedCoordinator.session(for: wsID)
        let reopenedTab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "NotesBook.epub", kind: .epub)
        reopenedSession.tabs = [reopenedTab]
        reopenedSession.selectTab(reopenedTab.id)
        reopenedSession.restoreEPUBBookStateIfNeeded(for: reopenedTab.id)

        XCTAssertEqual(reopenedSession.activeEPUBAnnotations().count, 1)
        XCTAssertEqual(reopenedSession.activeEPUBAnnotations().first?.noteText, "Revised note")
    }

    @MainActor
    func testEPUBScrollLevelPersistenceAndWelcomeRecentsTablesAcrossRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-scroll-welcome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("welcome.sqlite")
        let epubURL = dir.appendingPathComponent("AlgebraBook.epub")
        let pdfURL = dir.appendingPathComponent("Notes.pdf")
        let mdURL = dir.appendingPathComponent("Scratch.md")
        try Data("epub".utf8).write(to: epubURL)
        try Data("%PDF".utf8).write(to: pdfURL)
        try Data("# Hello".utf8).write(to: mdURL)

        let wsID: UUID
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let coordinator = AppCoordinator(store: store)
            let ws = try XCTUnwrap(coordinator.workspaces.first)
            wsID = ws.id

            let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator, isTemporaryWindow: true)
            session.openFile(pdfURL, inNewTab: false, allowOutsideWorkspacePrompt: false)
            session.openFile(mdURL, inNewTab: true, allowOutsideWorkspacePrompt: false)

            let epubTab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "AlgebraBook.epub", kind: .epub)
            session.tabs.append(epubTab)
            let epubDoc = EPUBDocument(
                sourceURL: epubURL, title: "Abstract Algebra", author: nil, rootDirectoryURL: dir,
                chapters: (0..<3).map { EPUBChapter(id: "c\($0)", title: "Ch \($0 + 1)", fileURL: epubURL) }
            )
            session.epubDocuments[epubTab.id] = epubDoc
            session.selectTab(epubTab.id)
            session.recordEPUBBookOpened(epubDoc, for: epubTab.id)
            session.updateEPUBPosition(
                chapterIndex: 2,
                cfi: "epubcfi(/4!4:0)",
                scrollOffsetY: 512.5,
                scrollRatio: 0.62,
                for: epubTab.id
            )
            session.closeTab(epubTab.id)
        }

        let reopenedStore = try WorkspaceStore(databaseURL: dbURL)
        let reopenedCoordinator = AppCoordinator(store: reopenedStore)
        // Recent files excludes EPUB books so Recent files and Books remain strictly disjoint.
        XCTAssertEqual(reopenedCoordinator.recentIndependentFiles.map(\.title), ["Scratch.md", "Notes.pdf"])
        XCTAssertFalse(reopenedCoordinator.recentIndependentFiles.contains(where: { $0.kind == .epub }))
        XCTAssertEqual(reopenedCoordinator.recentEPUBBooks.count, 1)
        XCTAssertEqual(reopenedCoordinator.recentEPUBBooks.first?.title, "Abstract Algebra")
        XCTAssertEqual(reopenedCoordinator.recentEPUBBooks.first?.chapterIndex, 2)
        XCTAssertEqual(reopenedCoordinator.recentEPUBBooks.first?.scrollRatio ?? 0, 0.62, accuracy: 0.001)

        // Clicking / reopening the book restores chapter + pixel scroll offset + ratio
        let reopenedSession = reopenedCoordinator.session(for: wsID)
        let restoredTab = TabState(workspaceID: wsID, filePath: epubURL.path, title: "AlgebraBook.epub", kind: .epub)
        reopenedSession.tabs = [restoredTab]
        reopenedSession.restoreEPUBBookStateIfNeeded(for: restoredTab.id)
        XCTAssertEqual(reopenedSession.epubChapterIndices[restoredTab.id], 2)
        XCTAssertEqual(reopenedSession.epubInitialScrollY(for: restoredTab.id) ?? 0, 512.5, accuracy: 0.1)
        XCTAssertEqual(reopenedSession.epubInitialScrollRatio(for: restoredTab.id) ?? 0, 0.62, accuracy: 0.001)

        // Removing items updates coordinator lists and persists across reopen
        let fileItem = try XCTUnwrap(reopenedCoordinator.recentIndependentFiles.first)
        reopenedCoordinator.removeRecentIndependentFile(fileItem)
        XCTAssertFalse(reopenedCoordinator.recentIndependentFiles.contains(where: { $0.filePath == fileItem.filePath }))

        let bookItem = try XCTUnwrap(reopenedCoordinator.recentEPUBBooks.first)
        reopenedCoordinator.removeRecentEPUBBook(bookItem)
        XCTAssertTrue(reopenedCoordinator.recentEPUBBooks.isEmpty)

        let afterRemovalCoordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: dbURL))
        XCTAssertFalse(afterRemovalCoordinator.recentIndependentFiles.contains(where: { $0.filePath == fileItem.filePath }))
        XCTAssertTrue(afterRemovalCoordinator.recentEPUBBooks.isEmpty)
    }

    @MainActor
    func testMissingRecentsRemainStoredUntilSelectedThenAreRemovedAndReported() throws {
        let store = try WorkspaceStore(inMemory: true)
        let missingFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-recent-\(UUID().uuidString).md")
        let missingBookURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-book-\(UUID().uuidString).epub")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingFileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingBookURL.path))

        try store.recordRecentIndependentFile(at: missingFileURL, kind: .markdown)
        try store.saveEPUBBookState(
            EPUBBookState(bookTitle: "Missing Book", lastOpenedAt: Date()),
            forFilePath: missingBookURL.path
        )

        let coordinator = AppCoordinator(store: store)
        XCTAssertEqual(coordinator.recentIndependentFiles.map(\.filePath), [missingFileURL.path])
        XCTAssertEqual(coordinator.recentEPUBBooks.map(\.filePath), [missingBookURL.path])

        coordinator.refreshRecentWelcomeLists()
        XCTAssertEqual(coordinator.recentIndependentFiles.map(\.filePath), [missingFileURL.path])
        XCTAssertEqual(coordinator.recentEPUBBooks.map(\.filePath), [missingBookURL.path])

        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let recentFile = try XCTUnwrap(coordinator.recentIndependentFiles.first)
        session.openRecentIndependentFile(recentFile)
        XCTAssertTrue(coordinator.recentIndependentFiles.isEmpty)
        XCTAssertTrue(session.statusMessage?.contains("removed from Recent Files") == true)

        let recentBook = try XCTUnwrap(coordinator.recentEPUBBooks.first)
        session.chooseStartupBook(recentBook)
        XCTAssertTrue(coordinator.recentEPUBBooks.isEmpty)
        XCTAssertTrue(session.statusMessage?.contains("removed from Books") == true)
    }

    @MainActor
    func test_startupCountdownPressingB_switchesToBooksResetsTimerAndOpensMostRecentBookOnTimeout() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epub-startup-b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("test.sqlite")
        let epubURL = dir.appendingPathComponent("Meditations.epub")
        try Data("epub".utf8).write(to: epubURL)

        let store = try WorkspaceStore(databaseURL: dbURL)
        let coordinator = AppCoordinator(store: store)
        let ws = try XCTUnwrap(coordinator.workspaces.first)

        // Seed a recent EPUB book first
        let seedSession = WorkspaceSessionController(workspace: ws, coordinator: coordinator, isTemporaryWindow: true)
        let seedTab = TabState(workspaceID: ws.id, filePath: epubURL.path, title: "Meditations.epub", kind: .epub)
        seedSession.tabs = [seedTab]
        let bookDoc = EPUBDocument(
            sourceURL: epubURL, title: "Meditations", author: nil, rootDirectoryURL: dir,
            chapters: [EPUBChapter(id: "c0", title: "Book I", fileURL: epubURL)]
        )
        seedSession.epubDocuments[seedTab.id] = bookDoc
        seedSession.selectTab(seedTab.id)
        seedSession.recordEPUBBookOpened(bookDoc, for: seedTab.id)

        // Inside a persisted workspace window, welcome Recent files & Books tables must not appear;
        // in independent windows (temporary / stay-independent) they do appear.
        let workspaceSession = WorkspaceSessionController(workspace: ws, coordinator: coordinator, isTemporaryWindow: false)
        XCTAssertFalse(workspaceSession.isIndependentWelcomeContext)
        let independentSession = WorkspaceSessionController(workspace: ws, coordinator: coordinator, isTemporaryWindow: true)
        XCTAssertTrue(independentSession.isIndependentWelcomeContext)

        // Start entry countdown on an empty non-temporary session
        let startupSession = WorkspaceSessionController(workspace: ws, coordinator: coordinator, isTemporaryWindow: false)
        startupSession.startWorkspaceAutoOpenCountdown(seconds: 2)
        XCTAssertTrue(startupSession.isWorkspaceAutoOpenActive)
        XCTAssertFalse(startupSession.isWorkspaceAutoOpenBooksMode)
        XCTAssertEqual(startupSession.workspaceAutoOpenSecondsRemaining, 2)
        let initialStart = try XCTUnwrap(startupSession.workspaceAutoOpenStartedAt)

        // Press 'B': switches to Books and resets the timer to 5 seconds
        XCTAssertTrue(startupSession.toggleStartupBooksMode())
        XCTAssertTrue(startupSession.isWorkspaceAutoOpenActive)
        XCTAssertTrue(startupSession.isWorkspaceAutoOpenBooksMode)
        XCTAssertEqual(startupSession.workspaceAutoOpenDuration, 5.0, accuracy: 0.01)
        XCTAssertEqual(startupSession.workspaceAutoOpenSecondsRemaining, 5)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(startupSession.workspaceAutoOpenStartedAt), initialStart)

        // Pressing 'B' again toggles back to Workspaces and resets to 5s; press 'B' once more back to Books
        XCTAssertTrue(startupSession.toggleStartupBooksMode())
        XCTAssertFalse(startupSession.isWorkspaceAutoOpenBooksMode)
        XCTAssertTrue(startupSession.toggleStartupBooksMode())
        XCTAssertTrue(startupSession.isWorkspaceAutoOpenBooksMode)

        // Expiring the timer in Books mode opens the most recent book independently
        startupSession.completeWorkspaceAutoOpenTimeout()
        XCTAssertFalse(startupSession.isWorkspaceAutoOpenActive)
        XCTAssertFalse(startupSession.isWorkspaceAutoOpenBooksMode)
        XCTAssertTrue(startupSession.isTemporaryWindow)
        XCTAssertEqual(startupSession.tabs.first?.filePath, epubURL.path)
    }

    /// Cmd+F in a book did nothing: the find bar was never offered for EPUB.
    @MainActor
    func testFindInEPUBSearchesWholeBookFromCurrentChapterAndStepsAcrossChapters() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("epub-find-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let bodies = ["<p>A fox, and a fox.</p>", "<p>Nothing.</p>", "<p>The last fox.</p>"]
        let chapters = try bodies.enumerated().map { index, body in
            let url = root.appendingPathComponent("c\(index).xhtml")
            try Data(#"<html xmlns="http://www.w3.org/1999/xhtml"><body>\#(body)</body></html>"#.utf8).write(to: url)
            return EPUBChapter(id: "c\(index)", title: "Chapter \(index + 1)", fileURL: url)
        }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let tab = TabState(workspaceID: workspace.id, filePath: root.appendingPathComponent("Book.epub").path)
        session.tabs = [tab]
        session.epubDocuments[tab.id] = EPUBDocument(
            sourceURL: tab.fileURL, title: "Book", author: nil, rootDirectoryURL: root, chapters: chapters
        )
        session.selectTab(tab.id)
        session.setEPUBChapter(1, for: tab.id)

        XCTAssertTrue(DocumentKind.epub.supportsDocumentFind)
        session.openFind()
        XCTAssertTrue(session.isFindPresented)
        XCTAssertNil(session.epubFindScan(for: tab, focused: true), "nothing to search before a query")

        session.findQuery = "fox"
        let scan = try XCTUnwrap(session.epubFindScan(for: tab, focused: true))
        XCTAssertNil(session.epubFindScan(for: tab, focused: false), "only the focused pane searches")
        await session.findInEPUB(scan)
        XCTAssertEqual(session.findMatchCount, 3)
        XCTAssertEqual(session.findMatchIndex, 2, "starts from the chapter being read, not the start of the book")
        XCTAssertEqual(session.epubChapterIndices[tab.id], 2)
        XCTAssertEqual(session.epubSearchReveals[tab.id], EPUBTextRevealRequest(text: "fox", occurrence: 0))

        session.findNext()
        session.revealEPUBFindMatch(in: tab.id)
        XCTAssertEqual(session.findMatchIndex, 0, "wraps around to the start")
        XCTAssertEqual(session.epubChapterIndices[tab.id], 0)
        XCTAssertEqual(session.epubSearchReveals[tab.id], EPUBTextRevealRequest(text: "fox", occurrence: 0))
        session.findNext()
        session.revealEPUBFindMatch(in: tab.id)
        XCTAssertEqual(session.epubSearchReveals[tab.id], EPUBTextRevealRequest(text: "fox", occurrence: 1))
        session.findPrevious()
        session.findPrevious()
        session.revealEPUBFindMatch(in: tab.id)
        XCTAssertEqual(session.epubChapterIndices[tab.id], 2)

        // A new query resets the index before its search is done: the old matches must not move the reader.
        session.findQuery = "nothing"
        session.revealEPUBFindMatch(in: tab.id)
        XCTAssertEqual(session.epubChapterIndices[tab.id], 2)
        await session.findInEPUB(try XCTUnwrap(session.epubFindScan(for: tab, focused: true)))
        XCTAssertEqual(session.findMatchCount, 1)
        XCTAssertEqual(session.epubChapterIndices[tab.id], 1)

        session.closeFind()
        XCTAssertNil(session.epubFindResult)
        XCTAssertNil(session.epubFindScan(for: tab, focused: true))
    }

    /// The reader selects its reveal again on every chapter load, so turning the page must drop it.
    @MainActor
    func testChangingChapterDropsStaleSearchReveal() throws {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        let directory = FileManager.default.temporaryDirectory
        let tab = TabState(workspaceID: workspace.id, filePath: directory.appendingPathComponent("Book.epub").path)
        session.tabs = [tab]
        session.epubDocuments[tab.id] = EPUBDocument(
            sourceURL: tab.fileURL, title: "Book", author: nil, rootDirectoryURL: directory,
            chapters: (0..<3).map { EPUBChapter(id: "\($0)", title: "Chapter \($0 + 1)", fileURL: tab.fileURL) }
        )
        session.selectTab(tab.id)
        let request = EPUBTextRevealRequest(text: "fox")
        session.setEPUBChapter(1, for: tab.id)
        session.epubSearchReveals[tab.id] = request

        session.setEPUBChapter(1, for: tab.id)
        XCTAssertEqual(session.epubSearchReveals[tab.id], request, "staying on the chapter keeps the match")
        session.stepEPUBChapter(by: 1)
        XCTAssertNil(session.epubSearchReveals[tab.id])
    }
}
