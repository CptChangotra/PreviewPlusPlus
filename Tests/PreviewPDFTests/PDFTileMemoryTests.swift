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

    /// An overlay for the first page, in a window, drawn from `canvas`.
    private func makeOverlay(_ canvas: PDFCanvasView, document: PDFDocument) throws -> (PDFPageOverlayView, PDFCanvasView.Coordinator, NSWindow) {
        let coordinator = canvas.makeCoordinator()
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.coordinator = coordinator
        view.document = document
        view.layoutDocumentView()
        let page = try XCTUnwrap(document.page(at: 0))
        let overlay = try XCTUnwrap(coordinator.pdfView(view, overlayViewFor: page) as? PDFPageOverlayView)
        overlay.frame = CGRect(x: 0, y: 0, width: 200, height: 300)
        view.addSubview(overlay)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        return (overlay, coordinator, window)
    }

    private func redraw(_ overlay: PDFPageOverlayView) {
        overlay.needsDisplay = true
        overlay.displayIfNeeded()
        CATransaction.flush()
    }

    func testAnOverlayHasABitmapOnlyWhileItHasSomethingToShow() throws {
        let document = makeDocument()
        let page = try XCTUnwrap(document.page(at: 0))
        func canvas(_ redactions: [PDFRedaction]) -> PDFCanvasView {
            PDFCanvasView(document: document, currentPageIndex: .constant(0), zoomScale: .constant(1), redactions: redactions)
        }
        let (overlay, coordinator, window) = try makeOverlay(canvas([]), document: document)
        defer { window.close() }

        redraw(overlay)
        XCTAssertNil(overlay.layer?.contents)

        coordinator.parent = canvas([PDFRedaction(page: page, bounds: CGRect(x: 20, y: 20, width: 50, height: 50))])
        redraw(overlay)
        XCTAssertNotNil(overlay.layer?.contents)

        coordinator.parent = canvas([])
        redraw(overlay)
        XCTAssertNil(overlay.layer?.contents, "A mark that was removed must also leave the screen")
    }

    func testEveryKindOfMarkMakesOnlyItsOwnPageDraw() throws {
        let document = makeDocument()
        let first = try XCTUnwrap(document.page(at: 0)), second = try XCTUnwrap(document.page(at: 1))
        func box(on page: PDFPage) -> PDFAnnotation {
            let annotation = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 80, height: 20), forType: .freeText, withProperties: nil)
            page.addAnnotation(annotation)
            return annotation
        }
        func canvas(textBoxes: [PDFAnnotation] = [], image: PDFAnnotation? = nil) -> PDFCanvasView {
            PDFCanvasView(document: document, currentPageIndex: .constant(0), zoomScale: .constant(1),
                          selectedTextBoxes: textBoxes, selectedImageAnnotation: image)
        }
        let (overlay, coordinator, window) = try makeOverlay(canvas(), document: document)
        defer { window.close() }
        let view = try XCTUnwrap(overlay.pdfView as? InteractivePDFView)
        let here = box(on: first), elsewhere = box(on: second)
        XCTAssertFalse(overlay.hasMarks, "An annotation PDFKit draws itself needs no overlay")

        coordinator.parent = canvas(textBoxes: [elsewhere])
        XCTAssertFalse(overlay.hasMarks)
        coordinator.parent = canvas(textBoxes: [elsewhere, here])
        XCTAssertTrue(overlay.hasMarks)

        coordinator.parent = canvas(image: elsewhere)
        XCTAssertFalse(overlay.hasMarks)
        coordinator.parent = canvas(image: here)
        XCTAssertTrue(overlay.hasMarks)
        coordinator.parent = canvas()

        view.selectedStickyNote = elsewhere
        XCTAssertFalse(overlay.hasMarks)
        view.selectedStickyNote = here
        XCTAssertTrue(overlay.hasMarks)
        view.selectedStickyNote = nil

        coordinator.cachedSearchMatches = [.recognized(second, CGRect(x: 0, y: 0, width: 9, height: 9))]
        XCTAssertFalse(overlay.hasMarks)
        coordinator.cachedSearchMatches.append(.recognized(first, CGRect(x: 0, y: 0, width: 9, height: 9)))
        XCTAssertTrue(overlay.hasMarks)
        coordinator.cachedSearchMatches = []

        let field = PDFAnnotation(bounds: CGRect(x: 10, y: 60, width: 80, height: 20), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        second.addAnnotation(field)
        XCTAssertFalse(overlay.hasMarks)
        second.removeAnnotation(field)
        first.addAnnotation(field)
        XCTAssertTrue(overlay.hasMarks)
    }
}
