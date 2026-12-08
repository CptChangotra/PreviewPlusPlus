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

    func testArmedMarkupInteractionModeMappings() {
        XCTAssertEqual(PDFInteractionMode.highlight.markupSubtype, .highlight)
        XCTAssertEqual(PDFInteractionMode.underline.markupSubtype, .underline)
        XCTAssertEqual(PDFInteractionMode.strikeOut.markupSubtype, .strikeOut)
        XCTAssertNil(PDFInteractionMode.browse.markupSubtype)
        XCTAssertNil(PDFInteractionMode.ink.markupSubtype)
    }

    @MainActor
    func testFitPageFitsMixedPageSpreadsAndRestoresContinuousLayout() async throws {
        let document = PDFDocument()
        let widePage = PDFPage()
        widePage.setBounds(CGRect(x: 0, y: 0, width: 840, height: 500), for: .mediaBox)
        let tallPage = PDFPage()
        tallPage.setBounds(CGRect(x: 0, y: 0, width: 4_000, height: 8_000), for: .mediaBox)
        document.insert(widePage, at: 0)
        document.insert(tallPage, at: 1)

        let canvas = PDFCanvasView(
            document: document,
            currentPageIndex: .constant(1),
            zoomScale: .constant(1),
            zoomMode: .constant(.fitPage),
            displayMode: .twoUpContinuous
        )
        let coordinator = canvas.makeCoordinator()
        let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 820, height: 600))
        pdfView.displayMode = .twoUpContinuous
        pdfView.document = document
        pdfView.go(to: tallPage)

        coordinator.applyFit(mode: .fitPage, to: pdfView)
        pdfView.layoutDocumentView()

        XCTAssertEqual(pdfView.displayMode, .twoUp)
        XCTAssertTrue(pdfView.currentPage === tallPage)
        XCTAssertLessThan(pdfView.scaleFactor, AutoFitCalculator.minScale)
        for size in [pdfView.frame.size, CGSize(width: 420, height: 360)] {
            pdfView.setFrameSize(size)
            coordinator.applyAutoFitIfNeeded(to: pdfView, animated: false)
            pdfView.layoutDocumentView()
            for page in [widePage, tallPage] {
                let pageRect = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
                XCTAssertTrue(pdfView.bounds.contains(pageRect), "Page \(document.index(for: page)) outside the viewport: \(pageRect)")
            }
        }

        coordinator.applyFit(mode: .fitWidth, to: pdfView)
        XCTAssertEqual(pdfView.displayMode, .twoUpContinuous)
        XCTAssertEqual(pdfView.minScaleFactor, AutoFitCalculator.minScale)
        XCTAssertTrue(pdfView.currentPage === tallPage)
    }

    func testNativeShapesRoundTripAndFlattenedCopyLeavesOriginalAlone() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        let page = try XCTUnwrap(doc.page(at: 0))
        for (index, shape) in PDFShape.allCases.enumerated() {
            let x = 70 + index * 75
            engine.addShape(shape, from: CGPoint(x: x, y: 120), to: CGPoint(x: x + 40, y: 170), on: page, color: .systemBlue)
        }
        let source = tempDir.appendingPathComponent("editable.pdf")
        try engine.save(doc, to: source)
        let reopened = try engine.openDocument(at: source)
        let annotations = try XCTUnwrap(reopened.page(at: 0)?.annotations)
        XCTAssertEqual(annotations.map { $0.type ?? "" }, ["Square", "Circle", "Line", "Line"])
        XCTAssertEqual(annotations.last?.endLineStyle, .openArrow)
        XCTAssertEqual(annotations.last?.endPoint, CGPoint(x: 50, y: 60))

        let before = try Data(contentsOf: source)
        let flattened = tempDir.appendingPathComponent("flattened.pdf")
        try engine.save(reopened, to: flattened, flattenAnnotations: true)
        let flattenedDoc = try engine.openDocument(at: flattened)
        XCTAssertEqual(flattenedDoc.page(at: 0)?.annotations.count, 0)
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    func testInkHitTestUsesTheStrokeAndIgnoresOtherAnnotationTypes() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        let page = try XCTUnwrap(doc.page(at: 0))
        let point = CGPoint(x: 100, y: 100)
        let stroke = try engine.addInkStroke(points: [CGPoint(x: 75, y: 75), CGPoint(x: 125, y: 125)], onPageAt: 0, in: doc)
        engine.addShape(.rectangle, from: CGPoint(x: 50, y: 50), to: CGPoint(x: 140, y: 140), on: page, color: .systemBlue)
        XCTAssertTrue(engine.inkAnnotation(at: point, on: page) === stroke)
        XCTAssertNil(engine.inkAnnotation(at: CGPoint(x: 80, y: 120), on: page))
    }

    func testFreeTextStylingAndAnnotationCollection() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)

        let freeText = try engine.addFreeText(
            "Initial",
            bounds: CGRect(x: 80, y: 500, width: 200, height: 30),
            onPageAt: 0,
            in: doc
        )
        let style = PDFFreeTextStyle(
            fontFamily: .mono,
            fontSize: 20,
            isBold: true,
            isItalic: true,
            alignment: .center,
            textColor: .blue,
            hasBackgroundFill: true
        )
        style.apply(to: freeText, text: "Line 1\nLine 2\nLine 3")
        XCTAssertEqual(freeText.contents, "Line 1\nLine 2\nLine 3")
        XCTAssertEqual(freeText.alignment, .center)
        XCTAssertEqual(freeText.font?.pointSize, 20)
        XCTAssertGreaterThan(freeText.color.alphaComponent, 0.5)
        XCTAssertGreaterThan(freeText.bounds.height, 40)

        try engine.addStickyNote(text: "Remember proof", at: CGPoint(x: 150, y: 400), onPageAt: 0, in: doc)
        let collected = engine.collectAnnotations(in: doc)
        XCTAssertEqual(collected.count, 2)
        XCTAssertTrue(collected.contains { $0.kindLabel == "Text Box" && $0.excerpt.contains("Line 1") })
        XCTAssertTrue(collected.contains { $0.kindLabel == "Sticky Note" && $0.excerpt == "Remember proof" })
    }

    func testHighlightColorSteppingWrapsAndAppliesToInkAndStickyNotes() throws {
        // Stepping forward wraps cleanly across all highlight colors (Option+Down)
        XCTAssertEqual(PDFHighlightColor.yellow.stepped(by: 1), .green)
        XCTAssertEqual(PDFHighlightColor.pink.stepped(by: 1), .yellow)
        // Stepping backward wraps cleanly (Option+Up)
        XCTAssertEqual(PDFHighlightColor.yellow.stepped(by: -1), .pink)
        XCTAssertEqual(PDFHighlightColor.blue.stepped(by: -1), .green)

        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)

        let stroke = try engine.addInkStroke(
            points: [CGPoint(x: 50, y: 50), CGPoint(x: 120, y: 90)],
            onPageAt: 0,
            in: doc,
            color: PDFHighlightColor.pink.solidNSColor
        )
        let note = try engine.addStickyNote(
            text: "Pink note",
            at: CGPoint(x: 140, y: 200),
            onPageAt: 0,
            in: doc,
            color: PDFHighlightColor.green.solidNSColor
        )
        XCTAssertEqual(stroke.color, PDFHighlightColor.pink.solidNSColor)
        XCTAssertEqual(note.color, PDFHighlightColor.green.solidNSColor)
    }

    func testZoomCrossoverSnapsToFitWidthAndFitHeight() {
        let metrics = PDFZoomFitMetrics(fitWidthScale: 1.18, fitHeightScale: 0.84)

        // Zooming in from 0.70 by +0.25 would reach 0.95, crossing fitHeight (0.84) -> snaps to 0.84
        let snapHeight = PDFZoomSnapCalculator.nextScale(
            currentScale: 0.70,
            delta: 0.25,
            fitMetrics: metrics
        )
        XCTAssertEqual(snapHeight.scale, 0.84, accuracy: 0.001)
        XCTAssertEqual(snapHeight.snappedTo, .fitHeight)

        // Next zoom in from 0.84 moves cleanly past (no sticky loop), reaching 1.09 without crossing 1.18
        let pastHeight = PDFZoomSnapCalculator.nextScale(
            currentScale: 0.84,
            delta: 0.25,
            fitMetrics: metrics
        )
        XCTAssertEqual(pastHeight.scale, 1.09, accuracy: 0.001)
        XCTAssertNil(pastHeight.snappedTo)

        // Next zoom in from 1.09 crosses fitWidth (1.18) -> snaps to 1.18
        let snapWidth = PDFZoomSnapCalculator.nextScale(
            currentScale: 1.09,
            delta: 0.25,
            fitMetrics: metrics
        )
        XCTAssertEqual(snapWidth.scale, 1.18, accuracy: 0.001)
        XCTAssertEqual(snapWidth.snappedTo, .fitWidth)

        // Zooming out from 1.30 by -0.25 crosses fitWidth (1.18) -> snaps back to 1.18
        let snapWidthOut = PDFZoomSnapCalculator.nextScale(
            currentScale: 1.30,
            delta: -0.25,
            fitMetrics: metrics
        )
        XCTAssertEqual(snapWidthOut.scale, 1.18, accuracy: 0.001)
        XCTAssertEqual(snapWidthOut.snappedTo, .fitWidth)
    }

    func testMovableAnnotationHitTestingAndCrossPageRepositioning() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, size: CGSize(width: 612, height: 792), at: 0, in: doc)
        try engine.addPage(style: .blank, size: CGSize(width: 612, height: 792), at: 1, in: doc)
        let page0 = try XCTUnwrap(doc.page(at: 0))
        let page1 = try XCTUnwrap(doc.page(at: 1))

        let note = try engine.addStickyNote(text: "Move me", at: CGPoint(x: 120, y: 200), onPageAt: 0, in: doc)
        let textBox = try engine.addFreeText(
            "Box",
            bounds: CGRect(x: 200, y: 320, width: 140, height: 32),
            onPageAt: 0,
            in: doc
        )
        let stroke = try engine.addInkStroke(
            points: [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 50)],
            onPageAt: 0,
            in: doc
        )
        let rect = engine.addShape(
            .rectangle,
            from: CGPoint(x: 300, y: 400),
            to: CGPoint(x: 450, y: 520),
            on: page0,
            color: .systemBlue
        )

        // Sticky note & FreeText hit inside bounds
        XCTAssertTrue(PDFDocumentEngine.movableAnnotation(at: CGPoint(x: 120, y: 200), on: page0) === note)
        XCTAssertTrue(PDFDocumentEngine.movableAnnotation(at: CGPoint(x: 250, y: 335), on: page0) === textBox)
        // Ink hits along stroke
        XCTAssertTrue(PDFDocumentEngine.movableAnnotation(at: CGPoint(x: 100, y: 50), on: page0) === stroke)
        // Large rectangle hits near border, NOT deep inside interior (so text selection inside still works)
        XCTAssertTrue(PDFDocumentEngine.movableAnnotation(at: CGPoint(x: 300, y: 460), on: page0) === rect)
        XCTAssertNil(PDFDocumentEngine.movableAnnotation(at: CGPoint(x: 375, y: 460), on: page0))

        // Clamping keeps dragged annotation inside page bounds
        let clamped = PDFDocumentEngine.clampedBounds(
            for: note.bounds.size,
            origin: CGPoint(x: 900, y: -40),
            inside: page0.bounds(for: .mediaBox)
        )
        XCTAssertEqual(clamped.maxX, 612, accuracy: 0.1)
        XCTAssertEqual(clamped.minY, 0, accuracy: 0.1)

        // Cross-page move transfers annotation from page 0 to page 1 with updated bounds
        let targetBounds = CGRect(x: 180, y: 260, width: note.bounds.width, height: note.bounds.height)
        engine.moveAnnotation(note, from: page0, to: page1, newBounds: targetBounds)
        XCTAssertFalse(page0.annotations.contains(note))
        XCTAssertTrue(page1.annotations.contains(note))
        XCTAssertEqual(note.bounds, targetBounds)
    }
}
