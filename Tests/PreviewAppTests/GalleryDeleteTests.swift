import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class GalleryDeleteTests: XCTestCase {
    private func withSession(
        pageCount: Int = 10,
        customLabels: [String]? = nil,
        _ body: (WorkspaceSessionController, UUID, PDFDocument, URL) throws -> Void
    ) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-gallery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = dir.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdfURL = root.appendingPathComponent("MultiPage.pdf")

        let doc = PDFDocument()
        for i in 0..<pageCount {
            let width = CGFloat(500 + (i + 1) * 15)
            let height = CGFloat(700 + (i + 1) * 12)
            var media = CGRect(origin: .zero, size: CGSize(width: width, height: height))
            let data = NSMutableData()
            let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
            let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(media)
            ctx.endPDFPage()
            ctx.closePDF()

            let single = try XCTUnwrap(PDFDocument(data: data as Data))
            let page = try XCTUnwrap(single.page(at: 0))
            page.rotation = (i % 4) * 90
            let marker = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 200, height: 30), forType: .freeText, withProperties: nil)
            marker.contents = customLabels?[safe: i] ?? "PAGE-MARKER-\(i + 1)"
            page.addAnnotation(marker)
            doc.insert(page, at: i)
        }
        XCTAssertTrue(doc.write(to: pdfURL))

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        session.openFile(pdfURL)

        let tabID = try XCTUnwrap(session.activeTab?.id)
        let liveDoc = try XCTUnwrap(session.pdfDocuments[tabID])
        try body(session, tabID, liveDoc, pdfURL)
    }

    private func marker(of page: PDFPage?) -> String? {
        page?.annotations.first?.contents
    }

    private func markers(in doc: PDFDocument) -> [String] {
        (0..<doc.pageCount).compactMap { marker(of: doc.page(at: $0)) }
    }

    func test_gallery_delete_1_deletePage3Of10RemovesOnlyPage3NotPage6() throws {
        try withSession(pageCount: 10) { session, tabID, doc, _ in
            let page3 = try XCTUnwrap(doc.page(at: 2))
            let page6 = try XCTUnwrap(doc.page(at: 5))
            // Even if current tab index points to page 6 before invoking, identity deletion targets page3.
            session.goToPDFPage(5)

            session.deletePDFPages([page3], in: tabID)

            XCTAssertEqual(doc.pageCount, 9)
            XCTAssertEqual(markers(in: doc), [
                "PAGE-MARKER-1", "PAGE-MARKER-2", "PAGE-MARKER-4", "PAGE-MARKER-5",
                "PAGE-MARKER-6", "PAGE-MARKER-7", "PAGE-MARKER-8", "PAGE-MARKER-9", "PAGE-MARKER-10"
            ])
            XCTAssertNotEqual(doc.index(for: page6), NSNotFound)
        }
    }

    func test_gallery_delete_2_firstLastMiddleAfterDeleteReorderAndMergeAndBlockOnlyPage() throws {
        try withSession(pageCount: 6) { session, tabID, doc, _ in
            // Delete first (PAGE-MARKER-1)
            session.deletePDFPages([try XCTUnwrap(doc.page(at: 0))], in: tabID)
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-2", "PAGE-MARKER-3", "PAGE-MARKER-4", "PAGE-MARKER-5", "PAGE-MARKER-6"])

            // Delete last (PAGE-MARKER-6)
            session.deletePDFPages([try XCTUnwrap(doc.page(at: doc.pageCount - 1))], in: tabID)
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-2", "PAGE-MARKER-3", "PAGE-MARKER-4", "PAGE-MARKER-5"])

            // Delete middle after previous deletes (PAGE-MARKER-4)
            session.deletePDFPages([try XCTUnwrap(doc.page(at: 2))], in: tabID)
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-2", "PAGE-MARKER-3", "PAGE-MARKER-5"])

            // Reorder PAGE-MARKER-5 to front, then delete PAGE-MARKER-3 by identity
            let p5 = try XCTUnwrap(doc.page(at: 2))
            let p3 = try XCTUnwrap(doc.page(at: 1))
            session.movePDFPage(p5, to: 0, in: tabID)
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-5", "PAGE-MARKER-2", "PAGE-MARKER-3"])
            session.deletePDFPages([p3], in: tabID)
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-5", "PAGE-MARKER-2"])

            // Merge/insert a blank page then delete PAGE-MARKER-2
            session.addStyledPage(.blank)
            let p2 = try XCTUnwrap((0..<doc.pageCount).compactMap { doc.page(at: $0) }.first { marker(of: $0) == "PAGE-MARKER-2" })
            session.deletePDFPages([p2], in: tabID)
            XCTAssertFalse(markers(in: doc).contains("PAGE-MARKER-2"))

            // Delete down to 1 page, then block deleting the only page
            while doc.pageCount > 1 {
                session.deletePDFPages([try XCTUnwrap(doc.page(at: 0))], in: tabID)
            }
            XCTAssertEqual(doc.pageCount, 1)
            session.deletePDFPages([try XCTUnwrap(doc.page(at: 0))], in: tabID)
            XCTAssertEqual(doc.pageCount, 1)
            XCTAssertEqual(session.statusMessage, "Cannot delete the only page in a PDF")
        }
    }

    func test_gallery_delete_3_multiSelectNonContiguousDeletesExactPagesInOneUndoStep() throws {
        try withSession(pageCount: 10) { session, tabID, doc, _ in
            let undo = session.undoManager(for: tabID)
            undo.groupsByEvent = false
            // Pages 2, 5, 9 -> indices 1, 4, 8
            let p2 = try XCTUnwrap(doc.page(at: 1))
            let p5 = try XCTUnwrap(doc.page(at: 4))
            let p9 = try XCTUnwrap(doc.page(at: 8))

            session.selectGalleryPage(p2, in: tabID, extending: false, document: doc)
            session.selectGalleryPage(p5, in: tabID, extending: true, document: doc)
            session.selectGalleryPage(p9, in: tabID, extending: true, document: doc)
            let targets = session.selectedGalleryPages(in: tabID, document: doc)
            XCTAssertEqual(targets.count, 3)

            session.deletePDFPages(targets, in: tabID)
            XCTAssertEqual(doc.pageCount, 7)
            XCTAssertEqual(markers(in: doc), [
                "PAGE-MARKER-1", "PAGE-MARKER-3", "PAGE-MARKER-4",
                "PAGE-MARKER-6", "PAGE-MARKER-7", "PAGE-MARKER-8", "PAGE-MARKER-10"
            ])

            // Single undo step restores all 3 at exact positions
            undo.undo()
            XCTAssertEqual(doc.pageCount, 10)
            XCTAssertEqual(markers(in: doc), (1...10).map { "PAGE-MARKER-\($0)" })
        }
    }

    func test_gallery_delete_4_gridColumns1To5AndVariedWidthsAlwaysTargetExactIdentity() throws {
        try withSession(pageCount: 8) { session, tabID, doc, _ in
            for cols in 1...5 {
                let width = CGFloat(cols * 105)
                let view = NSHostingView(rootView: PDFPagesGridSpaceView(session: session).environment(session.coordinator))
                view.frame = NSRect(x: 0, y: 0, width: width, height: 600)
                view.layoutSubtreeIfNeeded()
                let targetPage = try XCTUnwrap(doc.page(at: min(2, doc.pageCount - 1)))
                let expectedMarker = try XCTUnwrap(marker(of: targetPage))
                session.deletePDFPages([targetPage], in: tabID)
                XCTAssertFalse(markers(in: doc).contains(expectedMarker))
            }
        }
    }

    func test_gallery_delete_5_customRomanAndNonNumericLabelsDeleteExactPage() throws {
        let labels = ["Cover", "i", "ii", "iii", "Appendix A"]
        try withSession(pageCount: 5, customLabels: labels) { session, tabID, doc, _ in
            // Assign non-standard page labels like PDF pageLabels where label != 1-based number
            let third = try XCTUnwrap(doc.page(at: 2))
            session.deletePDFPages([third], in: tabID)
            XCTAssertEqual(markers(in: doc), ["Cover", "i", "iii", "Appendix A"])
        }
    }

    func test_gallery_delete_6_undoRedoNeighborSelectionAndSnapshotDirty() throws {
        try withSession(pageCount: 5) { session, tabID, doc, _ in
            let undo = session.undoManager(for: tabID)
            undo.groupsByEvent = false
            XCTAssertFalse(session.isDocumentDirty(tabID))

            let p3 = try XCTUnwrap(doc.page(at: 2))
            let p4 = try XCTUnwrap(doc.page(at: 3))
            session.deletePDFPages([p3], in: tabID)

            XCTAssertTrue(session.isDocumentDirty(tabID))
            // Neighbor occupying index 2 is p4
            XCTAssertEqual(session.selectedGalleryPages(in: tabID, document: doc).map(ObjectIdentifier.init), [ObjectIdentifier(p4)])
            XCTAssertEqual(session.activeTab?.pdfPageIndex, 2)

            // Deleting last page selects new last page
            let p5 = try XCTUnwrap(doc.page(at: doc.pageCount - 1))
            session.deletePDFPages([p5], in: tabID)
            XCTAssertEqual(session.activeTab?.pdfPageIndex, 2)

            undo.undo()
            undo.undo()
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-1", "PAGE-MARKER-2", "PAGE-MARKER-3", "PAGE-MARKER-4", "PAGE-MARKER-5"])
            XCTAssertFalse(session.isDocumentDirty(tabID))

            undo.redo()
            XCTAssertEqual(markers(in: doc), ["PAGE-MARKER-1", "PAGE-MARKER-2", "PAGE-MARKER-4", "PAGE-MARKER-5"])
            XCTAssertTrue(session.isDocumentDirty(tabID))
        }
    }

    func test_gallery_delete_7_rotateExtractMoveDuplicateUseSameIdentityMapping() throws {
        try withSession(pageCount: 5) { session, tabID, doc, _ in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-extract-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            let target = try XCTUnwrap(doc.page(at: 2)) // index 2, MARKER-3
            // Intentionally point active tab index elsewhere to ensure identity overrides stale tab index
            session.goToPDFPage(4)

            let beforeRot = target.rotation
            session.rotatePDFPages([target], by: 90, in: tabID)
            XCTAssertEqual(target.rotation, (beforeRot + 90) % 360)

            session.duplicatePDFPages([target], in: tabID)
            XCTAssertEqual(doc.pageCount, 6)
            XCTAssertEqual(marker(of: doc.page(at: 3)), "PAGE-MARKER-3")

            session.movePDFPage(target, to: 0, in: tabID)
            XCTAssertTrue(doc.page(at: 0) === target)

            let extractedURL = dir.appendingPathComponent("extracted.pdf")
            let extracted = try XCTUnwrap(session.extractPDFPages([target], from: tabID, to: extractedURL))
            XCTAssertEqual(extracted.pageCount, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: extractedURL.path))
            XCTAssertEqual(marker(of: extracted.page(at: 0)), "PAGE-MARKER-3")
            // Original document still contains target intact
            XCTAssertNotEqual(doc.index(for: target), NSNotFound)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
