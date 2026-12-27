@testable import PreviewApp
@testable import PreviewCore
import PreviewMarkdown
import PreviewPDF
import XCTest

@MainActor
final class MarkdownViewModeCommandTests: XCTestCase {
    func testCycleMarkdownViewModeForwardAndBackward() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Note.md")
        try Data("# Hello".utf8).write(to: noteURL)

        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "MDModeWS", rootPath: dir.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: ws.id)
        _ = coordinator

        session.openFile(noteURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        session.setMarkdownViewMode(.edit, for: tabID)

        // Forward (Cmd+Opt+Right): edit -> read only -> edit
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .readOnly)
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)

        // Backward (Cmd+Opt+Left): edit -> read only -> edit
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .readOnly)
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)
    }

    func testZoomChangesNoteTextSizeWithinTheReadableRange() throws {
        let saved = UserDefaults.standard.object(forKey: MarkdownStyle.sizeKey)
        defer { UserDefaults.standard.set(saved, forKey: MarkdownStyle.sizeKey) }
        UserDefaults.standard.removeObject(forKey: MarkdownStyle.sizeKey)

        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Zoom", rootPath: FileManager.default.temporaryDirectory.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: ws.id)
        session.tabs = [
            TabState(workspaceID: ws.id, filePath: "/tmp/Note.md", title: "Note.md", kind: .markdown, orderIndex: 0),
            TabState(workspaceID: ws.id, filePath: "/tmp/Data.json", title: "Data.json", kind: .json, orderIndex: 1)
        ]
        session.selectTab(session.tabs[0].id)

        XCTAssertTrue(session.canZoomActiveDocument)
        XCTAssertEqual(session.activeZoomPercent, 100)
        session.zoomActiveDocument(by: 0.25)
        XCTAssertEqual(session.activeZoomPercent, 113)
        for _ in 0..<10 { session.zoomActiveDocument(by: 0.25) }
        XCTAssertEqual(session.activeZoomPercent, 150)
        for _ in 0..<10 { session.zoomActiveDocument(by: -0.25) }
        XCTAssertEqual(session.activeZoomPercent, 75)
        session.zoomActiveDocument(by: nil, reset: true)
        XCTAssertEqual(session.activeZoomPercent, 100)

        session.selectTab(session.tabs[1].id)
        XCTAssertFalse(session.canZoomActiveDocument)
    }

    func testDarkPagesChangeOnlyTheActiveTab() throws {
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Dark", rootPath: FileManager.default.temporaryDirectory.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: ws.id)
        session.tabs = (0..<2).map {
            TabState(workspaceID: ws.id, filePath: "/tmp/dark-\($0).pdf", kind: .pdf, orderIndex: $0)
        }
        func isDark(_ index: Int, default appearance: PDFPageAppearance = .alwaysLight) -> Bool {
            session.usesDarkPDFPages(for: session.tabs[index], default: appearance, systemIsDark: false)
        }
        session.uiState.activeTabID = session.tabs[0].id
        session.setActivePDFDarkPages(true)
        XCTAssertTrue(isDark(0))
        XCTAssertFalse(isDark(1))

        // An untouched tab follows the Settings default; a chosen one keeps its choice.
        session.setActivePDFDarkPages(false)
        XCTAssertFalse(isDark(0, default: .alwaysDark))
        XCTAssertTrue(isDark(1, default: .alwaysDark))
        XCTAssertEqual(try store.fetchTabs(for: ws.id).map(\.pdfDarkPages), [false, nil])
    }

    func testDarkPagesRevisionMarksOnlyRealChangesAndToggleLeavesFileClean() throws {
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Wave", rootPath: FileManager.default.temporaryDirectory.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        defer { withExtendedLifetime(coordinator) {} }
        let session = coordinator.session(for: ws.id)
        session.tabs = [
            TabState(workspaceID: ws.id, filePath: "/tmp/wave.pdf", kind: .pdf, orderIndex: 0),
            TabState(workspaceID: ws.id, filePath: "/tmp/wave.md", kind: .markdown, orderIndex: 1)
        ]
        let pdf = session.tabs[0].id, note = session.tabs[1].id
        let wasDark = session.usesDarkPDFPages(for: session.tabs[0], default: .alwaysLight, systemIsDark: false)
        XCTAssertFalse(wasDark)

        session.uiState.activeTabID = note
        session.setActivePDFDarkPages(true)
        XCTAssertTrue(session.pdfDarkPagesRevisions.isEmpty)

        session.uiState.activeTabID = pdf
        session.setActivePDFDarkPages(false)   // Already light.
        XCTAssertNil(session.pdfDarkPagesRevisions[pdf])
        session.setActivePDFDarkPages(true)
        session.setActivePDFDarkPages(true)
        XCTAssertEqual(session.pdfDarkPagesRevisions[pdf], 1)
        session.setActivePDFDarkPages(false)
        XCTAssertEqual(session.pdfDarkPagesRevisions[pdf], 2)
        XCTAssertFalse(session.pdfDirtyTabs.contains(pdf))
        XCTAssertFalse(session.pdfUndoManagers[pdf]?.canUndo ?? false)

        session.closeTab(pdf)
        XCTAssertNil(session.pdfDarkPagesRevisions[pdf])
    }

    func testLinkedMentionRowsKeepIndexOrderAndUniqueIDs() {
        func mention(_ path: String, _ location: Int) -> BacklinkMention {
            BacklinkMention(
                sourceURL: URL(fileURLWithPath: path), sourceTitle: "Same", relativePath: path,
                lineNumber: 1, snippet: "", headingAnchor: nil, rangeLocation: location
            )
        }
        let rows = BacklinkRow.rows(for: [mention("/b/Same.md", 0), mention("/b/Same.md", 9), mention("/a/Same.md", 0)])
        XCTAssertEqual(rows.map(\.id), [
            "source:/b/Same.md", "mention:/b/Same.md:0", "mention:/b/Same.md:9",
            "source:/a/Same.md", "mention:/a/Same.md:0"
        ])
        XCTAssertTrue(BacklinkRow.rows(for: []).isEmpty)
    }

    func testMarkdownContentWidthPerFileOverridesGlobalDefaultAndPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteA = dir.appendingPathComponent("A.md")
        let noteB = dir.appendingPathComponent("B.md")
        try Data("# A".utf8).write(to: noteA)
        try Data("# B".utf8).write(to: noteB)

        let dbURL = dir.appendingPathComponent("prefs.sqlite")
        let wsID: UUID
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let ws = Workspace(name: "WidthWS", rootPath: dir.path)
            wsID = ws.id
            try store.saveWorkspace(ws)
            let coordinator = AppCoordinator(store: store)
            let session = coordinator.session(for: ws.id)

            session.openFile(noteA, inNewTab: true, allowOutsideWorkspacePrompt: false)
            let tabA = try XCTUnwrap(session.tabs.first(where: { $0.fileURL == noteA.standardizedFileURL })?.id)
            session.openFile(noteB, inNewTab: true, allowOutsideWorkspacePrompt: false)
            let tabB = try XCTUnwrap(session.tabs.first(where: { $0.fileURL == noteB.standardizedFileURL })?.id)

            XCTAssertEqual(session.markdownContentWidth(for: tabA), .readable)
            XCTAssertEqual(session.markdownContentWidth(for: tabB), .readable)

            session.selectTab(tabA)
            session.toggleActiveMarkdownContentWidth()
            XCTAssertEqual(session.markdownContentWidth(for: tabA), .fullWidth)
            XCTAssertEqual(session.markdownContentWidth(for: tabB), .readable)

            // Global default applies to files without an override, without clobbering A's override.
            coordinator.updateAppSettings { $0.defaultMarkdownContentWidth = .fullWidth }
            XCTAssertEqual(session.markdownContentWidth(for: tabB), .fullWidth)
            session.setMarkdownContentWidth(.readable, for: tabA)
            XCTAssertEqual(session.markdownContentWidth(for: tabA), .readable)
            XCTAssertEqual(session.markdownContentWidth(for: tabB), .fullWidth)
        }

        // Reopen store and verify settings and per-file override persisted across relaunch.
        let reopenedStore = try WorkspaceStore(databaseURL: dbURL)
        let reopenedCoordinator = AppCoordinator(store: reopenedStore)
        let reopenedSession = reopenedCoordinator.session(for: wsID)
        let reopenedTabA = try XCTUnwrap(reopenedSession.tabs.first(where: { $0.fileURL == noteA.standardizedFileURL })?.id)
        let reopenedTabB = try XCTUnwrap(reopenedSession.tabs.first(where: { $0.fileURL == noteB.standardizedFileURL })?.id)
        XCTAssertEqual(reopenedSession.markdownContentWidth(for: reopenedTabA), .readable)
        XCTAssertEqual(reopenedSession.markdownContentWidth(for: reopenedTabB), .fullWidth)
    }

    func testCmdPPrintActiveDocumentOpensPrintSheetOnlyForMarkdownAndPersistsWorkspaceOptions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let noteURL = dir.appendingPathComponent("Note.md")
        try Data("# Note".utf8).write(to: noteURL)
        let epubURL = dir.appendingPathComponent("Book.epub")
        try Data().write(to: epubURL)

        let dbURL = dir.appendingPathComponent("export-prefs.sqlite")
        let wsID: UUID
        do {
            let store = try WorkspaceStore(databaseURL: dbURL)
            let ws = Workspace(name: "ExportWS", rootPath: dir.path)
            wsID = ws.id
            try store.saveWorkspace(ws)
            let coordinator = AppCoordinator(store: store)
            let session = coordinator.session(for: ws.id)

            session.tabs = [
                TabState(workspaceID: ws.id, filePath: epubURL.path, title: "Book.epub", kind: .epub, orderIndex: 0),
                TabState(workspaceID: ws.id, filePath: noteURL.path, title: "Note.md", kind: .markdown, orderIndex: 1)
            ]
            session.selectTab(session.tabs[0].id)
            session.printActiveDocument()
            XCTAssertFalse(session.isMarkdownPrintSheetPresented)

            session.selectTab(session.tabs[1].id)
            session.printActiveDocument()
            XCTAssertTrue(session.isMarkdownPrintSheetPresented)

            var opts = session.loadMarkdownPDFExportOptions()
            opts.paperSize = .a4
            opts.showURLsAsFootnotes = true
            session.saveMarkdownPDFExportOptions(opts)
        }

        let reopenedStore = try WorkspaceStore(databaseURL: dbURL)
        let reopenedCoordinator = AppCoordinator(store: reopenedStore)
        let reopenedSession = reopenedCoordinator.session(for: wsID)
        let reloaded = reopenedSession.loadMarkdownPDFExportOptions()
        XCTAssertEqual(reloaded.paperSize, .a4)
        XCTAssertTrue(reloaded.showURLsAsFootnotes)
    }
}
