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
}
