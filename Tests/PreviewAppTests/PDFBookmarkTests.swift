import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class PDFBookmarkTests: XCTestCase {
    private var root: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Bookmarks-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        session = coordinator.session(for: coordinator.createTemporaryWindowID())
    }

    override func tearDown() async throws {
        session = nil
        coordinator = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func open(contents: Bool = false) throws -> (url: URL, tabID: UUID, document: PDFDocument) {
        let document = PDFDocument()
        for index in 0..<5 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 300, height: 300), for: .mediaBox)
            document.insert(page, at: index)
        }
        if contents, let third = document.page(at: 2) {
            let chapter = PDFOutline()
            chapter.label = "Chapter"
            chapter.destination = PDFDestination(page: third, at: CGPoint(x: 0, y: 300))
            document.outlineRoot = PDFOutline()
            document.outlineRoot?.insertChild(chapter, at: 0)
        }
        let url = root.appendingPathComponent("Book.pdf")
        XCTAssertTrue(document.write(to: url))
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        return (url, tabID, try XCTUnwrap(session.pdfDocuments[tabID]))
    }

    private func pages(_ document: PDFDocument) -> [Int] {
        PDFDocumentEngine.bookmarks(in: document).map { document.index(for: $0.page) }
    }

    func testThePanelListsBookmarksInPageOrder() throws {
        let (_, tabID, document) = try open(contents: true)
        XCTAssertEqual(session.activePDFBookmarks().count, 0)
        for index in [3, 1] { session.toggleBookmark(on: try XCTUnwrap(document.page(at: index)), in: tabID) }
        XCTAssertEqual(session.activePDFBookmarks().map(\.pageIndex), [1, 3])
        XCTAssertEqual(session.activePDFBookmarks().map(\.title), ["Page 2", "Page 4"])
        XCTAssertEqual(session.activePDFAnnotations().count, 0)
        session.toggleBookmark(on: try XCTUnwrap(session.activePDFBookmarks().first).page, in: tabID)
        XCTAssertEqual(session.activePDFBookmarks().map(\.pageIndex), [3])
        session.undoManager(for: tabID).undo()
        XCTAssertEqual(session.activePDFBookmarks().map(\.pageIndex), [1, 3])
    }

    func testBookmarksAreSavedInTheFileBesideItsContents() throws {
        let (url, tabID, document) = try open(contents: true)
        for index in [3, 1] {
            session.goToPDFPage(index)
            session.toggleBookmarkOnCurrentPDFPage()
        }
        XCTAssertEqual(pages(document), [1, 3])
        XCTAssertTrue(session.isPDFPageBookmarked(3, in: tabID))
        XCTAssertFalse(session.isPDFPageBookmarked(2, in: tabID))
        XCTAssertTrue(session.isDocumentDirty(tabID))
        XCTAssertTrue(session.saveDocument(tabID))

        let saved = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pages(saved), [1, 3])
        let outline = try XCTUnwrap(saved.outlineRoot)
        XCTAssertEqual((0..<outline.numberOfChildren).map { outline.child(at: $0)?.label }, ["Chapter", "Bookmarks"])
        XCTAssertEqual(PDFDocumentEngine.bookmarks(in: saved).map(\.entry.label), ["Page 2", "Page 4"])
    }

    func testABookmarkCanBeUndoneAndRemoved() throws {
        let (_, tabID, document) = try open()
        session.toggleBookmarkOnCurrentPDFPage()
        XCTAssertEqual(pages(document), [0])
        session.undoManager(for: tabID).undo()
        XCTAssertEqual(pages(document), [])
        XCTAssertFalse(session.isDocumentDirty(tabID), "back to what is on disk")
        session.undoManager(for: tabID).redo()
        XCTAssertEqual(pages(document), [0])
        session.toggleBookmarkOnCurrentPDFPage()
        XCTAssertNil(PDFDocumentEngine.bookmarksNode(in: document), "no empty heading stays behind")
    }

    func testBookmarksFollowTheirPages() throws {
        let (url, tabID, document) = try open(contents: true)
        session.goToPDFPage(2)
        session.toggleBookmarkOnCurrentPDFPage()
        session.movePDFPage(from: 2, to: 0)
        XCTAssertEqual(pages(document), [0])

        let image = NSImage(size: .init(width: 10, height: 10), flipped: false) { _ in true }
        session.embedImage(image, onPageAt: 0, rect: .init(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(pages(document), [0], "the page is a new one after a picture was put on it")
        let chapter = try XCTUnwrap(document.outlineRoot?.child(at: 0))
        XCTAssertTrue(chapter.destination?.page === document.page(at: 0), "so do the book's own contents")

        session.deletePDFPages([try XCTUnwrap(document.page(at: 0))], in: tabID)
        XCTAssertEqual(pages(document), [])
        session.undoManager(for: tabID).undo()
        XCTAssertEqual(pages(document), [0])
        XCTAssertTrue(session.saveDocument(tabID))
        XCTAssertEqual(pages(try XCTUnwrap(PDFDocument(url: url))), [0])
    }
}
