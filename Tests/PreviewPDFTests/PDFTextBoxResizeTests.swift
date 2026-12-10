import PDFKit
import XCTest
@testable import PreviewPDF

final class PDFTextBoxResizeTests: XCTestCase {
    func testSideHandlesResizeOnlyWidthAndKeepTheOppositeEdgeStill() {
        let page = CGRect(x: 0, y: 0, width: 400, height: 600)
        let box = CGRect(x: 100, y: 180, width: 130, height: 40)

        XCTAssertEqual(
            PDFTextBoxResizeHandle.left.resizedBounds(box, delta: CGPoint(x: -30, y: 25), within: page),
            CGRect(x: 70, y: 180, width: 160, height: 40)
        )
        XCTAssertEqual(
            PDFTextBoxResizeHandle.right.resizedBounds(box, delta: CGPoint(x: 300, y: -30), within: page),
            CGRect(x: 100, y: 180, width: 300, height: 40)
        )
        XCTAssertEqual(
            PDFTextBoxResizeHandle.left.resizedBounds(box, delta: CGPoint(x: 150, y: 0), within: page),
            CGRect(x: 180, y: 180, width: 50, height: 40)
        )
    }

    func testNewTextBoxIsSizedBeforeDisplayAndKeepsItsTopLeftAnchor() throws {
        let engine = PDFDocumentEngine()
        let document = PDFDocument()
        try engine.addPage(style: .blank, in: document)
        let page = try XCTUnwrap(document.page(at: 0))
        let style = PDFFreeTextStyle()
        let bounds = CGRect(x: 120, y: 440, width: 50, height: 24)
        let annotation = try engine.addFreeText(
            "Text", bounds: bounds, onPageAt: 0, in: document,
            style: style, initiallyVisible: false
        )
        XCTAssertFalse(annotation.shouldDisplay)
        XCTAssertEqual(annotation.bounds.minX, bounds.minX)
        XCTAssertEqual(annotation.bounds.maxY, bounds.maxY)

        try engine.addStickyNote(text: "Note", at: CGPoint(x: 175, y: 260), onPageAt: 0, in: document)
        let initialIndex = try XCTUnwrap(page.annotations.firstIndex { $0 === annotation })
        style.apply(to: annotation, text: "More text\nSecond line")
        XCTAssertEqual(page.annotations.firstIndex { $0 === annotation }, initialIndex)
        XCTAssertFalse(annotation.shouldDisplay)
        XCTAssertEqual(annotation.bounds.minX, bounds.minX)
        XCTAssertEqual(annotation.bounds.maxY, bounds.maxY)
        XCTAssertGreaterThan(annotation.bounds.height, bounds.height)
    }

    func testCornerCanResizeBothDimensions() {
        let page = CGRect(x: 0, y: 0, width: 400, height: 600)
        let box = CGRect(x: 100, y: 180, width: 130, height: 40)
        XCTAssertEqual(
            PDFTextBoxResizeHandle.bottomRight.resizedBounds(box, delta: CGPoint(x: 30, y: -20), within: page),
            CGRect(x: 100, y: 160, width: 160, height: 60)
        )
    }

    func testManuallySizedTextBoxGrowsForOverflowAndNeverShrinks() throws {
        let engine = PDFDocumentEngine()
        let document = PDFDocument()
        try engine.addPage(style: .blank, in: document)
        let page = try XCTUnwrap(document.page(at: 0))
        let initialBounds = CGRect(x: 120, y: 440, width: 120, height: 30)
        let annotation = try engine.addFreeText(
            "Text", bounds: initialBounds, onPageAt: 0, in: document, initiallyVisible: false
        )
        let previewedBounds = CGRect(x: 100, y: 410, width: 120, height: 30)
        annotation.bounds = previewedBounds
        PDFFreeTextStyle.setManuallySized(true, for: annotation)

        PDFFreeTextStyle.sizeAnnotation(
            annotation,
            text: String(repeating: "Overflow text ", count: 20),
            font: .systemFont(ofSize: 15),
            pageBounds: page.bounds(for: .cropBox)
        )

        let overflowBounds = annotation.bounds
        XCTAssertEqual(overflowBounds.width, previewedBounds.width)
        XCTAssertGreaterThan(overflowBounds.height, previewedBounds.height)
        XCTAssertEqual(overflowBounds.maxY, previewedBounds.maxY)

        PDFFreeTextStyle.sizeAnnotation(
            annotation,
            text: "Short",
            font: .systemFont(ofSize: 15),
            pageBounds: page.bounds(for: .cropBox)
        )
        XCTAssertEqual(annotation.bounds.width, overflowBounds.width)
        XCTAssertEqual(annotation.bounds.height, overflowBounds.height)
        XCTAssertEqual(annotation.bounds.maxY, overflowBounds.maxY)

        PDFFreeTextStyle.setManuallySized(false, for: annotation)
        PDFFreeTextStyle.sizeAnnotation(
            annotation,
            text: "Short",
            font: .systemFont(ofSize: 15),
            pageBounds: page.bounds(for: .cropBox)
        )
        XCTAssertLessThan(annotation.bounds.width, overflowBounds.width)
        XCTAssertLessThan(annotation.bounds.height, overflowBounds.height)
    }

    func testAutoSizingWrapsUnicodeNewlinesAndUnbrokenTextAtPageEdge() throws {
        let engine = PDFDocumentEngine()
        let document = PDFDocument()
        try engine.addPage(style: .blank, in: document)
        let page = try XCTUnwrap(document.page(at: 0))
        let original = CGRect(x: 450, y: 620, width: 50, height: 24)
        let annotation = try engine.addFreeText(
            "", bounds: original, onPageAt: 0, in: document, initiallyVisible: false
        )
        let text = "Grüße\nSecond line\n" + String(repeating: "W", count: 300)

        PDFFreeTextStyle.sizeAnnotation(
            annotation,
            text: text,
            font: .systemFont(ofSize: 15),
            pageBounds: page.bounds(for: .cropBox)
        )

        XCTAssertLessThanOrEqual(annotation.bounds.maxX, page.bounds(for: .cropBox).maxX)
        XCTAssertGreaterThan(annotation.bounds.height, original.height)
        XCTAssertEqual(annotation.bounds.minX, original.minX)
        XCTAssertEqual(annotation.bounds.maxY, original.maxY)
    }

    func testManualSizingStatePersistsOnSavedFreeTextAnnotation() throws {
        let engine = PDFDocumentEngine()
        let document = PDFDocument()
        try engine.addPage(style: .blank, in: document)
        let annotation = try engine.addFreeText(
            "Persistent text", bounds: CGRect(x: 60, y: 300, width: 140, height: 36),
            onPageAt: 0, in: document, initiallyVisible: true
        )
        PDFFreeTextStyle.setManuallySized(true, for: annotation)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        try engine.save(document, to: url)
        let reopened = try engine.openDocument(at: url)
        let savedAnnotation = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.type == "FreeText" })

        XCTAssertEqual(savedAnnotation.contents, "Persistent text")
        XCTAssertEqual(savedAnnotation.bounds, annotation.bounds)
        XCTAssertTrue(PDFFreeTextStyle.isManuallySized(savedAnnotation))
    }
}
