import AppKit
import PDFKit
import PreviewCore
@testable import PreviewPDF
import XCTest

final class PreviewPDFTests: XCTestCase {
    private var tempDir: URL!
    private let engine = PDFDocumentEngine()

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewPDFTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeTestImage(size: CGSize = CGSize(width: 64, height: 48)) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(origin: .zero, size: size).fill()
        img.unlockFocus()
        return img
    }

    func testAddStyledPagesRotateDeleteAndSave() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        try engine.addPage(style: .ruled, in: doc)
        try engine.addPage(style: .grid, in: doc)
        XCTAssertEqual(doc.pageCount, 3)

        try engine.rotatePage(at: 1, by: 90, in: doc)
        XCTAssertEqual(doc.page(at: 1)?.rotation, 90)

        try engine.deletePage(at: 2, in: doc)
        XCTAssertEqual(doc.pageCount, 2)

        let outURL = tempDir.appendingPathComponent("styled.pdf")
        try engine.save(doc, to: outURL)

        let reopened = try engine.openDocument(at: outURL)
        XCTAssertEqual(reopened.pageCount, 2)
        XCTAssertEqual(reopened.page(at: 1)?.rotation, 90)
    }

    func testMergeAndSlideInPages() throws {
        let target = PDFDocument()
        try engine.addPage(style: .blank, in: target)
        try engine.addPage(style: .blank, in: target)

        let source = PDFDocument()
        try engine.addPage(style: .ruled, in: source)
        try engine.addPage(style: .grid, in: source)
        try engine.addPage(style: .blank, in: source)

        let slidCount = engine.slideInPages(from: source, pageIndices: IndexSet([0, 2]), into: target, at: 1)
        XCTAssertEqual(slidCount, 2)
        XCTAssertEqual(target.pageCount, 4)

        let mergedCount = engine.merge(document: source, into: target)
        XCTAssertEqual(mergedCount, 3)
        XCTAssertEqual(target.pageCount, 7)
    }

    func testEmbedImageAndSignatureAndAnnotations() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)

        try engine.addStickyNote(text: "Review theorem 3", at: CGPoint(x: 120, y: 600), onPageAt: 0, in: doc)
        try engine.addFreeText("Important formula", bounds: CGRect(x: 100, y: 500, width: 160, height: 30), onPageAt: 0, in: doc)
        try engine.addInkStroke(points: [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 120)], onPageAt: 0, in: doc)
        let initialCount = doc.page(at: 0)?.annotations.count ?? 0
        XCTAssertGreaterThanOrEqual(initialCount, 3)

        let img = makeTestImage()
        try engine.embedImage(img, onPageAt: 0, pageRect: CGRect(x: 200, y: 200, width: 120, height: 90), in: doc)
        // Annotations must be preserved after image compositing
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, initialCount)

        guard let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return XCTFail("Failed to build PNG data")
        }
        let signature = SavedSignature(name: "TestSig", pngData: png)
        try engine.embedSignature(signature, onPageAt: 0, pageRect: CGRect(x: 320, y: 100, width: 140, height: 60), in: doc)

        let outURL = tempDir.appendingPathComponent("annotated_signed.pdf")
        try engine.save(doc, to: outURL)

        let reloaded = try engine.openDocument(at: outURL)
        XCTAssertEqual(reloaded.pageCount, 1)
        let reloadedTypes = Set(reloaded.page(at: 0)?.annotations.compactMap(\.type) ?? [])
        XCTAssertTrue(reloadedTypes.contains("Text"))
        XCTAssertTrue(reloadedTypes.contains("FreeText"))
        XCTAssertTrue(reloadedTypes.contains("Ink"))
        XCTAssertNotNil(engine.thumbnail(for: reloaded, pageIndex: 0))
    }
}
