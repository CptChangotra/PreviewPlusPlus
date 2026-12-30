import AppKit
import PDFKit
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class PDFInkEraserTests: XCTestCase {
    private func makeDocument(pageCount: Int = 1) throws -> PDFDocument {
        let doc = PDFDocument()
        let engine = PDFDocumentEngine()
        for _ in 0..<pageCount {
            try engine.addPage(style: .blank, in: doc)
        }
        return doc
    }

    private func makeTestCGImage(width: Int = 64, height: Int = 64) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.6).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    // MARK: - SPEC-eraser Acceptance Criteria

    func testStrokeModeHitTestSelectsMiddleOrTopmostAndIgnoresNonInk() throws {
        let doc = try makeDocument()
        let engine = PDFDocumentEngine()
        let page = try XCTUnwrap(doc.page(at: 0))

        // Add non-ink annotations overlapping the area
        let highlight = PDFAnnotation(bounds: CGRect(x: 40, y: 90, width: 120, height: 40), forType: .highlight, withProperties: nil)
        page.addAnnotation(highlight)
        _ = try engine.addStickyNote(text: "Note", at: CGPoint(x: 100, y: 110), onPageAt: 0, in: doc)
        _ = try engine.addFreeText("Box", bounds: CGRect(x: 80, y: 95, width: 60, height: 30), onPageAt: 0, in: doc)

        // Add 3 separate horizontal ink strokes
        let s1 = try engine.addInkStroke(points: [CGPoint(x: 50, y: 100), CGPoint(x: 200, y: 100)], onPageAt: 0, in: doc, color: .systemRed, lineWidth: 3)
        let s2 = try engine.addInkStroke(points: [CGPoint(x: 50, y: 140), CGPoint(x: 200, y: 140)], onPageAt: 0, in: doc, color: .systemGreen, lineWidth: 3)
        let s3 = try engine.addInkStroke(points: [CGPoint(x: 50, y: 180), CGPoint(x: 200, y: 180)], onPageAt: 0, in: doc, color: .systemBlue, lineWidth: 3)

        // Click on middle stroke -> hits only s2
        let hitMiddle = PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 120, y: 140), on: page, tolerance: 6)
        XCTAssertTrue(hitMiddle === s2)

        // Click on empty area (even over non-ink highlight/note/textbox) -> nil
        let hitEmpty = PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 100, y: 118), on: page, tolerance: 6)
        XCTAssertNil(hitEmpty)

        // Add an overlapping stroke on top of s1 -> topmost is returned
        let sTop = try engine.addInkStroke(points: [CGPoint(x: 50, y: 100), CGPoint(x: 200, y: 100)], onPageAt: 0, in: doc, color: .systemPurple, lineWidth: 3)
        let hitOverlapping = PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 120, y: 100), on: page, tolerance: 6)
        XCTAssertTrue(hitOverlapping === sTop)
        XCTAssertFalse(hitOverlapping === s1)
        XCTAssertTrue(page.annotations.contains(s3))
    }

    func testPartialEraseSplitsStrokePreservingColorWidthOpacityAndZOrder() throws {
        let doc = try makeDocument()
        let engine = PDFDocumentEngine()
        let page = try XCTUnwrap(doc.page(at: 0))

        let color = NSColor(calibratedRed: 0.85, green: 0.2, blue: 0.4, alpha: 0.72)
        let under = try engine.addInkStroke(points: [CGPoint(x: 40, y: 200), CGPoint(x: 240, y: 200)], onPageAt: 0, in: doc, color: .systemGray, lineWidth: 2)
        let target = try engine.addInkStroke(points: [CGPoint(x: 40, y: 300), CGPoint(x: 240, y: 300)], onPageAt: 0, in: doc, color: color, lineWidth: 5)
        let over = try engine.addInkStroke(points: [CGPoint(x: 40, y: 400), CGPoint(x: 240, y: 400)], onPageAt: 0, in: doc, color: .systemBlue, lineWidth: 2)

        let polylines = PDFInkEraser.polylines(from: target)
        XCTAssertEqual(polylines.count, 1)

        // Erase across the middle at x=140, y=300 with effective radius = 10
        let (fragments, modified) = PDFInkEraser.subtractCircle(center: CGPoint(x: 140, y: 300), radius: 10, from: polylines[0])
        XCTAssertTrue(modified)
        XCTAssertEqual(fragments.count, 2)

        let replacements = fragments.compactMap { PDFInkEraser.makeInkAnnotation(from: $0, copyingStyleFrom: target) }
        XCTAssertEqual(replacements.count, 2)
        PDFInkEraser.replaceAnnotationPreservingZOrder(target, with: replacements, on: page)

        // Check z-order: under, frag0, frag1, over
        XCTAssertEqual(page.annotations.count, 4)
        XCTAssertTrue(page.annotations[0] === under)
        XCTAssertTrue(page.annotations[1] === replacements[0])
        XCTAssertTrue(page.annotations[2] === replacements[1])
        XCTAssertTrue(page.annotations[3] === over)

        // Check preserved style on fragments
        for frag in replacements {
            XCTAssertEqual(frag.type, "Ink")
            XCTAssertEqual(frag.border?.lineWidth ?? 0, 5, accuracy: 0.01)
            XCTAssertEqual(frag.color.alphaComponent, 0.72, accuracy: 0.01)
        }

        // Save & reopen round-trip: erased middle stays gone, 2 vector fragments remain
        let data = try XCTUnwrap(doc.dataRepresentation())
        let reopened = try XCTUnwrap(PDFDocument(data: data))
        let reopenedPage = try XCTUnwrap(reopened.page(at: 0))
        let reopenedInks = reopenedPage.annotations.filter { $0.type == "Ink" }
        XCTAssertEqual(reopenedInks.count, 4)
        XCTAssertNil(PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 140, y: 300), on: reopenedPage, tolerance: 2))
        XCTAssertNotNil(PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 80, y: 300), on: reopenedPage, tolerance: 2))
        XCTAssertNotNil(PDFInkEraser.hitTestTopmostInk(at: CGPoint(x: 200, y: 300), on: reopenedPage, tolerance: 2))
    }

    func testPartialEraseDropsFragmentsShorterThan2Pt() {
        // Stroke of length 20 from x=0 to x=20. Circle centered at x=10.5 with radius=9.0
        // leaves [0, 1.5] (length 1.5 < 2.0 -> dropped) and [19.5, 20.0] (length 0.5 < 2.0 -> dropped).
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0)]
        let (fragments, modified) = PDFInkEraser.subtractCircle(center: CGPoint(x: 10.5, y: 0), radius: 9.0, from: line)
        XCTAssertTrue(modified)
        XCTAssertTrue(fragments.isEmpty)
    }

    func testFastDiagonalDragSamplingSkipsNoCrossedStroke() throws {
        let doc = try makeDocument()
        let engine = PDFDocumentEngine()
        let page = try XCTUnwrap(doc.page(at: 0))

        // 10 parallel vertical strokes spaced 25pt apart
        var strokes: [PDFAnnotation] = []
        for i in 0..<10 {
            let x = CGFloat(50 + i * 25)
            strokes.append(try engine.addInkStroke(points: [CGPoint(x: x, y: 50), CGPoint(x: x, y: 400)], onPageAt: 0, in: doc))
        }

        // Single fast diagonal drag from (20, 60) to (320, 380)
        let samples = PDFInkEraser.samplePoints(from: CGPoint(x: 20, y: 60), to: CGPoint(x: 320, y: 380), maxSpacing: 2.0)
        XCTAssertGreaterThan(samples.count, 150)

        var hitSet = Set<ObjectIdentifier>()
        for pt in samples {
            if let hit = PDFInkEraser.hitTestTopmostInk(at: pt, on: page, tolerance: 6.0) {
                hitSet.insert(ObjectIdentifier(hit))
            }
        }
        XCTAssertEqual(hitSet.count, 10)
    }

    func testEraserSizePreferencePersistsAndClamps() {
        let suiteName = "PreviewPlusPlus.EraserPrefTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(PDFEraserPreferences.loadSize(defaults: defaults), 16.0)
        PDFEraserPreferences.saveSize(32.0, defaults: defaults)
        XCTAssertEqual(PDFEraserPreferences.loadSize(defaults: defaults), 32.0)
        PDFEraserPreferences.saveSize(200.0, defaults: defaults)
        XCTAssertEqual(PDFEraserPreferences.loadSize(defaults: defaults), 60.0)
        PDFEraserPreferences.saveSize(1.0, defaults: defaults)
        XCTAssertEqual(PDFEraserPreferences.loadSize(defaults: defaults), 4.0)
    }

    func testPerformance500Strokes5000SampledPoints() throws {
        let doc = try makeDocument()
        let engine = PDFDocumentEngine()
        let page = try XCTUnwrap(doc.page(at: 0))

        for i in 0..<500 {
            let y = CGFloat(20 + (i % 250) * 3)
            let xOffset = CGFloat((i / 250) * 260)
            _ = try engine.addInkStroke(
                points: [CGPoint(x: 20 + xOffset, y: y), CGPoint(x: 240 + xOffset, y: y)],
                onPageAt: 0,
                in: doc
            )
        }
        let cached = page.annotations.compactMap { PDFInkEraser.makeCachedStroke(for: $0) }
        XCTAssertEqual(cached.count, 500)

        let samples = PDFInkEraser.samplePoints(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 500, y: 780), maxSpacing: 0.25)
            + PDFInkEraser.samplePoints(from: CGPoint(x: 500, y: 0), to: CGPoint(x: 0, y: 780), maxSpacing: 0.25)
        XCTAssertGreaterThanOrEqual(samples.count, 5000)

        // The fastest of three passes, so a busy CI machine stalling one pass does not fail the test.
        var fastest = Double.infinity
        for _ in 0..<3 {
            let start = CFAbsoluteTimeGetCurrent()
            var hits = 0
            for stroke in cached {
                let expanded = stroke.bounds.insetBy(dx: -8, dy: -8)
                for pt in samples where expanded.contains(pt) {
                    if PDFInkEraser.polylines(stroke.polylines, hitBy: pt, threshold: 8) {
                        hits += 1
                        break
                    }
                }
            }
            fastest = min(fastest, CFAbsoluteTimeGetCurrent() - start)
            XCTAssertGreaterThan(hits, 0)
        }
        XCTAssertLessThan(fastest, 0.5, "Bbox pre-filtered 500-stroke / 5000-sample pass should complete rapidly")
    }

    // MARK: - SPEC-paste-fix Regression Tests

    func testDirtyViewRectUnionsOldAndNewBoundsWithMarginAtAllZoomsAndRotations() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))

        for rotation in [0, 90, 180, 270] {
            page.rotation = rotation
            for zoom in [0.25, 1.0, 4.0] as [CGFloat] {
                let prev = CGRect(x: 50, y: 60, width: 100, height: 80)
                let curr = CGRect(x: 180, y: 200, width: 100, height: 80)
                let margin: CGFloat = 52.0
                let dirty = InteractivePDFView.dirtyViewRect(
                    previousPageBounds: prev,
                    currentPageBounds: curr,
                    on: page,
                    convertRect: { rect, _ in
                        CGRect(x: rect.minX * zoom, y: rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
                    },
                    margin: margin
                )
                let prevView = CGRect(x: prev.minX * zoom, y: prev.minY * zoom, width: prev.width * zoom, height: prev.height * zoom)
                let currView = CGRect(x: curr.minX * zoom, y: curr.minY * zoom, width: curr.width * zoom, height: curr.height * zoom)
                XCTAssertTrue(dirty.contains(prevView.insetBy(dx: -8, dy: -8)))
                XCTAssertTrue(dirty.contains(currView.insetBy(dx: -8, dy: -8)))
            }
        }
    }

    func testCrossPageImageMoveCommitsAndUndoesCleanly() throws {
        let doc = try makeDocument(pageCount: 2)
        let page0 = try XCTUnwrap(doc.page(at: 0))
        let page1 = try XCTUnwrap(doc.page(at: 1))
        let controller = ImageObjectController()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let tabID = UUID()

        let cg = try makeTestCGImage()
        let payload = ImagePastePayload(
            data: Data(),
            format: .png,
            preferredExtension: "png",
            pixelWidth: 64,
            pixelHeight: 64,
            pointSize: CGSize(width: 64, height: 64),
            dpiX: 72,
            dpiY: 72,
            cgImage: cg,
            sourceURL: nil
        )
        let pasted = controller.paste(
            payloads: [payload],
            tabID: tabID,
            document: doc,
            pageIndex: 0,
            centerInPage: CGPoint(x: 200, y: 200),
            undoManager: undo,
            onChange: {}
        )
        let original = try XCTUnwrap(pasted.first)
        XCTAssertEqual(page0.annotations.count, 1)
        XCTAssertEqual(page1.annotations.count, 0)

        // Drag from page 0 to page 1
        XCTAssertTrue(controller.beginTransform(.move, annotation: original, tabID: tabID, document: doc))
        controller.updateDraft(on: page1) { draft in
            draft.pageIndex = 1
            draft.center = CGPoint(x: 300, y: 350)
        }
        let moved = controller.commit(document: doc, undoManager: undo, onChange: {})
        XCTAssertNotNil(moved)
        XCTAssertEqual(page0.annotations.count, 0)
        XCTAssertEqual(page1.annotations.count, 1)

        // Undo moves it back to page 0 cleanly
        undo.undo()
        XCTAssertEqual(page0.annotations.count, 1)
        XCTAssertEqual(page1.annotations.count, 0)

        // Redo moves it back to page 1 cleanly
        undo.redo()
        XCTAssertEqual(page0.annotations.count, 0)
        XCTAssertEqual(page1.annotations.count, 1)
    }

    func testPDFViewRendersZeroFragmentsAfterMovingCompiledImageStamp() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pdfView = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
        defer { pdfView.document = nil }
        defer { pdfView.document = nil }
        pdfView.autoScales = false
        pdfView.scaleFactor = 1.0
        pdfView.displayMode = .singlePage
        pdfView.document = doc

        let cg = try makeTestCGImage(width: 100, height: 100)
        let source = ImageObjectSource(cgImage: cg)
        let draft1 = ImageObjectDraft(
            image: source,
            size: CGSize(width: 100, height: 100),
            center: CGPoint(x: 150, y: 150),
            pageIndex: 0
        )
        let stamp1 = PDFImageStampStore.compileAnnotation(for: draft1, matching: page)
        page.addAnnotation(stamp1)
        pdfView.annotationsChanged(on: page)

        // Render page directly via PDFPage.draw(with:to:) to verify model state
        let bounds = page.bounds(for: .cropBox)
        func renderPagePixel(at pt: CGPoint) -> (r: UInt8, g: UInt8, b: UInt8) {
            let w = Int(bounds.width), h = Int(bounds.height)
            var data = [UInt8](repeating: 255, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(
                data: &data, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            page.draw(with: .cropBox, to: ctx)
            let px = min(max(0, Int(pt.x)), w - 1)
            let py = min(max(0, h - 1 - Int(pt.y)), h - 1)
            let offset = (py * w + px) * 4
            return (data[offset], data[offset + 1], data[offset + 2])
        }

        let beforeOld = renderPagePixel(at: CGPoint(x: 150, y: 150))
        XCTAssertLessThan(beforeOld.r, 180)

        page.removeAnnotation(stamp1)
        let draft2 = ImageObjectDraft(
            image: source,
            size: CGSize(width: 100, height: 100),
            center: CGPoint(x: 400, y: 400),
            pageIndex: 0
        )
        let stamp2 = PDFImageStampStore.compileAnnotation(for: draft2, matching: page)
        page.addAnnotation(stamp2)

        let afterOld = renderPagePixel(at: CGPoint(x: 150, y: 150))
        let afterNew = renderPagePixel(at: CGPoint(x: 400, y: 400))
        XCTAssertGreaterThan(afterOld.r, 240)
        XCTAssertLessThan(afterNew.r, 180)

        // Verify viewport-preserving PDFKit cache flush preserves scale and page without error
        pdfView.layoutSubtreeIfNeeded()
        pdfView.scaleFactor = 1.75
        pdfView.refreshPDFKitPageCachePreservingViewport()
        XCTAssertEqual(pdfView.scaleFactor, 1.75, accuracy: 0.01)
        XCTAssertTrue(pdfView.document === doc)
    }

    func testInteractivePDFViewDragKeepsDocumentViewAliveAndUpdatesDraftBeforeSwiftUISync() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let controller = ImageObjectController()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let tabID = UUID()

        let cg = try makeTestCGImage(width: 80, height: 80)
        let payload = ImagePastePayload(
            data: Data(),
            format: .png,
            preferredExtension: "png",
            pixelWidth: 80,
            pixelHeight: 80,
            pointSize: CGSize(width: 80, height: 80),
            dpiX: 72,
            dpiY: 72,
            cgImage: cg,
            sourceURL: nil
        )
        let pasted = controller.paste(
            payloads: [payload],
            tabID: tabID,
            document: doc,
            pageIndex: 0,
            centerInPage: CGPoint(x: 200, y: 200),
            undoManager: undo,
            onChange: {}
        )
        let stamp = try XCTUnwrap(pasted.first)

        var selectedAnn: PDFAnnotation? = stamp
        var canvasView = PDFCanvasView(
            document: doc,
            currentPageIndex: .constant(0),
            zoomScale: .constant(1.0),
            displayMode: .singlePage,
            selectedImageAnnotation: selectedAnn,
            imageObjectSession: nil,
            imageObjectPhase: .placed
        )
        canvasView.onImageObjectSelected = { ann in
            selectedAnn = ann
            controller.select(ann, in: tabID)
        }
        canvasView.onImageObjectTransformBegin = { kind, ann in
            _ = controller.beginTransform(kind, annotation: ann, tabID: tabID, document: doc)
        }
        canvasView.onImageObjectDraftUpdated = { draft, targetPage in
            controller.updateDraft(on: targetPage) { $0 = draft }
        }
        canvasView.onImageObjectCommit = {
            _ = controller.commit(document: doc, undoManager: undo, onChange: {})
        }
        canvasView.onImageObjectCancel = {
            controller.cancel()
        }

        let coordinator = canvasView.makeCoordinator()
        let pdfView = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
        defer { pdfView.document = nil }
        pdfView.coordinator = coordinator
        pdfView.autoScales = false
        pdfView.scaleFactor = 1.0
        pdfView.displayMode = .singlePage
        pdfView.document = doc
        pdfView.layoutSubtreeIfNeeded()

        let initialDocView = try XCTUnwrap(pdfView.documentView)
        let startViewPt = pdfView.convert(CGPoint(x: 200, y: 200), from: page)
        let downEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pdfView.convert(startViewPt, to: nil),
            modifierFlags: [],
            timestamp: 1.0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        XCTAssertTrue(pdfView.handleImageMouseDown(downEvent))
        // Crucially, documentView MUST NOT be replaced during mouseDown (would sever mouse tracking)
        XCTAssertTrue(pdfView.documentView === initialDocView)
        XCTAssertFalse(stamp.shouldDisplay)
        XCTAssertNotNil(pdfView.activeImageInteraction)

        // Simulate mouseDragged BEFORE SwiftUI pushes imageObjectSession back into coordinator.parent
        XCTAssertNil(coordinator.parent.imageObjectSession)
        let dragViewPt = pdfView.convert(CGPoint(x: 360, y: 420), from: page)
        let dragEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: pdfView.convert(dragViewPt, to: nil),
            modifierFlags: [],
            timestamp: 1.1,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1.0
        ))
        XCTAssertTrue(pdfView.handleImageMouseDragged(dragEvent))
        XCTAssertTrue(pdfView.documentView === initialDocView)
        let liveCenter = try XCTUnwrap(pdfView.activeImageInteraction?.currentDraft.center)
        XCTAssertEqual(liveCenter.x, 360, accuracy: 2.0)
        XCTAssertEqual(liveCenter.y, 420, accuracy: 2.0)
        XCTAssertNotNil(pdfView.liveImageTransformContainer)

        let upEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: pdfView.convert(dragViewPt, to: nil),
            modifierFlags: [],
            timestamp: 1.2,
            windowNumber: 0,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 0.0
        ))
        XCTAssertTrue(pdfView.handleImageMouseUp(upEvent))
        XCTAssertNil(pdfView.activeImageInteraction)
        XCTAssertNil(pdfView.liveImageTransformContainer)
        XCTAssertEqual(page.annotations.count, 1)
        let committed = try XCTUnwrap(page.annotations.first)
        XCTAssertTrue(committed !== stamp)
        XCTAssertEqual(committed.bounds.midX, 360, accuracy: 2.0)
        XCTAssertEqual(committed.bounds.midY, 420, accuracy: 2.0)

        // Verify model pixel check: old position clean, new position contains image
        let bounds = page.bounds(for: .cropBox)
        let w = Int(bounds.width), h = Int(bounds.height)
        var data = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &data, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        page.draw(with: .cropBox, to: ctx)
        let oldOffset = ((h - 1 - 200) * w + 200) * 4
        let newOffset = ((h - 1 - 420) * w + 360) * 4
        XCTAssertGreaterThan(data[oldOffset], 240)
        XCTAssertLessThan(data[newOffset], 180)
    }

    func testOverlayMaskingOnRotatedPagesOmitsHiddenStampAndDrawsUnderlyingContent() throws {
        for rotation in [0, 90, 180, 270] {
            let doc = try makeDocument()
            let page = try XCTUnwrap(doc.page(at: 0))
            page.rotation = rotation

            // Add a bright red ink stroke across (100, 100) -> (500, 500) behind the image
            let engine = PDFDocumentEngine()
            _ = try engine.addInkStroke(
                points: [CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 500)],
                onPageAt: 0,
                in: doc,
                color: .systemRed,
                lineWidth: 20
            )
            let cg = try makeTestCGImage(width: 80, height: 80)
            let draft = ImageObjectDraft(
                image: ImageObjectSource(cgImage: cg),
                size: CGSize(width: 80, height: 80),
                center: CGPoint(x: 300, y: 300),
                pageIndex: 0
            )
            let stamp = PDFImageStampStore.compileAnnotation(for: draft, matching: page)
            page.addAnnotation(stamp)

            let pdfView = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 800, height: 800))
        defer { pdfView.document = nil }
            pdfView.autoScales = false
            pdfView.scaleFactor = 1.0
            pdfView.displayMode = .singlePage
            pdfView.document = doc
            pdfView.layoutSubtreeIfNeeded()

            // Hide stamp as during drag
            stamp.shouldDisplay = false

            // Render using the exact production helper
            let drawTransform = pdfView.pageDrawTransform(for: page, in: pdfView)

            let w = 800, h = 800
            var data = [UInt8](repeating: 255, count: w * h * 4)
            let ctx = try XCTUnwrap(CGContext(
                data: &data, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.saveGState()
            ctx.concatenate(drawTransform)
            page.draw(with: pdfView.displayBox, to: ctx)
            ctx.restoreGState()

            let ptInView = pdfView.convert(CGPoint(x: 300, y: 300), from: page)
            let px = min(max(0, Int(round(ptInView.x))), w - 1)
            let py = min(max(0, h - 1 - Int(round(ptInView.y))), h - 1)
            let offset = (py * w + px) * 4
            let r = data[offset], g = data[offset + 1], b = data[offset + 2]
            // Should show red ink stroke (high R, low B), NOT blue stamp and NOT misaligned white!
            XCTAssertGreaterThan(r, 180, "Rotation \(rotation): expected red ink stroke under hidden stamp, got (\(r),\(g),\(b))")
            XCTAssertLessThan(b, 120, "Rotation \(rotation): expected red ink stroke (not blue stamp), got (\(r),\(g),\(b))")
        }
    }
}
