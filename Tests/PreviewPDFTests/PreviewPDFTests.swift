import AppKit
import CoreText
import PDFKit
import PreviewCore
@testable import PreviewPDF
import SwiftUI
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

    func testThumbnailsUseDocumentIdentityForInMemoryPDFs() throws {
        let first = PDFDocument()
        let second = PDFDocument()
        try engine.addPage(style: .blank, in: first)
        try engine.addPage(style: .grid, in: second)

        let blank = try XCTUnwrap(engine.thumbnail(for: first, pageIndex: 0))
        let graph = try XCTUnwrap(engine.thumbnail(for: second, pageIndex: 0))
        XCTAssertFalse(blank === graph)
        XCTAssertTrue(blank === engine.thumbnail(for: first, pageIndex: 0))

        engine.clearThumbnailCache()
        XCTAssertFalse(blank === engine.thumbnail(for: first, pageIndex: 0))
    }

    func testAddStyledPagesRotateDeleteAndSave() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        try engine.addPage(style: .ruled, in: doc)
        try engine.addPage(style: .grid, in: doc)
        XCTAssertEqual(doc.pageCount, 3)

        engine.rotatePages([try XCTUnwrap(doc.page(at: 1))], by: 90, in: doc)
        XCTAssertEqual(doc.page(at: 1)?.rotation, 90)

        _ = try engine.deletePages([try XCTUnwrap(doc.page(at: 2))], in: doc)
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

    func testUnderlineAndStrikethroughUseBlackRegardlessOfHighlightColor() throws {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 300, height: 200)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x: 40, y: 90)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Select this text")), context)
        context.endPDFPage()
        context.closePDF()

        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        let selection = try XCTUnwrap(document.selectionForEntireDocument)
        let black = NSColor.black.usingColorSpace(.deviceRGB)
        for subtype: PDFAnnotationSubtype in [.underline, .strikeOut] {
            let annotations = engine.addMarkup(subtype: subtype, for: selection, color: .pink, in: document)
            XCTAssertFalse(annotations.isEmpty)
            for annotation in annotations {
                XCTAssertEqual(annotation.color.usingColorSpace(.deviceRGB), black)
                if subtype == .strikeOut {
                    let points = try XCTUnwrap(annotation.quadrilateralPoints).map(\.pointValue)
                    let strikeoutLift = min(3.0, annotation.bounds.height * 0.12)
                    let quadBottom = strikeoutLift
                    let quadTop = annotation.bounds.height
                    let expectedPoints = [
                        CGPoint(x: 0, y: quadTop),
                        CGPoint(x: annotation.bounds.width, y: quadTop),
                        CGPoint(x: 0, y: quadBottom),
                        CGPoint(x: annotation.bounds.width, y: quadBottom)
                    ]
                    XCTAssertEqual(points.count, expectedPoints.count)
                    for (point, expectedPoint) in zip(points, expectedPoints) {
                        XCTAssertEqual(point.x, expectedPoint.x, accuracy: 0.0001)
                        XCTAssertEqual(point.y, expectedPoint.y, accuracy: 0.0001)
                    }
                    let midpointY = (quadBottom + quadTop) * 0.5
                    XCTAssertGreaterThanOrEqual(midpointY, annotation.bounds.height * 0.5)
                }
            }
        }

        let highlights = engine.addMarkup(subtype: .highlight, for: selection, color: .pink, in: document)
        XCTAssertFalse(highlights.isEmpty)
        for annotation in highlights {
            XCTAssertEqual(annotation.color.usingColorSpace(.deviceRGB), PDFHighlightColor.pink.nsColor.usingColorSpace(.deviceRGB))
        }
    }

    func testArmedMarkupInteractionModeMappings() {
        XCTAssertEqual(PDFInteractionMode.highlight.markupSubtype, .highlight)
        XCTAssertEqual(PDFInteractionMode.underline.markupSubtype, .underline)
        XCTAssertEqual(PDFInteractionMode.strikeOut.markupSubtype, .strikeOut)
        XCTAssertNil(PDFInteractionMode.browse.markupSubtype)
        XCTAssertNil(PDFInteractionMode.ink.markupSubtype)
    }

    @MainActor
    func testFitHeightOnOpenKeepsTheConfiguredContinuousLayout() throws {
        for (size, layout): (CGSize, PDFDisplayMode) in [
            (CGSize(width: 612, height: 792), .singlePageContinuous),
            (CGSize(width: 792, height: 612), .twoUpContinuous)
        ] {
            let document = PDFDocument()
            for index in 0..<4 {
                let page = PDFPage()
                page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
                document.insert(page, at: index)
            }
            var mode = TabZoomMode.fitWidth
            let opened = expectation(description: "Applied open zoom for \(layout)")
            var canvas = PDFCanvasView(
                document: document,
                currentPageIndex: .constant(0),
                zoomScale: .constant(1),
                zoomMode: Binding(get: { mode }, set: { mode = $0 }),
                displayMode: layout,
                openZoom: (.fitHeight, .fitHeight),
                onOpenZoomApplied: { opened.fulfill() }
            )
            let coordinator = canvas.makeCoordinator()
            let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 1_600, height: 500))
            pdfView.document = document
            coordinator.needsOpenZoom = true
            coordinator.applyOpenZoomIfNeeded(to: pdfView)

            XCTAssertEqual(pdfView.displayMode, layout)
            let initialMetrics = try XCTUnwrap(coordinator.computeFitMetrics(for: pdfView))
            XCTAssertEqual(Double(pdfView.scaleFactor), initialMetrics.fitHeightScale, accuracy: 0.002)
            wait(for: [opened], timeout: 1)
            XCTAssertTrue(mode.isFitMode)

            canvas.openZoom = nil
            coordinator.parent = canvas
            pdfView.frame.size.height = 380
            coordinator.updateReadingLayout(for: mode, in: pdfView)
            coordinator.applyAutoFitIfNeeded(to: pdfView, animated: false)
            XCTAssertEqual(pdfView.displayMode, layout)
            XCTAssertLessThan(Double(pdfView.scaleFactor), initialMetrics.fitHeightScale)
        }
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

    @MainActor
    func testLayoutPickedInTheContextMenuSurvivesLaterUpdates() throws {
        let document = PDFDocument()
        for index in 0..<6 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            document.insert(page, at: index)
        }
        var pageIndex = 0
        var scale = 1.0
        var reported: [PDFDisplayMode] = []
        var canvas = PDFCanvasView(
            document: document,
            currentPageIndex: Binding(get: { pageIndex }, set: { pageIndex = $0 }),
            zoomScale: Binding(get: { scale }, set: { scale = $0 }),
            zoomMode: .constant(.fitWidth),
            displayMode: .singlePageContinuous,
            onDisplayModeChanged: { reported.append($0) }
        )
        let coordinator = canvas.makeCoordinator()
        let view = coordinator.makePDFView()
        defer { coordinator.tearDown(view) }
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        coordinator.update(view, from: canvas)

        // A layout the app sets itself, as the shortcuts do, is not reported back.
        canvas.displayMode = .singlePage
        coordinator.update(view, from: canvas)
        XCTAssertEqual(view.displayMode, .singlePage)
        XCTAssertTrue(reported.isEmpty)

        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 400, y: 300), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        // PDFKit translates the titles, so the items are found by their actions.
        let layouts: [(action: String, mode: PDFDisplayMode)] = [
            ("_setDoublePage:", .twoUp),
            ("_setSinglePageScrolling:", .singlePageContinuous),
            ("_setDoublePageScrolling:", .twoUpContinuous),
            ("_setSinglePage:", .singlePage)
        ]
        for (index, layout) in layouts.enumerated() {
            let item = try XCTUnwrap(view.menu(for: click)?.items.first { $0.action == Selector(layout.action) })
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
            XCTAssertEqual(reported.last, layout.mode)
            canvas.displayMode = try XCTUnwrap(reported.last)
            coordinator.update(view, from: canvas)

            // Moving to another page updates the canvas again, which used to restore the old layout.
            pageIndex = index + 1
            coordinator.update(view, from: canvas)
            XCTAssertEqual(view.displayMode, layout.mode)
            let metrics = try XCTUnwrap(coordinator.computeFitMetrics(for: view))
            XCTAssertEqual(Double(view.scaleFactor), metrics.fitWidthScale, accuracy: 0.002, "\(layout.action) is refitted")
        }
        XCTAssertEqual(reported, layouts.map(\.mode))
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

    func testFreeTextStylingAndAnnotationCollection() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)

        var style = TextBoxStyle()
        style.font = .monospacedSystemFont(ofSize: 20, weight: .bold)
        style.alignment = .center
        style.textColor = .blue
        style.fill = .yellow
        let freeText = try engine.addFreeText(
            "Line 1\nLine 2\nLine 3",
            bounds: CGRect(x: 80, y: 500, width: 200, height: 30),
            onPageAt: 0, in: doc, style: style
        )
        XCTAssertEqual(freeText.contents, "Line 1\nLine 2\nLine 3")
        XCTAssertEqual(freeText.alignment, .center)
        XCTAssertEqual(freeText.font?.pointSize, 20)
        XCTAssertNotNil(freeText.interiorColor)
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

    @MainActor
    func testLiveResizeGatesScaleUpdatesAndCommitsOnDidEnd() throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, size: CGSize(width: 600, height: 800), at: 0, in: doc)

        var currentPage = 0
        var zoomScale = 1.0
        var zoomMode = TabZoomMode.fitWidth
        var fitMetricsCallbacks = 0

        let canvas = PDFCanvasView(
            document: doc,
            currentPageIndex: Binding(get: { currentPage }, set: { currentPage = $0 }),
            zoomScale: Binding(get: { zoomScale }, set: { zoomScale = $0 }),
            zoomMode: Binding(get: { zoomMode }, set: { zoomMode = $0 }),
            onFitMetricsChanged: { _ in fitMetricsCallbacks += 1 }
        )
        let coordinator = canvas.makeCoordinator()
        let pdfView = coordinator.makePDFView()
        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 800),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        hostWindow.isReleasedWhenClosed = false
        hostWindow.contentView = pdfView
        pdfView.frame = NSRect(x: 0, y: 0, width: 700, height: 800)
        coordinator.update(pdfView, from: canvas)
        let initialScale = pdfView.scaleFactor

        // Start divider/window live resize
        NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeWillStart, object: hostWindow)
        XCTAssertTrue(coordinator.isLiveResizing)

        fitMetricsCallbacks = 0
        pdfView.setFrameSize(NSSize(width: 900, height: 800))
        NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: pdfView)
        XCTAssertEqual(Double(pdfView.scaleFactor), Double(initialScale), accuracy: 0.001)
        XCTAssertEqual(fitMetricsCallbacks, 0)

        // End live resize commits crisp new scale
        NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeDidEnd, object: hostWindow)
        XCTAssertFalse(coordinator.isLiveResizing)
        XCTAssertGreaterThan(pdfView.scaleFactor, initialScale)
    }
}
