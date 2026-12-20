import AppKit
import CoreText
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class PDFSelectionMenuTests: XCTestCase {
    func testAppActionsFollowCopyWithSourceAndReceiveTheSelection() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
            string: "Hello menu", attributes: [.font: NSFont.systemFont(ofSize: 24)]
        )), context)
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))

        var copied: [String?] = []
        var asked: [String?] = []
        func makeCoordinator(_ actions: [PDFSelectionAction]) -> PDFCanvasView.Coordinator {
            PDFCanvasView(
                document: document, currentPageIndex: .constant(0), zoomScale: .constant(1),
                onCopyWithSource: { copied.append($0.string) }, selectionActions: actions
            ).makeCoordinator()
        }
        let view = InteractivePDFView(frame: box)
        view.document = document
        view.layoutDocumentView()
        let page = try XCTUnwrap(document.page(at: 0))
        let hello = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 5)))
        // PDFKit drops the selection when the click lands outside it.
        let bounds = hello.bounds(for: page)
        let point = view.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: page)
        func click(at location: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown, location: view.convert(location, to: nil), modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
        }

        let withAsk = makeCoordinator([PDFSelectionAction(title: "Ask Claude") { asked.append($0.string) }])
        let withoutAsk = makeCoordinator([])
        // The view holds its coordinator weakly.
        defer { withExtendedLifetime((withAsk, withoutAsk)) {} }
        view.coordinator = withAsk
        XCTAssertNil(try view.menu(for: click(at: CGPoint(x: 295, y: 5)))?.items.first { $0.title == "Ask Claude" }, "Needs a selection")

        view.setCurrentSelection(hello, animate: false)
        let items = try XCTUnwrap(view.menu(for: click(at: point))).items
        XCTAssertEqual(items.prefix(2).map(\.title), ["Copy with Source", "Ask Claude"])
        for item in items.prefix(2) {
            XCTAssertTrue(view.validateMenuItem(item))
            _ = view.perform(try XCTUnwrap(item.action), with: item)
        }
        XCTAssertEqual(copied, ["Hello"])
        XCTAssertEqual(asked, ["Hello"])

        view.coordinator = withoutAsk
        let plain = try XCTUnwrap(view.menu(for: click(at: point))).items.map(\.title)
        XCTAssertEqual(plain.first, "Copy with Source")
        XCTAssertFalse(plain.contains { $0.hasPrefix("Ask") })
    }
}
