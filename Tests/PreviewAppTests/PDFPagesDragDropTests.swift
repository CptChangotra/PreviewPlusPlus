import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class PDFPagesDragDropTests: XCTestCase {
    private func makePDF(at url: URL, marker: String, pageCount: Int = 3) throws {
        let doc = PDFDocument()
        for i in 0..<pageCount {
            var media = CGRect(x: 0, y: 0, width: 612, height: 792)
            let data = NSMutableData()
            let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
            let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(media)
            ctx.endPDFPage()
            ctx.closePDF()
            let page = try XCTUnwrap(PDFDocument(data: data as Data)?.page(at: 0))
            let ann = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 160, height: 30), forType: .freeText, withProperties: nil)
            ann.contents = "\(marker)-\(i + 1)"
            page.addAnnotation(ann)
            doc.insert(page, at: i)
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeSession() throws -> (
        coordinator: AppCoordinator,
        session: WorkspaceSessionController,
        root: URL,
        outside: URL,
        cleanupURL: URL
    ) {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-pdf-pages-dnd-\(UUID().uuidString)")
        let root = tempRoot.appendingPathComponent("Workspace")
        let outside = tempRoot.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(ws)

        let cache = ForeignFileCacheService(baseDirectoryURL: tempRoot.appendingPathComponent("ForeignCache"))
        let coordinator = AppCoordinator(store: store, foreignFileCache: cache)
        let session = coordinator.session(for: ws.id)
        return (coordinator, session, root, outside, tempRoot)
    }

    private func markers(in doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).compactMap { doc.page(at: $0)?.annotations.first?.contents }
    }

    func testResolvedMoveDestinationHandlesForwardBackwardEndAndNoOps() {
        XCTAssertNil(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 1, gapIndex: 1, pageCount: 4))
        XCTAssertNil(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 1, gapIndex: 2, pageCount: 4))
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 3, pageCount: 4), 2)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 4, pageCount: 4), 3)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 0, pageCount: 4), 0)
        XCTAssertEqual(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 2, pageCount: 4), 2)
    }

    func testReorderMoveUpdatesDocumentIncrementsRevisionAndSupportsUndoRedo() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Reorder.pdf")
        try makePDF(at: targetURL, marker: "P", pageCount: 4)
        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])

        // Move page 0 to gap 3 -> lands at index 2
        let page0 = try XCTUnwrap(doc.page(at: 0))
        let dest1 = try XCTUnwrap(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 0, gapIndex: 3, pageCount: doc.pageCount))
        let revBefore = env.session.pdfRevisions[tabID, default: 0]
        env.session.movePDFPage(page0, to: dest1, in: tabID)
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
        XCTAssertGreaterThan(env.session.pdfRevisions[tabID, default: 0], revBefore)

        // Move page 3 ("P-4") backward to gap 0 -> lands at index 0
        let pageEnd = try XCTUnwrap(doc.page(at: 3))
        let dest2 = try XCTUnwrap(PDFPageReorderDrag.resolvedMoveDestination(sourceIndex: 3, gapIndex: 0, pageCount: doc.pageCount))
        env.session.movePDFPage(pageEnd, to: dest2, in: tabID)
        XCTAssertEqual(markers(in: doc), ["P-4", "P-2", "P-3", "P-1"])

        // Undo & Redo
        env.session.undoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
        env.session.redoActiveDocument()
        XCTAssertEqual(markers(in: doc), ["P-4", "P-2", "P-3", "P-1"])

        // End-to-end provider payload round-trip
        let provider = PDFPageReorderDrag.provider(for: 0, in: tabID)
        XCTAssertTrue(provider.hasItemConformingToTypeIdentifier(PDFPageReorderDrag.contentType.identifier))
        let accepted = PDFPageDropSupport.handlePageReorderDrop(providers: [provider], gapIndex: 4, tabID: tabID, session: env.session)
        XCTAssertTrue(accepted)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(markers(in: doc), ["P-2", "P-3", "P-1", "P-4"])
    }

    func testSlideInAcceptsFinderFileReferenceURLs() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Base.pdf")
        let mergeURL = env.outside.appendingPathComponent("Extra.pdf")
        try makePDF(at: targetURL, marker: "B", pageCount: 1)
        try makePDF(at: mergeURL, marker: "E", pageCount: 2)

        env.session.openFile(targetURL)
        let tabID = try XCTUnwrap(env.session.activeTab?.id)
        let tabsBefore = env.session.tabs.count

        let fileRefURL = try XCTUnwrap((mergeURL as NSURL).fileReferenceURL())
        let inserted = env.session.slideInPDFs(from: [fileRefURL], at: 1, tabID: tabID)
        XCTAssertEqual(inserted, 2)
        XCTAssertEqual(env.session.tabs.count, tabsBefore)
        let doc = try XCTUnwrap(env.session.pdfDocuments[tabID])
        XCTAssertEqual(markers(in: doc), ["B-1", "E-1", "E-2"])
    }

    func testLeftSidebarDropMergesOnlyInPDFPagesSpaceAndOpensNewTabOtherwise() throws {
        let env = try makeSession()
        defer { try? FileManager.default.removeItem(at: env.cleanupURL) }

        let targetURL = env.root.appendingPathComponent("Base.pdf")
        let extraInWorkspace = env.root.appendingPathComponent("Inside.pdf")
        let extraOutside = env.outside.appendingPathComponent("Outside.pdf")
        try makePDF(at: targetURL, marker: "B", pageCount: 1)
        try makePDF(at: extraInWorkspace, marker: "IN", pageCount: 1)
        try makePDF(at: extraOutside, marker: "OUT", pageCount: 1)

        env.session.openFile(targetURL)
        let baseTabID = try XCTUnwrap(env.session.activeTab?.id)
        let doc = try XCTUnwrap(env.session.pdfDocuments[baseTabID])

        // Case 1: PDF Pages space open -> left sidebar drop merges into active PDF, no new tab
        env.session.selectSidebarSpace(.pdfPages)
        let acceptedMerge = PDFPageDropSupport.acceptLeftSidebarDrop(
            providers: [NSItemProvider(object: extraOutside as NSURL)],
            session: env.session
        )
        XCTAssertTrue(acceptedMerge)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(markers(in: doc), ["B-1", "OUT-1"])
        XCTAssertEqual(env.session.tabs.count, 1)

        // Case 2: Another left sidebar space open (directory) -> left sidebar drop opens new tab
        env.session.selectSidebarSpace(.directory)
        let acceptedOpen = PDFPageDropSupport.acceptLeftSidebarDrop(
            providers: [NSItemProvider(object: extraInWorkspace as NSURL)],
            session: env.session
        )
        XCTAssertTrue(acceptedOpen)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(env.session.tabs.count, 2)
        XCTAssertEqual(markers(in: doc), ["B-1", "OUT-1"])
    }
}
