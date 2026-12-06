import AppKit
import CoreText
import PDFKit
import PreviewPDF
import XCTest

final class PDFRedactionTests: XCTestCase {
    func testRedactionRemovesSourceObjectsAndMasksCorrectRegionOnRotatedCrop() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = directory.appendingPathComponent("source.pdf")
        let destination = directory.appendingPathComponent("redacted.pdf")
        try createSource(at: source)
        let engine = PDFDocumentEngine()
        let original = try engine.openDocument(at: source)
        let marked = try XCTUnwrap(original.page(at: 0))
        marked.rotation = 90
        let mark = PDFRedaction(page: marked, bounds: CGRect(x: 57, y: 47, width: 36, height: 36))
        let textMark = PDFRedaction(page: marked, bounds: CGRect(x: 54, y: 93, width: 160, height: 25))
        let originalBytes = try Data(contentsOf: source)
        XCTAssertTrue(original.string?.contains("PRIVATE-ACCOUNT") == true)
        XCTAssertThrowsError(try engine.exportRedactedCopy(of: original, redactions: [mark], to: source))

        try engine.exportRedactedCopy(of: original, redactions: [mark, textMark], to: destination)

        let reopened = try engine.openDocument(at: destination)
        XCTAssertEqual(reopened.pageCount, 2)
        XCTAssertTrue(reopened.findString("PRIVATE-ACCOUNT").isEmpty)
        XCTAssertTrue((reopened.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertNil(reopened.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)
        XCTAssertEqual(reopened.page(at: 0)?.annotations.count, 0)
        XCTAssertEqual(try Data(contentsOf: source), originalBytes)

        let first = try XCTUnwrap(reopened.page(at: 0)?.pageRef)
        XCTAssertEqual(first.getBoxRect(.mediaBox).size, CGSize(width: 130, height: 200))
        // With the offset crop and a clockwise quarter-turn, (75, 65) maps to (35, 165).
        XCTAssertEqual(try pixel(of: first, x: 35, y: 165), [0, 0, 0])
        XCTAssertEqual(try pixel(of: first, x: 74, y: 140), [0, 0, 0])
        // An unmarked red patch at (175, 65) maps to (35, 65).
        XCTAssertEqual(try pixel(of: first, x: 35, y: 65), [255, 0, 0])
        let second = try XCTUnwrap(reopened.page(at: 1)?.pageRef)
        XCTAssertEqual(try pixel(of: second, x: 35, y: 35), [255, 0, 0])
    }

    func testInvalidMarkLeavesDestinationUnchanged() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        let sentinel = Data("existing file".utf8)
        try sentinel.write(to: destination)
        let engine = PDFDocumentEngine()
        let document = PDFDocument()
        try engine.addPage(style: .blank, in: document)
        let page = try XCTUnwrap(document.page(at: 0))
        let outside = PDFRedaction(page: page, bounds: CGRect(x: -200, y: -200, width: 10, height: 10))
        XCTAssertThrowsError(try engine.exportRedactedCopy(of: document, redactions: [outside], to: destination))
        XCTAssertEqual(try Data(contentsOf: destination), sentinel)
    }

    private func createSource(at url: URL) throws {
        var media = CGRect(x: 0, y: 0, width: 300, height: 220)
        var crop = CGRect(x: 40, y: 30, width: 200, height: 130)
        let info = [kCGPDFContextTitle as String: "PRIVATE-TITLE"]
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, info as CFDictionary))
        let cropData = Data(bytes: &crop, count: MemoryLayout<CGRect>.size)
        pdf.beginPDFPage([kCGPDFContextCropBox as String: cropData] as CFDictionary)
        pdf.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        pdf.fill(CGRect(x: 60, y: 50, width: 30, height: 30))
        pdf.fill(CGRect(x: 160, y: 50, width: 30, height: 30))
        pdf.setFillColor(CGColor.black)
        pdf.textPosition = CGPoint(x: 56, y: 100)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "PRIVATE-ACCOUNT")), pdf)
        pdf.endPDFPage()
        pdf.beginPDFPage(nil)
        pdf.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        pdf.fill(CGRect(x: 20, y: 20, width: 30, height: 30))
        pdf.endPDFPage()
        pdf.closePDF()
    }

    private func pixel(of page: CGPDFPage, x: CGFloat, y: CGFloat) throws -> [UInt8] {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        bitmap.translateBy(x: -x, y: -y)
        bitmap.drawPDFPage(page)
        return Array(UnsafeRawBufferPointer(start: try XCTUnwrap(bitmap.data), count: 3))
    }
}
