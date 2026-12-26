import AppKit
import CoreText
import PDFKit
import XCTest
@testable import PreviewCore

final class DocumentTextRecognitionTests: XCTestCase {
    @MainActor
    func testVisionReadsRasterImageAndScannedPDF() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let context = try XCTUnwrap(CGContext(
            data: nil, width: 900, height: 220, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 220))
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "Local invoice 42",
            attributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black]
        ))
        context.textPosition = CGPoint(x: 65, y: 90)
        CTLineDraw(line, context)
        let raster = try XCTUnwrap(context.makeImage())
        let imageURL = directory.appendingPathComponent("Scan.png")
        let bitmap = NSBitmapImageRep(cgImage: raster)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: imageURL)

        let imageText = try DocumentTextRecognition.imageLines(at: imageURL).map(\.text).joined(separator: " ")
        XCTAssertTrue(imageText.contains("invoice 42"), imageText)

        let image = NSImage(cgImage: raster, size: CGSize(width: 450, height: 110))
        let pdf = PDFDocument()
        pdf.insert(try XCTUnwrap(PDFPage(image: image)), at: 0)
        let pdfURL = directory.appendingPathComponent("Scan.pdf")
        XCTAssertTrue(pdf.write(to: pdfURL))
        XCTAssertEqual(try DocumentTextRecognition.pdfText(at: pdfURL, recognizeScanned: false), [""])
        let second = try XCTUnwrap(PDFPage(image: image))
        pdf.insert(second, at: 1)
        XCTAssertTrue(pdf.write(to: pdfURL))
        var visited: [Int] = []
        try DocumentTextRecognition.visitPDFText(at: pdfURL) { index, text, _ in
            visited.append(index)
            XCTAssertTrue(text.contains("invoice 42"))
            return false
        }
        XCTAssertEqual(visited, [0])
        var ready: [String?] = []
        try DocumentTextRecognition.visitReadyPDFText(at: pdfURL) { _, text, _ in ready.append(text); return true }
        XCTAssertEqual(ready.count, 2)
        XCTAssertEqual(ready.first??.contains("invoice 42"), true, "A stopped search keeps the pages it recognized")
        XCTAssertEqual(ready.last, .some(nil), "Page 2 was never recognized")
        let scanned = try DocumentTextRecognition.scannedPDFPages(at: pdfURL)
        XCTAssertNotNil(scanned[1], "An interrupted scan must not poison subsequent OCR")
        XCTAssertEqual(try DocumentTextRecognition.pdfText(at: pdfURL).count, 2)
        XCTAssertEqual(try DocumentTextRecognition.pdfText(at: pdfURL, recognizeScanned: false), ["", ""])
        let matches = try XCTUnwrap(scanned[0])
        XCTAssertTrue(matches.contains { $0.text.contains("invoice 42") && !$0.bounds.isEmpty })
        XCTAssertTrue(try DocumentTextRecognition.pdfPageText(at: 1, in: pdf).contains("invoice 42"))
        XCTAssertEqual(try DocumentTextRecognition.pdfPageText(at: 2, in: pdf), "")
        XCTAssertEqual(try DocumentTextRecognition.pdfPageText(at: -1, in: pdf), "")
    }

    func testChangedFileIsReadAgainAlsoThroughASymlink() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = directory.appendingPathComponent("Book.pdf")
        let link = directory.appendingPathComponent("Link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: book)
        for (day, words) in ["heron", "egret"].enumerated() {
            var box = CGRect(x: 0, y: 0, width: 300, height: 200)
            let context = try XCTUnwrap(CGContext(book as CFURL, mediaBox: &box, nil))
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 20, y: 100)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: words)), context)
            context.endPDFPage()
            context.closePDF()
            // The two versions have the same size, so only the date tells them apart.
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: Double(day) * 86_400)], ofItemAtPath: book.path
            )
            for url in [book, link] {
                XCTAssertTrue(try DocumentTextRecognition.pdfText(at: url).joined().contains(words), url.lastPathComponent)
            }
        }
    }
}
