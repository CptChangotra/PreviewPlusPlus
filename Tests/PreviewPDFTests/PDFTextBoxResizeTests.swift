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

    func testCornerCanResizeBothDimensions() {
        let page = CGRect(x: 0, y: 0, width: 400, height: 600)
        let box = CGRect(x: 100, y: 180, width: 130, height: 40)
        XCTAssertEqual(
            PDFTextBoxResizeHandle.bottomRight.resizedBounds(box, delta: CGPoint(x: 30, y: -20), within: page),
            CGRect(x: 100, y: 160, width: 160, height: 60)
        )
    }

}
