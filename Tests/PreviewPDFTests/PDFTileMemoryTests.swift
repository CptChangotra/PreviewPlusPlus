import AppKit
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

/// Switching tabs and turning pages used to pile up more than a gigabyte of finished page bitmaps.
@MainActor
final class PDFTileMemoryTests: XCTestCase {
    private func makeDocument(pages: Int = 2) -> PDFDocument {
        let document = PDFDocument()
        for index in 0..<pages {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 200, height: 300), for: .mediaBox)
            document.insert(page, at: index)
        }
        return document
    }

    func testAClosedViewLetsGoOfItsDocumentWithoutReportingANewPlace() throws {
        let document = makeDocument(pages: 3)
        var pages: [Int] = [], zooms: [Double] = []
        let canvas = PDFCanvasView(
            document: document,
            currentPageIndex: Binding(get: { 1 }, set: { pages.append($0) }),
            zoomScale: Binding(get: { 2 }, set: { zooms.append($0) }),
            zoomMode: .constant(.custom)
        )
        let coordinator = canvas.makeCoordinator()
        let view = coordinator.makePDFView()
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        coordinator.update(view, from: canvas)
        XCTAssertTrue(view.document === document)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        pages = []
        zooms = []

        PDFCanvasView.dismantleNSView(view, coordinator: coordinator)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertNil(view.document)
        XCTAssertTrue(view.isHidden)
        XCTAssertEqual(document.pageCount, 3)
        XCTAssertEqual(pages, [], "Closing a view must not move the page the tab comes back to")
        XCTAssertEqual(zooms, [])
    }
}
