import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class TabCloseZoomFlashTests: XCTestCase {
    private func makePDF(at url: URL, pageCount: Int = 2) throws {
        let doc = PDFDocument()
        let engine = PDFDocumentEngine()
        for _ in 0..<pageCount {
            try engine.addPage(style: .blank, in: doc)
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeSession(in dir: URL) throws -> (WorkspaceSessionController, AppCoordinator) {
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "CloseZoomWS", rootPath: dir.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        return (coordinator.session(for: ws.id), coordinator)
    }

    private func makeConfiguredCanvas(
        tabID: UUID,
        document: PDFDocument,
        zoomScale: Double,
        zoomMode: TabZoomMode = .custom,
        session: WorkspaceSessionController
    ) -> (InteractivePDFView, PDFCanvasView.Coordinator, PDFCanvasView) {
        let view = PDFCanvasView(
            document: document,
            currentPageIndex: .constant(0),
            zoomScale: .constant(zoomScale),
            zoomMode: .constant(zoomMode),
            openZoom: nil,
            onViewRegistered: { session.registerPDFView($0, for: tabID) }
        )
        let coordinator = view.makeCoordinator()
        let pdfView = coordinator.makePDFView()
        pdfView.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        coordinator.update(pdfView, from: view)
        return (pdfView, coordinator, view)
    }

    func testCloseActivePDFTabZoomed300HidesViewBeforeUnloadAndPreservesNeighborZoom() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-close-zoom-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf1 = dir.appendingPathComponent("One.pdf")
        let pdf2 = dir.appendingPathComponent("Two.pdf")
        try makePDF(at: pdf1)
        try makePDF(at: pdf2)

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator

        session.openFile(pdf1, inNewTab: true)
        session.openFile(pdf2, inNewTab: true)
        XCTAssertEqual(session.tabs.count, 2)

        let tab1ID = session.tabs[0].id
        let tab2ID = session.tabs[1].id
        session.selectTab(tab1ID)
        session.updateTabPDFPosition(tabID: tab1ID, pageIndex: 0, zoomScale: 3.0, zoomMode: .custom)
        session.updateTabPDFPosition(tabID: tab2ID, pageIndex: 0, zoomScale: 2.5, zoomMode: .custom)

        let doc1 = try XCTUnwrap(session.pdfDocuments[tab1ID])
        let doc2 = try XCTUnwrap(session.pdfDocuments[tab2ID])

        let (pdfView1, coord1, _) = makeConfiguredCanvas(tabID: tab1ID, document: doc1, zoomScale: 3.0, session: session)
        XCTAssertFalse(pdfView1.isHidden)
        XCTAssertEqual(Double(pdfView1.scaleFactor), 3.0, accuracy: 0.01)

        // Close active tab 1 while zoomed at 300%:
        session.closeTab(tab1ID)

        // (1) Closing view must be hidden immediately and NEVER reset to 1.0 (100% zoom).
        XCTAssertTrue(pdfView1.isHidden)
        XCTAssertEqual(Double(pdfView1.scaleFactor), 3.0, accuracy: 0.01)
        XCTAssertNil(session.registeredPDFView(for: tab1ID))

        // If SwiftUI sends one trailing update with nil document during teardown, scaleFactor stays 3.0 and hidden.
        let nilUpdate = PDFCanvasView(
            document: nil,
            currentPageIndex: .constant(0),
            zoomScale: .constant(3.0),
            zoomMode: .constant(.custom)
        )
        coord1.update(pdfView1, from: nilUpdate)
        XCTAssertTrue(pdfView1.isHidden)
        XCTAssertEqual(Double(pdfView1.scaleFactor), 3.0, accuracy: 0.01)
        PDFCanvasView.dismantleNSView(pdfView1, coordinator: coord1)

        // (2) Neighbor tab 2 is selected with its own zoom preserved immediately.
        XCTAssertEqual(session.activeTab?.id, tab2ID)
        XCTAssertEqual(session.tabs[0].zoomScale, 2.5, accuracy: 0.001)
        let (pdfView2, coord2, _) = makeConfiguredCanvas(tabID: tab2ID, document: doc2, zoomScale: 2.5, session: session)
        XCTAssertEqual(Double(pdfView2.scaleFactor), 2.5, accuracy: 0.01)
        PDFCanvasView.dismantleNSView(pdfView2, coordinator: coord2)
    }

    func testCloseBackgroundTabLeavesActiveTabZoomUntouched() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-close-bg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf1 = dir.appendingPathComponent("Active.pdf")
        let pdf2 = dir.appendingPathComponent("Background.pdf")
        try makePDF(at: pdf1)
        try makePDF(at: pdf2)

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator

        session.openFile(pdf1, inNewTab: true)
        session.openFile(pdf2, inNewTab: true)
        let activeID = session.tabs[0].id
        let bgID = session.tabs[1].id

        session.selectTab(activeID)
        session.updateTabPDFPosition(tabID: activeID, pageIndex: 1, zoomScale: 3.0, zoomMode: .custom)
        let doc1 = try XCTUnwrap(session.pdfDocuments[activeID])
        let (pdfView1, coord1, _) = makeConfiguredCanvas(tabID: activeID, document: doc1, zoomScale: 3.0, session: session)

        // Middle-click / close background tab
        session.requestCloseTab(bgID)

        XCTAssertEqual(session.activeTab?.id, activeID)
        XCTAssertEqual(session.tabs.count, 1)
        XCTAssertEqual(session.tabs[0].zoomScale, 3.0, accuracy: 0.001)
        XCTAssertEqual(session.tabs[0].pdfPageIndex, 1)
        XCTAssertEqual(Double(pdfView1.scaleFactor), 3.0, accuracy: 0.01)
        XCTAssertFalse(pdfView1.isHidden)
        PDFCanvasView.dismantleNSView(pdfView1, coordinator: coord1)
    }

    func testRapidlyClosing20TabsPreservesRemainingZoomAndClosesLastTabCleanly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-close-20-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator

        var createdIDs: [UUID] = []
        for i in 0..<20 {
            let url = dir.appendingPathComponent("Doc\(i).pdf")
            try makePDF(at: url, pageCount: 1)
            session.openFile(url, inNewTab: true)
            let id = try XCTUnwrap(session.tabs.last?.id)
            session.updateTabPDFPosition(tabID: id, pageIndex: 0, zoomScale: 3.0, zoomMode: .custom)
            createdIDs.append(id)
        }
        XCTAssertEqual(session.tabs.count, 20)

        for i in 0..<19 {
            session.closeTab(createdIDs[i])
            XCTAssertEqual(session.tabs.count, 19 - i)
            XCTAssertEqual(session.activeTab?.zoomScale ?? 0, 3.0, accuracy: 0.001)
        }

        // Close the final 20th tab cleanly
        session.closeTab(createdIDs[19])
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertNil(session.activeTab)
    }

    func testCloseSplitPaneTabHidesClosingViewAndKeepsPartnerZoom() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-close-split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf1 = dir.appendingPathComponent("Left.pdf")
        let pdf2 = dir.appendingPathComponent("Right.pdf")
        try makePDF(at: pdf1)
        try makePDF(at: pdf2)

        let (session, coordinator) = try makeSession(in: dir)
        _ = coordinator
        session.availableCanvasWidth = 1200

        session.openFile(pdf1, inNewTab: true)
        session.openFileInSplitPane(pdf2)
        XCTAssertEqual(session.panes.count, 2)

        let leftID = session.tabs[0].id
        let rightID = session.tabs[1].id
        session.updateTabPDFPosition(tabID: leftID, pageIndex: 0, zoomScale: 3.0, zoomMode: .custom)
        session.updateTabPDFPosition(tabID: rightID, pageIndex: 0, zoomScale: 2.0, zoomMode: .custom)

        let docLeft = try XCTUnwrap(session.pdfDocuments[leftID])
        let docRight = try XCTUnwrap(session.pdfDocuments[rightID])
        let (leftView, leftCoord, _) = makeConfiguredCanvas(tabID: leftID, document: docLeft, zoomScale: 3.0, session: session)
        let (rightView, rightCoord, _) = makeConfiguredCanvas(tabID: rightID, document: docRight, zoomScale: 2.0, session: session)

        session.closeTab(leftID)

        XCTAssertTrue(leftView.isHidden)
        XCTAssertEqual(Double(leftView.scaleFactor), 3.0, accuracy: 0.01)
        XCTAssertEqual(session.activeTab?.id, rightID)
        XCTAssertFalse(rightView.isHidden)
        XCTAssertEqual(Double(rightView.scaleFactor), 2.0, accuracy: 0.01)

        PDFCanvasView.dismantleNSView(leftView, coordinator: leftCoord)
        PDFCanvasView.dismantleNSView(rightView, coordinator: rightCoord)
    }
}
