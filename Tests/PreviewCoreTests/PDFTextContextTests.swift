import AppKit
import CoreText
import PDFKit
@testable import PreviewCore
import XCTest

final class PDFTextContextTests: XCTestCase {
    /// Pages read "Text of page N", with N counted from 1.
    private func makePDF(pages: Int) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        for page in 1...pages {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 20, y: 100)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: "Text of page \(page)", attributes: [.font: NSFont.systemFont(ofSize: 20)]
            )), context)
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    private func outline(_ entries: [(String, Int)], in document: PDFDocument) throws -> PDFOutline {
        let root = PDFOutline()
        for (position, (label, page)) in entries.enumerated() {
            let entry = PDFOutline()
            entry.label = label
            entry.destination = PDFDestination(page: try XCTUnwrap(document.page(at: page)), at: .zero)
            root.insertChild(entry, at: position)
        }
        return root
    }

    private func read(_ index: Int, _ document: PDFDocument, limit: Int) throws -> PDFTextContext {
        try XCTUnwrap(PDFTextContext.read(around: index, in: document, limit: limit))
    }

    func testShortDocumentIsReadWhole() throws {
        let document = try makePDF(pages: 5)
        document.outlineRoot = try outline([("One", 0), ("Two", 3)], in: document)
        let context = try read(4, document, limit: 10_000)
        XCTAssertEqual(context.scope, .document)
        XCTAssertEqual(context.pages, 0...4)
        XCTAssertTrue(context.text.hasPrefix("[Page 1]\nText of page 1\n\n[Page 2]"), context.text)
        XCTAssertNil(try PDFTextContext.read(around: 5, in: document, limit: 100))
    }

    func testLongDocumentIsReadByChapter() throws {
        let document = try makePDF(pages: 20)
        document.outlineRoot = try outline([("Intro", 0), ("The  Cell", 5), ("Genes", 10)], in: document)
        let context = try read(7, document, limit: 200)
        XCTAssertEqual(context.scope, .chapter("The Cell"))
        XCTAssertEqual(context.pages, 5...9)
        XCTAssertEqual(try read(19, document, limit: 300).pages, 10...19)
    }

    func testLoneTitleEntryIsNotAChapter() throws {
        let document = try makePDF(pages: 20)
        let root = try outline([("Whole Book", 0)], in: document)
        for (position, entry) in [("A", 0), ("B", 8)].enumerated() {
            root.child(at: 0)?.insertChild(try XCTUnwrap(outline([entry], in: document).child(at: 0)), at: position)
        }
        document.outlineRoot = root
        XCTAssertEqual(PDFTextContext.chapter(around: 3, in: document)?.title, "A")
        XCTAssertEqual(PDFTextContext.chapter(around: 3, in: document)?.pages, 0..<8)
    }

    func testTooLongChapterAndMissingOutlineTakeTheNearbyPages() throws {
        let document = try makePDF(pages: 30)
        let plain = try read(15, document, limit: 130)
        XCTAssertEqual(plain.scope, .pages)
        XCTAssertEqual(plain.pages, 14...17)
        XCTAssertLessThanOrEqual(plain.text.count, 130)

        document.outlineRoot = try outline([("A", 0), ("B", 14)], in: document)
        let chapter = try read(14, document, limit: 130)
        XCTAssertEqual(chapter.scope, .pages)
        XCTAssertEqual(chapter.pages.lowerBound, 14, "Never reaches into another chapter")
    }

    func testOutlineOfSingleSlidesIsIgnored() throws {
        let document = try makePDF(pages: 30)
        document.outlineRoot = try outline((0..<30).map { ("Slide \($0)", $0) }, in: document)
        XCTAssertGreaterThan(try read(15, document, limit: 130).pages.count, 1)
    }

    func testHugePageIsAlwaysTaken() throws {
        let document = try makePDF(pages: 3)
        XCTAssertEqual(try read(1, document, limit: 5).pages, 1...1)
        XCTAssertTrue(try read(1, document, limit: 5).text.contains("page 2"))
    }
}
