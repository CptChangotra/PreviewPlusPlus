import Foundation
import PreviewCore
import PreviewPDF
import PDFKit
@testable import PreviewApp
import XCTest

final class DocumentPersistenceTests: XCTestCase {
    @MainActor
    func testFailedSaveAndCloseRetainsBothFormats() throws {
        for kind in [DocumentKind.markdown, .pdf] {
            try withSession { session, folder in
                let url = folder.appendingPathComponent(kind == .markdown ? "test.md" : "test.pdf")
                if kind == .markdown {
                    try Data("original".utf8).write(to: url)
                } else {
                    try makePDF(at: url, with: session.coordinator.pdfEngine)
                }
                session.openFile(url)
                let tab = try XCTUnwrap(session.activeTab)
                if kind == .markdown {
                    session.updateMarkdownText("unsaved", for: tab.id)
                } else {
                    session.addStickyNote(text: "unsaved", at: CGPoint(x: 70, y: 120), onPageAt: 0)
                }
                try FileManager.default.removeItem(at: url)

                session.requestCloseTab(tab.id)
                XCTAssertEqual(session.tabPendingUnsavedClose?.id, tab.id)
                session.confirmSaveAndClosePendingTab()

                XCTAssertEqual(session.activeTab?.id, tab.id)
                XCTAssertTrue(session.hasDirtyDocuments)
                XCTAssertTrue(session.documentConflicts.contains(tab.id), session.statusMessage ?? "missing status")
                XCTAssertNotNil(session.documentSaveErrors[tab.id])
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @MainActor
    func testMarkdownRejectsExternalOverwriteAndKeepsExactBytesAfterReopen() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("note ä.md")
            try Data("original\r\n".utf8).write(to: url)
            session.openFile(url)
            let first = try XCTUnwrap(session.activeTab)
            let edited = "edited 📝\r\n"
            session.updateMarkdownText(edited, for: first.id)
            session.saveActiveDocument()
            XCTAssertFalse(session.hasDirtyDocuments, session.statusMessage ?? "missing status")
            XCTAssertEqual(try Data(contentsOf: url), Data(edited.utf8))
            session.closeTab(first.id)
            session.openFile(url)
            let reopened = try XCTUnwrap(session.activeTab)
            XCTAssertEqual(session.markdownTexts[reopened.id], edited)

            let external = Data("external editor".utf8)
            try external.write(to: url, options: .atomic)
            session.updateMarkdownText("second edit", for: reopened.id)
            session.saveActiveDocument()
            XCTAssertEqual(try Data(contentsOf: url), external)
            XCTAssertEqual(session.markdownTexts[reopened.id], "second edit")
            XCTAssertTrue(session.hasDirtyDocuments)
            XCTAssertTrue(session.documentConflicts.contains(reopened.id))
        }
    }

    @MainActor
    func testConcurrentPDFSessionsCannotOverwriteSavedAnnotations() throws {
        try withSession { first, folder in
            let url = folder.appendingPathComponent("shared.pdf")
            try makePDF(at: url, with: first.coordinator.pdfEngine)
            let second = WorkspaceSessionController(workspace: first.workspace, coordinator: first.coordinator, isTemporaryWindow: true)
            first.openFile(url)
            second.openFile(url)
            second.addStickyNote(text: "other window", at: CGPoint(x: 85, y: 130), onPageAt: 0)
            second.saveActiveDocument()
            XCTAssertFalse(second.hasDirtyDocuments, second.statusMessage ?? "missing status")
            let saved = try Data(contentsOf: url)

            let tab = try XCTUnwrap(first.activeTab)
            first.addStickyNote(text: "first window", at: CGPoint(x: 120, y: 130), onPageAt: 0)
            first.saveActiveDocument()
            XCTAssertTrue(first.hasDirtyDocuments)
            XCTAssertTrue(first.documentConflicts.contains(tab.id))
            XCTAssertEqual(try Data(contentsOf: url), saved)
            let reopened = try first.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.type == "Text" }.compactMap(\.contents), ["other window"])
        }
    }

    @MainActor
    func testUnreadableFilesCannotBecomeEditableEmptyBuffers() throws {
        try withSession { session, folder in
            let fixtures: [(String, [UInt8])] = [
                ("binary.md", [0x00, 0x41]), ("latin1.md", [0x63, 0x61, 0x66, 0xe9]),
                ("invalid.pdf", Array("plain text".utf8)), ("damaged.pdf", Array("%PDF-1.7\n".utf8))
            ]
            for (name, bytes) in fixtures {
                let url = folder.appendingPathComponent(name)
                try Data(bytes).write(to: url)
                session.openFile(url)
                let tab = try XCTUnwrap(session.activeTab)
                XCTAssertNotNil(session.documentLoadErrors[tab.id])
                XCTAssertNil(session.markdownTexts[tab.id])
                XCTAssertNil(session.pdfDocuments[tab.id])
                session.updateMarkdownText("unsafe replacement", for: tab.id)
                session.saveActiveDocument()
                XCTAssertFalse(session.hasDirtyDocuments, session.statusMessage ?? "missing status")
                XCTAssertEqual(try Data(contentsOf: url), Data(bytes))
            }
        }
    }

    @MainActor
    func testReadOnlySourceRetainsBufferAndOriginalFile() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("read-only.md")
            let protected = Data("original".utf8)
            try protected.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            session.updateMarkdownText("unsaved", for: tab.id)
            session.saveActiveDocument()

            XCTAssertEqual(try Data(contentsOf: url), protected)
            XCTAssertEqual(session.markdownTexts[tab.id], "unsaved")
            XCTAssertTrue(session.hasDirtyDocuments)
            XCTAssertNotNil(session.documentSaveErrors[tab.id])
        }
    }

    @MainActor
    func testUntitledMarkdownStartsEmptyWithoutCreatingAFile() throws {
        try withSession { session, _ in
            session.createUntitledMarkdownNote()
            let tab = try XCTUnwrap(session.activeTab)
            XCTAssertEqual(tab.title, "Untitled")
            XCTAssertEqual(session.markdownTexts[tab.id], "")
            XCTAssertFalse(FileManager.default.fileExists(atPath: tab.filePath))
            session.updateMarkdownText("draft", for: tab.id)
            session.requestCloseTab(tab.id)
            XCTAssertEqual(session.tabPendingUnsavedClose?.id, tab.id)
        }
    }

    @MainActor
    func testPendingRedactionMarksStaySeparateFromNormalPDFSave() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("source.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            let page = try XCTUnwrap(session.pdfDocuments[tab.id]?.page(at: 0))
            session.markPDFRedaction(PDFRedaction(page: page, bounds: CGRect(x: 25, y: 25, width: 60, height: 40)))
            XCTAssertEqual(session.pdfRedactions[tab.id]?.count, 1)
            XCTAssertFalse(session.hasDirtyDocuments)

            session.saveActiveDocument()

            let reopened = try session.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertTrue(reopened.page(at: 0)?.annotations.isEmpty == true)
            XCTAssertEqual(session.pdfRedactions[tab.id]?.count, 1)
            session.removeLastPDFRedaction(for: tab.id)
            XCTAssertTrue(session.pdfRedactions[tab.id]?.isEmpty == true)
        }
    }

    @MainActor
    private func withSession(_ run: (WorkspaceSessionController, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: true)
        try run(session, folder)
    }

    private func makePDF(at url: URL, with engine: PDFDocumentEngine) throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        try engine.save(doc, to: url)
    }

    @MainActor
    func testWorkspaceSwitcherHugsPillAndOverlapsDirectoryHeader() {
        let pillFrame = CGRect(x: 92, y: 7, width: 132, height: 28)
        let offset = WorkspaceSwitcherLayout.panelOffset(
            pillFrame: pillFrame,
            isFullScreen: false,
            fullScreenTopInset: 0
        )
        XCTAssertEqual(offset.x, 92)
        XCTAssertEqual(offset.y, 36)
        // TopTabBarView is 42pt tall and the left sidebar directory header sits immediately below it (>= 42pt),
        // so starting at 36pt hugs the pill and overlaps the directory header bar with zero gap.
        XCTAssertLessThan(offset.y, TopTabBarView.barHeight)

        let fullScreenOffset = WorkspaceSwitcherLayout.panelOffset(
            pillFrame: .zero,
            isFullScreen: true,
            fullScreenTopInset: 38
        )
        XCTAssertEqual(fullScreenOffset.x, 82)
        XCTAssertEqual(fullScreenOffset.y, 38 + TopTabBarView.barHeight - 3)
    }

    @MainActor
    func testRestoreClosedTabAndClosedSessionWorkLikeBrowserCmdShiftT() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pdfURL = folder.appendingPathComponent("Deck.pdf")
        let note1URL = folder.appendingPathComponent("First.md")
        let note2URL = folder.appendingPathComponent("DeletedLater.md")
        try makePDF(at: pdfURL, with: PDFDocumentEngine())
        try Data("# First\n".utf8).write(to: note1URL)
        try Data("# Second\n".utf8).write(to: note2URL)

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        var openedWindowIDs: [UUID] = []
        coordinator.onRequestOpenWindow = { openedWindowIDs.append($0) }

        let winID = coordinator.createTemporaryWindowID()
        let session = coordinator.session(for: winID)
        session.openFile(note1URL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        session.openFile(pdfURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        session.openFile(note2URL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf", "DeletedLater.md"])

        let pdfTabID = try XCTUnwrap(session.tabs.first(where: { $0.fileURL == pdfURL })?.id)
        session.updateTabPDFPosition(tabID: pdfTabID, pageIndex: 3, zoomScale: 1.45)

        // Close middle tab (Deck.pdf), then close third tab (DeletedLater.md), then delete DeletedLater.md on disk.
        session.closeTab(pdfTabID)
        let deletedTabID = try XCTUnwrap(session.tabs.last?.id)
        session.closeTab(deletedTabID)
        try FileManager.default.removeItem(at: note2URL)
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md"])
        XCTAssertEqual(coordinator.restoreClosedMenuTitle, "Reopen Closed Tab")

        // Cmd+Shift+T skips DeletedLater.md (missing on disk) and restores Deck.pdf at its saved index & zoom/page.
        XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session))
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf"])
        let restoredPDF = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(restoredPDF.fileURL.lastPathComponent, "Deck.pdf")
        XCTAssertEqual(restoredPDF.pdfPageIndex, 3)
        XCTAssertEqual(restoredPDF.zoomScale, 1.45, accuracy: 0.001)
        XCTAssertFalse(coordinator.canRestoreClosedEntry)

        // Closing the whole independent window records a ClosedSessionSnapshot; Cmd+Shift+T restores the session window.
        coordinator.unregisterWindow(for: winID)
        XCTAssertEqual(coordinator.restoreClosedMenuTitle, "Reopen Closed Window")
        XCTAssertTrue(coordinator.restoreLastClosed())

        let restoredWinID = try XCTUnwrap(openedWindowIDs.last)
        let restoredSession = coordinator.session(for: restoredWinID)
        XCTAssertEqual(restoredSession.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf"])
        XCTAssertEqual(restoredSession.activeTab?.fileURL.lastPathComponent, "Deck.pdf")
    }
}
