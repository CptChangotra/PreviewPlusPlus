import AppKit
import PDFKit
@testable import PreviewPDF
import XCTest

/// Text boxes from Apple's Preview can store one style and show another. Moving or editing one used to redraw it
/// from the stored style: small orange text came back large, black and cut off.
@MainActor
final class PDFTextBoxFidelityTests: XCTestCase {
    private let boxRect = CGRect(x: 60, y: 100, width: 26, height: 16)

    /// A page with a box that stores Helvetica 15 pt black and shows Courier 8 pt orange.
    private func makeDocument(look: String? = nil, rotation: Int = 0, crop: String = "0 0 200 200") throws -> PDFDocument {
        let look = look ?? "q Q q 2 2 22 12 re W n 0.8 0.4 0.1 rg q 1 0 0 -1 0 16 cm BT 8 0 0 -8 3 11 Tm /F1 1 Tf (gan) Tj ET Q Q"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /CropBox [\(crop)] /Rotate \(rotation) /Annots [4 0 R] >>",
            "<< /Type /Annot /Subtype /FreeText /Rect [60 100 86 116] /Contents (gan) /DA (/Helvetica 15 Tf 0 g) /F 4 /AP << /N 5 0 R >> >>",
            "<< /Type /XObject /Subtype /Form /BBox [0 0 26 16] /Resources << /Font << /F1 6 0 R >> >> /Length \(look.utf8.count) >>\nstream\n\(look)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /ABCDEF+Courier >>"
        ]
        var pdf = "%PDF-1.4\n", offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = pdf.utf8.count
        pdf += "xref\n0 7\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        pdf += "trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF"
        return try XCTUnwrap(PDFDocument(data: Data(pdf.utf8)))
    }

    private func box(in document: PDFDocument) throws -> PDFAnnotation {
        try XCTUnwrap(document.page(at: 0)?.annotations.first { $0.type == "FreeText" })
    }

    private func render(_ page: PDFPage, _ rect: CGRect, scale: CGFloat = 4) throws -> [UInt8] {
        let width = Int(rect.width * scale), height = Int(rect.height * scale)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        page.draw(with: .cropBox, to: context)
        return Array(UnsafeBufferPointer(start: context.data?.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
    }

    private func assertOrange(_ color: NSColor, file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try XCTUnwrap(color.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent, 0.7, file: file, line: line)
        XCTAssertLessThan(color.blueComponent, 0.3, file: file, line: line)
    }

    func testStyleIsTheOneOnThePage() throws {
        let document = try makeDocument()
        let annotation = try box(in: document)
        XCTAssertEqual(annotation.font?.pointSize, 15, "PDFKit reports the stored style")

        let style = TextBoxStyle(annotation: annotation)

        XCTAssertEqual(style.font.pointSize, 8, accuracy: 0.01)
        XCTAssertEqual(style.font.fontName, "Courier")
        try assertOrange(style.textColor)
    }

    func testMovingABoxKeepsEveryPixelAndCanBeUndone() throws {
        let document = try makeDocument()
        let page = try XCTUnwrap(document.page(at: 0)), annotation = try box(in: document)
        let before = try render(page, boxRect)
        XCTAssertTrue(before.contains { $0 < 200 }, "The box must be visible")
        let controller = TextBoxController(), undo = UndoManager()
        let target = boxRect.offsetBy(dx: 40, dy: -30)

        controller.change(annotation, bounds: target, on: page, displayBox: .cropBox, undoManager: undo) {}

        XCTAssertEqual(annotation.bounds, target)
        XCTAssertEqual(try render(page, target), before)
        XCTAssertEqual(TextBoxStyle(annotation: annotation).font.pointSize, 8, accuracy: 0.01, "The style is still known after a move")
        let saved = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
        XCTAssertEqual(try render(XCTUnwrap(saved.page(at: 0)), target), before)

        undo.undo()
        XCTAssertEqual(try render(page, boxRect), before)
    }

    func testEditingStartsFromTheVisibleStyleAndKeepsIt() throws {
        let document = try makeDocument()
        let annotation = try box(in: document)
        let controller = TextBoxController(), undo = UndoManager()
        XCTAssertTrue(controller.begin(tabID: UUID(), document: document, pageIndex: 0, displayBox: .cropBox, annotation: annotation))
        XCTAssertEqual(try XCTUnwrap(controller.editing).draft.style.font.pointSize, 8, accuracy: 0.01)

        controller.update(text: "gun")
        controller.commit(document: document, undoManager: undo) {}

        XCTAssertEqual(annotation.contents, "gun")
        XCTAssertEqual(try XCTUnwrap(annotation.font).pointSize, 8, accuracy: 0.01)
        XCTAssertEqual(annotation.font?.fontName, "Courier")
        try assertOrange(XCTUnwrap(annotation.fontColor))
        let saved = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
        let style = try TextBoxStyle(annotation: box(in: saved))
        XCTAssertEqual(style.font.pointSize, 8, accuracy: 0.01)
        try assertOrange(style.textColor)
    }

    func testChangingOnlyTheColorKeepsFontAndSize() throws {
        let document = try makeDocument()
        let annotation = try box(in: document)
        let controller = TextBoxController()
        controller.select(annotation, in: UUID())

        controller.formatSelection(in: document, displayBox: .cropBox, undoManager: UndoManager(), apply: { $0.textColor = .blue }) {}

        XCTAssertEqual(try XCTUnwrap(annotation.font).pointSize, 8, accuracy: 0.01)
        XCTAssertEqual(annotation.font?.fontName, "Courier")
        // PDFKit hands colors back in another color space, so pure blue is slightly off.
        let color = try XCTUnwrap(TextBoxStyle(annotation: annotation).textColor.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.blueComponent, 0.95)
        XCTAssertLessThan(color.redComponent, 0.1)
    }

    func testOpeningABoxWithoutChangingItLeavesItAlone() throws {
        let document = try makeDocument()
        let page = try XCTUnwrap(document.page(at: 0)), annotation = try box(in: document)
        let before = try render(page, boxRect)
        let controller = TextBoxController(), undo = UndoManager()
        XCTAssertTrue(controller.begin(tabID: UUID(), document: document, pageIndex: 0, displayBox: .cropBox, annotation: annotation))
        let widest = ("gan" as NSString).size(withAttributes: [.font: try XCTUnwrap(controller.editing).draft.style.font]).width
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(controller.editing).draft.bounds.width, widest + 8, "The line must not wrap in the editor")

        XCTAssertTrue(controller.commit(document: document, undoManager: undo) { XCTFail("Nothing changed") } === annotation)

        XCTAssertEqual(annotation.bounds, boxRect)
        XCTAssertFalse(undo.canUndo)
        XCTAssertEqual(try render(page, boxRect), before)
    }

    func testALookWithoutTextFallsBackToTheStoredStyle() throws {
        let document = try makeDocument(look: "q 0 0 26 16 re f Q")
        XCTAssertEqual(try TextBoxStyle(annotation: box(in: document)).font.pointSize, 15)
    }

    // MARK: - Dragging

    private func event(_ type: NSEvent.EventType, _ point: CGPoint, in view: InteractivePDFView, on page: PDFPage) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: view.convert(view.convert(point, from: page), to: nil), modifierFlags: .option,
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    private func pixels(_ contents: Any?) throws -> (data: [UInt8], width: Int, height: Int) {
        let image = try XCTUnwrap(contents) as! CGImage
        let context = try XCTUnwrap(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let count = image.width * image.height * 4
        return (Array(UnsafeBufferPointer(start: context.data?.assumingMemoryBound(to: UInt8.self), count: count)), image.width, image.height)
    }

    func testTheTextFollowsThePointerAndItsOldPlaceIsEmpty() throws {
        for (rotation, isDark, crop) in [(0, false, "0 0 200 200"), (0, true, "0 0 200 200"), (90, false, "0 0 200 200"), (90, true, "20 30 180 190")] {
            let document = try makeDocument(rotation: rotation, crop: crop)
            let page = try XCTUnwrap(document.page(at: 0)), annotation = try box(in: document)
            var moved: CGRect?
            let canvas = PDFCanvasView(
                document: document, currentPageIndex: .constant(0), zoomScale: .constant(1), interactionMode: .freeText,
                onTextBoxChanged: { _, bounds, _, _ in moved = bounds }
            )
            let coordinator = canvas.makeCoordinator()
            let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 400, height: 150))
            view.coordinator = coordinator
            view.document = document
            view.interactionMode = .freeText
            view.setDarkPages(isDark, refreshExistingTiles: false)
            view.layoutDocumentView()
            let start = CGPoint(x: boxRect.midX, y: boxRect.midY)

            XCTAssertTrue(view.handleAnnotationMouseDown(try event(.leftMouseDown, start, in: view, on: page)))
            XCTAssertNil(view.textBoxDragPicture, "A click alone shows nothing new")
            _ = view.handleAnnotationMouseDragged(try event(.leftMouseDragged, CGPoint(x: start.x + 30, y: start.y - 20), in: view, on: page))

            let picture = try XCTUnwrap(view.textBoxDragPicture)
            let expected = view.convert(boxRect.offsetBy(dx: 30, dy: -20), from: page)
            XCTAssertEqual(picture.box.frame.midX, expected.midX, accuracy: 0.5)
            XCTAssertEqual(picture.box.frame.midY, expected.midY, accuracy: 0.5)
            XCTAssertEqual(annotation.bounds, boxRect, "The PDF changes only when the box is dropped")
            XCTAssertTrue(annotation.shouldDisplay)

            let text = try pixels(picture.box.contents)
            let inked = stride(from: 0, to: text.data.count, by: 4).filter { text.data[$0 + 3] > 200 }
            XCTAssertFalse(inked.isEmpty, "No text at rotation \(rotation), dark \(isDark)")
            XCTAssertLessThan(inked.count, text.data.count / 8, "The page behind the text has to stay visible")
            XCTAssertTrue(inked.allSatisfy { text.data[$0] > text.data[$0 + 2] }, "The text stays orange")
            let cover = try pixels(picture.cover.contents).data
            XCTAssertTrue(stride(from: 0, to: cover.count, by: 4).allSatisfy { cover[$0] == cover[0] && cover[$0 + 2] == cover[2] },
                          "The old place shows plain paper at rotation \(rotation), dark \(isDark)")
            XCTAssertEqual(cover[0] < 60, isDark)

            let clipView = try XCTUnwrap(view.documentView?.enclosingScrollView?.contentView)
            let origin = clipView.bounds.origin
            clipView.scroll(to: CGPoint(x: origin.x, y: origin.y + (origin.y > 12 ? -12 : 12)))
            let scrolled = view.convert(boxRect.offsetBy(dx: 30, dy: -20), from: page)
            XCTAssertNotEqual(scrolled.midY, expected.midY)
            XCTAssertEqual(picture.box.frame.midY, scrolled.midY, accuracy: 0.5, "The text stays on its page while it scrolls")
            clipView.scroll(to: origin)

            _ = view.finishAnnotationGesture(try event(.leftMouseUp, CGPoint(x: start.x + 30, y: start.y - 20), in: view, on: page))
            XCTAssertEqual(try XCTUnwrap(moved).minX, 90, accuracy: 0.5)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            XCTAssertNil(view.textBoxDragPicture)
        }
    }
}
