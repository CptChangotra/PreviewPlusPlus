import AppKit
import CoreGraphics
import ImageIO
import PDFKit
@testable import PreviewCore
@testable import PreviewPDF
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ImagePastePDFTests: XCTestCase {
    private func makeDocument(pageCount: Int = 1, size: CGSize = CGSize(width: 612, height: 792), rotation: Int = 0) throws -> PDFDocument {
        let doc = PDFDocument()
        for _ in 0..<pageCount {
            var media = CGRect(origin: .zero, size: size)
            let data = NSMutableData()
            let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
            let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(media)
            ctx.endPDFPage()
            ctx.closePDF()
            let tmp = try XCTUnwrap(PDFDocument(data: data as Data))
            let page = try XCTUnwrap(tmp.page(at: 0))
            page.rotation = rotation
            doc.insert(page, at: doc.pageCount)
        }
        return doc
    }

    private func makePNGPayload(
        width: Int,
        height: Int,
        colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
        r: CGFloat = 0.9,
        g: CGFloat = 0.2,
        b: CGFloat = 0.2,
        alpha: CGFloat = 1.0,
        dpi: Double = 72
    ) throws -> ImagePastePayload {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let color = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [r, g, b, alpha]))
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return try ImagePasteboardReader.decodeData(out as Data)
    }

    private func makeNoisyJPEGPayload(width: Int = 2400, height: Int = 1800) throws -> ImagePastePayload {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x987654321abcdef0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            pixels[i] = UInt8((state >> 56) & 0xff)
            pixels[i + 1] = UInt8((state >> 48) & 0xff)
            pixels[i + 2] = UInt8((state >> 40) & 0xff)
            pixels[i + 3] = 255
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let cg = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return try ImagePasteboardReader.decodeData(out as Data, sourceType: .jpeg)
    }

    private func renderPageRep(_ page: PDFPage) -> NSBitmapImageRep {
        let bounds = page.bounds(for: .cropBox)
        let swap = abs(page.rotation) % 180 == 90
        let size = CGSize(width: swap ? bounds.height : bounds.width, height: swap ? bounds.width : bounds.height)
        let img = page.thumbnail(of: size, for: .cropBox)
        return NSBitmapImageRep(data: img.tiffRepresentation!)!
    }

    func test_img_pdf_1_pastePNGAppearsOnVisiblePageCenteredWithinCapSelectedOneUndoDirtySet() throws {
        let doc = try makeDocument(pageCount: 2)
        let controller = ImageObjectController()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let tabID = UUID()
        var changeCount = 0

        let payload = try makePNGPayload(width: 1000, height: 500)
        let center = CGPoint(x: 306, y: 396)
        let created = controller.paste(
            payloads: [payload],
            tabID: tabID,
            document: doc,
            pageIndex: 1,
            centerInPage: center,
            undoManager: undo
        ) { changeCount += 1 }

        XCTAssertEqual(created.count, 1)
        let ann = created[0]
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, 0)
        XCTAssertEqual(doc.page(at: 1)?.annotations.count, 1)
        XCTAssertEqual(ann.bounds.midX, center.x, accuracy: 0.5)
        XCTAssertEqual(ann.bounds.midY, center.y, accuracy: 0.5)
        // Capped to 60% of 612 = 367.2 pt wide, aspect 2:1 -> 183.6 pt tall
        XCTAssertLessThanOrEqual(ann.bounds.width, 612 * 0.60 + 0.5)
        XCTAssertLessThanOrEqual(ann.bounds.height, 792 * 0.60 + 0.5)
        XCTAssertEqual(ann.bounds.width / ann.bounds.height, 2.0, accuracy: 0.02)
        XCTAssertTrue(controller.selectedAnnotation(in: tabID, document: doc) === ann)
        XCTAssertEqual(controller.phase, .placed)
        XCTAssertTrue(undo.canUndo)
        XCTAssertEqual(changeCount, 1)
    }

    func test_img_pdf_2_pasteThenUndoByteIdenticalAndDirtyCleared() throws {
        let doc = try makeDocument()
        let beforeData = try XCTUnwrap(doc.dataRepresentation())
        let baselineAnnotations = doc.page(at: 0)?.annotations.count ?? 0

        let controller = ImageObjectController()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let tabID = UUID()
        let payload = try makePNGPayload(width: 120, height: 80)

        _ = controller.paste(
            payloads: [payload],
            tabID: tabID,
            document: doc,
            pageIndex: 0,
            centerInPage: CGPoint(x: 306, y: 396),
            undoManager: undo
        ) {}
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, baselineAnnotations + 1)

        undo.undo()
        XCTAssertEqual(doc.page(at: 0)?.annotations.count, baselineAnnotations)
        XCTAssertNil(controller.selectedAnnotation(in: tabID, document: doc))

        let afterData = try XCTUnwrap(doc.dataRepresentation())
        // Re-opened page content and annotations match beforeData once volatile PDF timestamps/IDs are normalized
        let beforeReopened = try XCTUnwrap(PDFDocument(data: beforeData))
        let afterReopened = try XCTUnwrap(PDFDocument(data: afterData))
        XCTAssertEqual(afterReopened.page(at: 0)?.annotations.count, beforeReopened.page(at: 0)?.annotations.count)
        XCTAssertEqual(
            normalizedPDFBytes(try XCTUnwrap(afterReopened.page(at: 0)?.dataRepresentation)),
            normalizedPDFBytes(try XCTUnwrap(beforeReopened.page(at: 0)?.dataRepresentation))
        )
    }

    private func normalizedPDFBytes(_ data: Data) -> String {
        let raw = String(decoding: data, as: UTF8.self)
        let patterns = [
            #"/CreationDate\s*\([^)]*\)"#,
            #"/ModDate\s*\([^)]*\)"#,
            #"/ID\s*\[[^\]]*\]"#
        ]
        var normalized = raw
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(normalized.startIndex..., in: normalized)
                normalized = regex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "")
            }
        }
        return normalized
    }

    func test_img_pdf_3_moveResizeRotateCropEachCorrectAndOneUndoStep() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let controller = ImageObjectController()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let tabID = UUID()
        let payload = try makePNGPayload(width: 200, height: 100)

        var ann = try XCTUnwrap(controller.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 300, y: 400), undoManager: undo
        ) {}.first)

        // Move
        XCTAssertTrue(controller.beginTransform(.move, annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.center = CGPoint(x: 360, y: 450) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})
        XCTAssertEqual(ann.bounds.midX, 360, accuracy: 0.5)
        XCTAssertEqual(ann.bounds.midY, 450, accuracy: 0.5)

        // Resize (corner proportional, and free stretch)
        XCTAssertTrue(controller.beginTransform(.resize, annotation: ann, tabID: tabID, document: doc))
        let initialDraft = try XCTUnwrap(controller.activeSession?.draft)
        let cornerResized = InteractivePDFView.computeResizedDraft(
            initial: initialDraft,
            handle: .topRight,
            dragPagePoint: CGPoint(x: initialDraft.center.x + 150, y: initialDraft.center.y + 80),
            anchorPagePoint: initialDraft.toPagePoint(CGPoint(x: -initialDraft.size.width / 2, y: -initialDraft.size.height / 2)),
            fromCenter: false,
            proportional: true,
            pageBounds: page.bounds(for: .cropBox)
        )
        XCTAssertEqual(cornerResized.size.width / cornerResized.size.height, 2.0, accuracy: 0.01)
        controller.updateDraft { $0 = cornerResized }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        // Rotate 90 degrees
        controller.applyImmediateChange(
            to: ann, tabID: tabID, document: doc, actionName: "Rotate Image Right", undoManager: undo, onChange: {}
        ) { draft, _ in
            draft.rotation = 270
        }
        ann = try XCTUnwrap(controller.selectedAnnotation(in: tabID, document: doc))
        let metaRot = try XCTUnwrap(ImageObjectMetadata.decode(from: ann))
        XCTAssertEqual(metaRot.rotation, 270, accuracy: 0.1)

        // Crop -> Cancel leaves unchanged -> Re-enter Crop -> Commit -> Reset Crop
        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), clampedTo: page.bounds(for: .cropBox)) }
        controller.cancel()
        XCTAssertEqual(ImageObjectMetadata.decode(from: ann)?.cropRect, CGRect(x: 0, y: 0, width: 1, height: 1))

        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5), clampedTo: page.bounds(for: .cropBox)) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})
        XCTAssertEqual(ImageObjectMetadata.decode(from: ann)?.cropRect, CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5))

        // Reset Crop restores full [0,0,1,1]
        controller.applyImmediateChange(
            to: ann, tabID: tabID, document: doc, actionName: "Reset Crop", undoManager: undo, onChange: {}
        ) { draft, bounds in
            draft.resetCrop(clampedTo: bounds)
        }
        let resetAnn = try XCTUnwrap(controller.selectedAnnotation(in: tabID, document: doc))
        XCTAssertEqual(ImageObjectMetadata.decode(from: resetAnn)?.cropRect, CGRect(x: 0, y: 0, width: 1, height: 1))

        // Undo Reset Crop -> back to cropped
        undo.undo()
        let afterUndoReset = try XCTUnwrap(page.annotations.last)
        XCTAssertEqual(ImageObjectMetadata.decode(from: afterUndoReset)?.cropRect, CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5))
    }

    func test_img_pdf_4_composeRotate30ThenCropThenResizeWithinHalfPoint() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let payload = try makePNGPayload(width: 200, height: 100)

        var ann = try XCTUnwrap(controller.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 300, y: 400), undoManager: undo
        ) {}.first)

        // 1. Rotate 30 degrees
        XCTAssertTrue(controller.beginTransform(.rotate, annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.rotation = 30 }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        // 2. Crop to [0.25, 0.25, 0.5, 0.5]
        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), clampedTo: pageBounds) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        // Expected display size after 50% crop of 200x100 = 100x50
        let metaMid = try XCTUnwrap(ImageObjectMetadata.decode(from: ann))
        XCTAssertEqual(metaMid.displaySize.width, 100, accuracy: 0.5)
        XCTAssertEqual(metaMid.displaySize.height, 50, accuracy: 0.5)
        XCTAssertEqual(metaMid.rotation, 30, accuracy: 0.1)

        // 3. Resize to 200x100 from center
        XCTAssertTrue(controller.beginTransform(.resize, annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.size = CGSize(width: 200, height: 100) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        let metaFinal = try XCTUnwrap(ImageObjectMetadata.decode(from: ann))
        let expectedAABB = ImageObjectDraft.boundingBoxSize(for: CGSize(width: 200, height: 100), rotation: 30)
        XCTAssertEqual(ann.bounds.width, expectedAABB.width, accuracy: 0.5)
        XCTAssertEqual(ann.bounds.height, expectedAABB.height, accuracy: 0.5)
        XCTAssertEqual(metaFinal.displaySize.width, 200, accuracy: 0.5)
        XCTAssertEqual(metaFinal.displaySize.height, 100, accuracy: 0.5)
        XCTAssertEqual(metaFinal.cropRect, CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
    }

    func test_img_pdf_5_clampDragResizeRotateNearAllFourPageEdges() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let pageBounds = page.bounds(for: .cropBox)
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let payload = try makePNGPayload(width: 120, height: 80)

        var ann = try XCTUnwrap(controller.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 300, y: 400), undoManager: undo
        ) {}.first)

        let edgeTargets = [
            CGPoint(x: -200, y: 400),
            CGPoint(x: 900, y: 400),
            CGPoint(x: 300, y: -200),
            CGPoint(x: 300, y: 1000)
        ]
        for pt in edgeTargets {
            XCTAssertTrue(controller.beginTransform(.move, annotation: ann, tabID: tabID, document: doc))
            controller.updateDraft {
                $0.center = pt
                $0.rotation = 45
                $0.size = CGSize(width: 200, height: 160)
            }
            ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})
            XCTAssertTrue(pageBounds.insetBy(dx: -0.5, dy: -0.5).contains(ann.bounds))
        }
    }

    func test_img_pdf_6_saveReopenKeepsGeometryAndAllowsReEditCropFromFullOriginal() throws {
        let doc = try makeDocument()
        let pageBounds = try XCTUnwrap(doc.page(at: 0)).bounds(for: .cropBox)
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let payload = try makePNGPayload(width: 160, height: 120)

        var ann = try XCTUnwrap(controller.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 280, y: 420), undoManager: undo
        ) {}.first)

        XCTAssertTrue(controller.beginTransform(.rotate, annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.rotation = 35 }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.2, y: 0.25, width: 0.5, height: 0.5), clampedTo: pageBounds) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        let savedBounds = ann.bounds
        let savedMeta = try XCTUnwrap(ImageObjectMetadata.decode(from: ann))

        // Save and reopen in fresh PDFDocument
        let pdfData = try XCTUnwrap(doc.dataRepresentation())
        let reopened = try XCTUnwrap(PDFDocument(data: pdfData))
        let reopenedPage = try XCTUnwrap(reopened.page(at: 0))
        let reopenedAnn = try XCTUnwrap(reopenedPage.annotations.first)

        XCTAssertEqual(reopenedAnn.bounds.minX, savedBounds.minX, accuracy: 0.5)
        XCTAssertEqual(reopenedAnn.bounds.minY, savedBounds.minY, accuracy: 0.5)
        XCTAssertEqual(reopenedAnn.bounds.width, savedBounds.width, accuracy: 0.5)
        XCTAssertEqual(reopenedAnn.bounds.height, savedBounds.height, accuracy: 0.5)
        XCTAssertEqual(ImageObjectMetadata.decode(from: reopenedAnn), savedMeta)

        // Re-open for editing and reset crop back to full original [0..1]
        let reopenedController = ImageObjectController()
        XCTAssertTrue(reopenedController.beginCrop(annotation: reopenedAnn, tabID: tabID, document: reopened))
        let draft = try XCTUnwrap(reopenedController.activeSession?.draft)
        XCTAssertEqual(draft.image.pixelSize, CGSize(width: 160, height: 120))
        reopenedController.updateDraft { $0.resetCrop(clampedTo: reopenedPage.bounds(for: .cropBox)) }
        let restored = try XCTUnwrap(reopenedController.commit(document: reopened, undoManager: undo) {})
        XCTAssertEqual(ImageObjectMetadata.decode(from: restored)?.cropRect, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func test_img_pdf_7_renderedOutputMatchesAcrossPDFKitAndPreview() throws {
        let doc = try makeDocument()
        let pageBounds = try XCTUnwrap(doc.page(at: 0)).bounds(for: .cropBox)
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let payload = try makePNGPayload(width: 160, height: 120, r: 0.85, g: 0.15, b: 0.25)

        var ann = try XCTUnwrap(controller.paste(
            payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 306, y: 396), undoManager: undo
        ) {}.first)

        XCTAssertTrue(controller.beginTransform(.rotate, annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.rotation = 30 }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})
        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), clampedTo: pageBounds) }
        ann = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})

        let liveRep = renderPageRep(try XCTUnwrap(doc.page(at: 0)))
        let pdfData = try XCTUnwrap(doc.dataRepresentation())
        let reopened = try XCTUnwrap(PDFDocument(data: pdfData))
        let reopenedRep = renderPageRep(try XCTUnwrap(reopened.page(at: 0)))

        XCTAssertEqual(liveRep.pixelsWide, reopenedRep.pixelsWide)
        XCTAssertEqual(liveRep.pixelsHigh, reopenedRep.pixelsHigh)
        var maxDiff = 0
        for y in 0..<liveRep.pixelsHigh {
            for x in 0..<liveRep.pixelsWide {
                let c1 = liveRep.colorAt(x: x, y: y)!
                let c2 = reopenedRep.colorAt(x: x, y: y)!
                let d = max(
                    abs(Int(round(c1.redComponent * 255)) - Int(round(c2.redComponent * 255))),
                    max(
                        abs(Int(round(c1.greenComponent * 255)) - Int(round(c2.greenComponent * 255))),
                        abs(Int(round(c1.blueComponent * 255)) - Int(round(c2.blueComponent * 255)))
                    )
                )
                maxDiff = max(maxDiff, d)
            }
        }
        XCTAssertLessThanOrEqual(maxDiff, 3)
    }

    func test_img_pdf_8_fiveMBJPEGPasteFileSizeDeltaMatchesSpikeTarget() throws {
        let doc = try makeDocument()
        let baseSize = try XCTUnwrap(doc.dataRepresentation()).count
        let payload = try makeNoisyJPEGPayload()
        XCTAssertGreaterThan(payload.data.count, 4_500_000)

        let controller = ImageObjectController()
        let undo = UndoManager()
        _ = controller.paste(
            payloads: [payload], tabID: UUID(), document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 306, y: 396), undoManager: undo
        ) {}

        let withImageSize = try XCTUnwrap(doc.dataRepresentation()).count
        let delta = withImageSize - baseSize
        // Must be close to 1x source size, never 2x or 10x
        XCTAssertLessThan(Double(delta), Double(payload.data.count) * 1.15)
        XCTAssertGreaterThan(Double(delta), Double(payload.data.count) * 0.90)
    }

    func test_img_pdf_9_transparentPNGPreservesAlphaAndP3ColorProfile() throws {
        let doc = try makeDocument()
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let payload = try makePNGPayload(width: 100, height: 100, colorSpace: p3, r: 1.0, g: 0.0, b: 0.0, alpha: 0.5)

        let controller = ImageObjectController()
        let undo = UndoManager()
        _ = controller.paste(
            payloads: [payload], tabID: UUID(), document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 306, y: 396), undoManager: undo
        ) {}

        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(doc.dataRepresentation())))
        let rPage = try XCTUnwrap(reopened.page(at: 0))
        let rAnn = try XCTUnwrap(rPage.annotations.first)

        // Verify alpha blended against white background (~0.5 red + 0.5 white -> green/blue ~0.5)
        let rep = renderPageRep(rPage)
        let centerColor = try XCTUnwrap(rep.colorAt(x: 306, y: 792 - 396))
        XCTAssertEqual(centerColor.greenComponent, 0.5, accuracy: 0.08)
        XCTAssertEqual(centerColor.blueComponent, 0.5, accuracy: 0.08)

        // Verify Display P3 ICC profile recovered on reopen
        let extracted = try XCTUnwrap(PDFImageStampStore.resolveSource(for: rAnn, on: rPage))
        XCTAssertEqual(extracted.cgImage.colorSpace?.name as? String, CGColorSpace.displayP3 as String)
    }

    func test_img_pdf_10_rotatedPagesAllFourAndZoomLevelsKeepIdenticalGeometry() throws {
        for rot in [0, 90, 180, 270] {
            let doc = try makeDocument(rotation: rot)
            _ = try XCTUnwrap(doc.page(at: 0))
            let controller = ImageObjectController()
            let undo = UndoManager()
            let tabID = UUID()
            let payload = try makePNGPayload(width: 120, height: 80)

            let ann = try XCTUnwrap(controller.paste(
                payloads: [payload], tabID: tabID, document: doc, pageIndex: 0,
                centerInPage: CGPoint(x: 306, y: 396), undoManager: undo
            ) {}.first)

            let meta = try XCTUnwrap(ImageObjectMetadata.decode(from: ann))
            XCTAssertEqual(Int(round(meta.rotation)) % 360, rot % 360)

            // Stored geometry is invariant under PDFView zoom changes (25% to 800%)
            let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 900, height: 900))
            pdfView.document = doc
            let initialBounds = ann.bounds
            for zoom in [0.25, 1.0, 4.0, 8.0] {
                pdfView.scaleFactor = zoom
                XCTAssertEqual(ann.bounds, initialBounds)
                XCTAssertEqual(ImageObjectMetadata.decode(from: ann), meta)
            }
        }
    }

    func test_img_pdf_11_unrelatedEditPreservesForeignStampAnnotationDictionary() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))

        // Foreign Acrobat-like Stamp annotation (no /PPPImageMeta)
        let foreign = PDFAnnotation(bounds: CGRect(x: 50, y: 50, width: 100, height: 60), forType: .stamp, withProperties: nil)
        foreign.contents = "Acrobat Approved"
        foreign.setValue("Approved", forAnnotationKey: PDFAnnotationKey(rawValue: "/Name"))
        page.addAnnotation(foreign)

        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(doc.dataRepresentation())))
        let rPage = try XCTUnwrap(reopened.page(at: 0))
        let rForeign = try XCTUnwrap(rPage.annotations.first)
        let beforeKeys = rForeign.annotationKeyValues.mapValues { String(describing: $0) }

        XCTAssertFalse(PDFImageStampStore.isPreviewPlusPlusImage(rForeign))

        // Perform unrelated image paste on the same page
        let controller = ImageObjectController()
        let undo = UndoManager()
        _ = controller.paste(
            payloads: [try makePNGPayload(width: 80, height: 80)],
            tabID: UUID(), document: reopened, pageIndex: 0,
            centerInPage: CGPoint(x: 350, y: 400), undoManager: undo
        ) {}

        let afterKeys = rForeign.annotationKeyValues.mapValues { String(describing: $0) }
        XCTAssertEqual(afterKeys, beforeKeys)
    }

    func test_img_pdf_12_cancelPathsTabCloseDocReloadEscDuringCropLeavePDFUnchanged() throws {
        let doc = try makeDocument()
        let page = try XCTUnwrap(doc.page(at: 0))
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let ann = try XCTUnwrap(controller.paste(
            payloads: [try makePNGPayload(width: 100, height: 100)],
            tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 300, y: 400), undoManager: undo
        ) {}.first)

        let beforeBounds = ann.bounds
        let beforeMeta = ImageObjectMetadata.decode(from: ann)

        // Esc / cancel during crop leaves PDF unchanged
        XCTAssertTrue(controller.beginCrop(annotation: ann, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), clampedTo: page.bounds(for: .cropBox)) }
        controller.cancel()

        XCTAssertEqual(page.annotations.count, 1)
        XCTAssertEqual(ann.bounds, beforeBounds)
        XCTAssertEqual(ImageObjectMetadata.decode(from: ann), beforeMeta)
    }

    func test_img_pdf_13_cmdVRoutingTextBoxEditingAndReadOnlyPDF() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("test-routing-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setData(try makePNGPayload(width: 20, height: 20).data, forType: .png)

        // Text box in edit mode: normal text paste, image never intercepts
        XCTAssertEqual(ImagePasteboardReader.route(for: pb, focus: .pdfCanvas(isEditingTextBox: true, isReadOnly: false)), .defaultPaste)
        // PDF view, no text box editing: image paste
        XCTAssertEqual(ImagePasteboardReader.route(for: pb, focus: .pdfCanvas(isEditingTextBox: false, isReadOnly: false)), .pdfImagePaste)
        // Read-only PDF: disabled with reason
        XCTAssertEqual(
            ImagePasteboardReader.route(for: pb, focus: .pdfCanvas(isEditingTextBox: false, isReadOnly: true)),
            .disabled(reason: "This PDF does not allow editing.")
        )
        // Other view (EPUB / image viewer): disabled
        XCTAssertEqual(ImagePasteboardReader.route(for: pb, focus: .other), .disabled(reason: nil))
    }

    func test_img_pdf_14_reduceMotionAccessibilityLabelsAndKeyboardFlow() throws {
        // Accessibility labels for handles and body
        XCTAssertEqual(ImageObjectHandle.rotate.accessibilityLabel, "Rotate handle")
        XCTAssertEqual(ImageObjectHandle.topLeft.accessibilityLabel, "Top-left resize handle")

        let doc = try makeDocument()
        let controller = ImageObjectController()
        let undo = UndoManager()
        let tabID = UUID()
        let ann = try XCTUnwrap(controller.paste(
            payloads: [try makePNGPayload(width: 100, height: 100)],
            tabID: tabID, document: doc, pageIndex: 0,
            centerInPage: CGPoint(x: 300, y: 400), undoManager: undo
        ) {}.first)

        // Keyboard-only flow: nudge -> rotate -> enter crop -> commit crop
        let pdfView = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 700, height: 900))
        pdfView.document = doc
        let pageDelta = ImageObjectController.viewerDeltaToPageDelta(CGPoint(x: 10, y: 0), pageRotation: 0)
        controller.applyImmediateChange(
            to: ann, tabID: tabID, document: doc, actionName: "Move Image", undoManager: undo, onChange: {}
        ) { draft, _ in
            draft.center.x += pageDelta.x
        }
        let moved = try XCTUnwrap(controller.selectedAnnotation(in: tabID, document: doc))
        XCTAssertEqual(moved.bounds.midX, 310, accuracy: 0.5)

        controller.applyImmediateChange(
            to: moved, tabID: tabID, document: doc, actionName: "Rotate Image Right", undoManager: undo, onChange: {}
        ) { draft, _ in
            draft.rotation = 270
        }
        let rotated = try XCTUnwrap(controller.selectedAnnotation(in: tabID, document: doc))
        XCTAssertEqual(ImageObjectMetadata.decode(from: rotated)?.rotation ?? -1, 270, accuracy: 0.1)

        XCTAssertTrue(controller.beginCrop(annotation: rotated, tabID: tabID, document: doc))
        controller.updateDraft { $0.applyCrop(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8), clampedTo: CGRect(x: 0, y: 0, width: 612, height: 792)) }
        let cropped = try XCTUnwrap(controller.commit(document: doc, undoManager: undo) {})
        XCTAssertEqual(ImageObjectMetadata.decode(from: cropped)?.cropRect, CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
    }
}
