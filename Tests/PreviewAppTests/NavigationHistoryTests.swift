import Foundation
import PDFKit
import PreviewCore
import PreviewMarkdown
@testable import PreviewApp
import XCTest

final class NavigationHistoryTests: XCTestCase {
    @MainActor
    func testPerTabNavigationHistoryNeverSwitchesTabsAndTracksPageJumps() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-nav-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "Study", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        let md1 = folder.appendingPathComponent("First.md")
        let epub2 = folder.appendingPathComponent("Book.epub")
        try Data("# First".utf8).write(to: md1)
        try Data("placeholder".utf8).write(to: epub2)

        // New tab starts with no history -> Back/Forward do nothing
        session.openFile(md1, inNewTab: true)
        let firstID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertFalse(session.canGoBack)
        XCTAssertFalse(session.canGoForward)
        XCTAssertFalse(session.navigateBack())

        // Opening a second tab never puts Tab 1 in Tab 2's back history
        session.openFile(epub2, inNewTab: true)
        let secondID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertEqual(session.activeTab?.id, secondID)
        XCTAssertFalse(session.canGoBack)
        XCTAssertFalse(session.canGoForward)
        XCTAssertFalse(session.navigateBack())
        XCTAssertEqual(session.activeTab?.id, secondID)

        // In-tab jumps work back & forward within the active tab only
        session.setEPUBChapter(3, for: secondID)
        session.setEPUBChapter(7, for: secondID)
        XCTAssertTrue(session.canGoBack)
        XCTAssertFalse(session.canGoForward)

        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(session.activeTab?.id, secondID)
        XCTAssertEqual(session.epubChapterIndices[secondID], 3)
        XCTAssertTrue(session.canGoBack)
        XCTAssertTrue(session.canGoForward)

        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(session.epubChapterIndices[secondID], 0)
        XCTAssertFalse(session.canGoBack)
        XCTAssertTrue(session.canGoForward)

        XCTAssertTrue(session.navigateForward())
        XCTAssertEqual(session.epubChapterIndices[secondID], 3)

        // Switching to Tab 1 keeps Tab 1's own empty history (no cross-tab jump)
        session.selectTab(firstID)
        XCTAssertFalse(session.canGoBack)
        XCTAssertFalse(session.canGoForward)

        // Switching back to Tab 2 preserves Tab 2's history
        session.selectTab(secondID)
        XCTAssertTrue(session.canGoBack)
        XCTAssertTrue(session.canGoForward)
    }

    @MainActor
    func testBackFromAnotherFileReturnsToTheSpotInTheBookInOneStep() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-nav-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(
            workspace: Workspace(name: "Study", rootPath: folder.path), coordinator: coordinator
        )
        let book = folder.appendingPathComponent("Book.epub")
        let note = folder.appendingPathComponent("Note.md")
        try Data("placeholder".utf8).write(to: book)
        try Data("# Note".utf8).write(to: note)

        session.openFile(book, inNewTab: true)
        let bookID = try XCTUnwrap(session.activeTab?.id)
        session.updateEPUBPosition(chapterIndex: 2, cfi: nil, scrollOffsetY: 640, scrollRatio: 0.5, for: bookID)
        session.replaceSplitPaneTab(bookID, with: note, kind: .markdown)
        XCTAssertEqual(session.activeTab?.kind, .markdown)

        XCTAssertTrue(session.navigateBack())
        let returnedID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertEqual(session.activeTab?.kind, .epub)
        XCTAssertEqual(session.epubChapterIndices[returnedID], 2)
        XCTAssertEqual(session.epubInitialScrollY(for: returnedID), 640)
        XCTAssertFalse(session.canGoBack)
    }

    @MainActor
    func testZoomModeTransitionsBetweenFitAndCustom() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-zoommode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "Study", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        let img = folder.appendingPathComponent("diagram.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: img)
        session.openFile(img, inNewTab: true)

        XCTAssertEqual(session.activeZoomMode, .fitWidth)

        session.zoomActiveDocument(by: 0.25)
        XCTAssertEqual(session.activeZoomMode, .custom)

        session.zoomToFitHeight()
        XCTAssertEqual(session.activeZoomMode, .fitPage)

        session.zoomToFitWidth()
        XCTAssertEqual(session.activeZoomMode, .fitWidth)

        session.zoomActiveDocument(by: nil, reset: true)
        XCTAssertEqual(session.activeZoomMode, .custom)
        XCTAssertEqual(session.activeZoomPercent, 100)

        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        pdf.insert(PDFPage(), at: 1)
        let pdfURL = folder.appendingPathComponent("Pages.pdf")
        XCTAssertTrue(pdf.write(to: pdfURL))
        session.openFile(pdfURL, inNewTab: true)
        session.zoomToFitHeight()
        session.setPDFDisplayMode(.twoUp)
        XCTAssertEqual(session.activeZoomMode, .fitPage)

        XCTAssertTrue(session.handlePDFArrow(.down))
        XCTAssertTrue(session.handlePDFArrow(.right))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        XCTAssertTrue(session.handlePDFArrow(.up))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)
        XCTAssertTrue(session.handlePDFArrow(.down))
        XCTAssertTrue(session.handlePDFArrow(.left))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)

        session.setPDFDisplayMode(.twoUpContinuous)
        XCTAssertEqual(session.pdfDisplayMode, .twoUpContinuous)
        XCTAssertEqual(session.activeZoomMode, .fitWidth)
        XCTAssertFalse(session.handlePDFArrow(.up))
        XCTAssertFalse(session.handlePDFArrow(.down))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)
        XCTAssertTrue(session.handlePDFArrow(.right))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        XCTAssertTrue(session.handlePDFArrow(.left))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)

        session.zoomToFitHeight()
        XCTAssertTrue(session.handlePDFArrow(.down))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)
        XCTAssertTrue(session.handlePDFArrow(.up))
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 0)
    }

    @MainActor
    func testMarkdownAndPDFUndoRedoThroughSessionController() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-undo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("ws.sqlite"))
        let coordinator = AppCoordinator(store: store)
        let ws = Workspace(name: "UndoStudy", rootPath: folder.path)
        let session = WorkspaceSessionController(workspace: ws, coordinator: coordinator)

        // 1. Markdown undo/redo via NSTextView + controller + session controller
        let mdURL = folder.appendingPathComponent("Note.md")
        try Data("Initial text".utf8).write(to: mdURL)
        session.openFile(mdURL, inNewTab: true)
        let mdTabID = try XCTUnwrap(session.activeTab?.id)
        let controller = session.markdownController(for: mdTabID)

        let textView = NSTextView()
        textView.allowsUndo = true
        textView.string = "Initial text"
        textView.setSelectedRange(NSRange(location: 8, length: 4))
        controller.textView = textView

        let versionBefore = session.undoStateVersion
        controller.toggleBold()
        XCTAssertEqual(textView.string, "Initial **text**")
        XCTAssertTrue(session.canUndoActiveDocument)

        session.undoActiveDocument()
        XCTAssertEqual(textView.string, "Initial text")
        XCTAssertGreaterThan(session.undoStateVersion, versionBefore)
        XCTAssertTrue(session.canRedoActiveDocument)

        session.redoActiveDocument()
        XCTAssertEqual(textView.string, "Initial **text**")

        // 2. PDF annotation add + move undo/redo via session controller
        let pdfURL = folder.appendingPathComponent("Slides.pdf")
        let pdfDoc = PDFDocument()
        let page = PDFPage()
        pdfDoc.insert(page, at: 0)
        XCTAssertTrue(pdfDoc.write(to: pdfURL))

        session.openFile(pdfURL, inNewTab: true)
        let pdfTabID = try XCTUnwrap(session.activeTab?.id)
        session.loadDocumentIfNeeded(for: pdfTabID)
        XCTAssertFalse(session.canUndoActiveDocument)

        session.addStickyNote(text: "Review", at: CGPoint(x: 100, y: 120), onPageAt: 0)
        let loadedPage = try XCTUnwrap(session.pdfDocuments[pdfTabID]?.page(at: 0))
        let note = try XCTUnwrap(loadedPage.annotations.first)
        let originalBounds = note.bounds
        let movedBounds = CGRect(x: 220, y: 310, width: originalBounds.width, height: originalBounds.height)

        session.movePDFAnnotation(
            note,
            fromPageIndex: 0,
            originalBounds: originalBounds,
            toPageIndex: 0,
            finalBounds: movedBounds,
            tabID: pdfTabID
        )
        XCTAssertEqual(note.bounds, movedBounds)
        XCTAssertTrue(session.canUndoActiveDocument)

        session.undoActiveDocument()
        XCTAssertEqual(note.bounds, originalBounds)
        XCTAssertTrue(session.canRedoActiveDocument)

        session.redoActiveDocument()
        XCTAssertEqual(note.bounds, movedBounds)

        // Second undo restores original bounds; third undo removes the sticky note
        session.undoActiveDocument()
        session.undoActiveDocument()
        XCTAssertTrue(loadedPage.annotations.isEmpty)

        session.redoActiveDocument()
        let textNotes = loadedPage.annotations.filter { $0.type == "Text" }
        XCTAssertEqual(textNotes.count, 1, "Annotations on page: \(loadedPage.annotations.map { $0.type ?? "nil" })")
    }
}
