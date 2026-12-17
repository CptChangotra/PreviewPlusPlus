@testable import PreviewApp
@testable import PreviewCore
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

        // Forward (Cmd+Opt+Right): edit -> split -> preview -> edit
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .split)
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .preview)
        session.cycleMarkdownViewMode(by: 1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)

        // Backward (Cmd+Opt+Left): edit -> preview -> split -> edit
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .preview)
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .split)
        session.cycleMarkdownViewMode(by: -1)
        XCTAssertEqual(session.markdownViewMode(for: tabID), .edit)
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

    func testCmdPPrintActiveDocumentOpensExportSheetOnlyForMarkdownAndPersistsWorkspaceOptions() throws {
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
            XCTAssertFalse(session.isMarkdownPDFExportSheetPresented)

            session.selectTab(session.tabs[1].id)
            session.printActiveDocument()
            XCTAssertTrue(session.isMarkdownPDFExportSheetPresented)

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
