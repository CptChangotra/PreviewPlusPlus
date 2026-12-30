import AppKit
import CoreText
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

final class PDFPageRenderingTests: XCTestCase {
    private var retainedDocuments: [PDFDocument] = []

    func testPDFDarkModeDefaultsOffEvenWhenSystemIsDark() {
        XCTAssertFalse(PDFPageAppearance.defaultAppearance.usesDarkPages(systemIsDark: true))
    }

    func testAppearanceResolvesSystemAndExplicitOverrides() {
        for systemIsDark in [false, true] {
            XCTAssertEqual(PDFPageAppearance.followSystem.usesDarkPages(systemIsDark: systemIsDark), systemIsDark)
            XCTAssertFalse(PDFPageAppearance.alwaysLight.usesDarkPages(systemIsDark: systemIsDark))
            XCTAssertTrue(PDFPageAppearance.alwaysDark.usesDarkPages(systemIsDark: systemIsDark))
        }
    }

    @MainActor
    func testDisplayPaletteMatchesRenderedMarksAndKeepsColorAlpha() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let page = try XCTUnwrap(doc.page(at: 0))
        let dark = try render(scale: 1) { PDFPageRendering(isDark: true).draw(page, to: $0) }

        for (x, gray) in [(5, 1.0), (9, 0.5), (15, 0.0)] {
            let original = NSColor(srgbRed: gray, green: gray, blue: gray, alpha: 0.6)
            let shown = PDFPageAppearance.displayColor(original, usesDarkPages: true)
            let channels = [shown.redComponent, shown.greenComponent, shown.blueComponent]
            for (channel, sample) in zip(channels, pixel(in: dark, x: x, y: 30)) {
                XCTAssertEqual(channel * 255, CGFloat(sample), accuracy: 1)
            }
            XCTAssertEqual(shown.alphaComponent, 0.6, accuracy: 0.001)
            XCTAssertEqual(PDFPageAppearance.displayColor(original, usesDarkPages: false), original)
        }
    }

    @MainActor
    func testRedTextBoxKeepsItsHueOnDarkPaper() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = CGRect(x: 18, y: 36, width: 22, height: 24)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = "M"
        annotation.font = .boldSystemFont(ofSize: 18)
        annotation.fontColor = NSColor(srgbRed: 0.72, green: 0.14, blue: 0.18, alpha: 1)
        annotation.color = .clear
        page.addAnnotation(annotation)

        func redTextPixels(_ image: CGImage) -> Set<Int> {
            var positions = Set<Int>()
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let channels = pixel(in: image, x: x, y: y)
                    if Int(channels[0]) > Int(channels[1]) + 60 && Int(channels[0]) > Int(channels[2]) + 60 {
                        positions.insert(y * image.width + x)
                    }
                }
            }
            return positions
        }

        let light = try render(scale: 1) { PDFPageRendering(isDark: false).draw(page, to: $0) }
        let dark = try render(scale: 1) { PDFPageRendering(isDark: true).draw(page, to: $0) }
        XCTAssertFalse(redTextPixels(light).isEmpty)
        XCTAssertFalse(redTextPixels(dark).isEmpty)
        XCTAssertEqual(pixel(in: dark, x: 5, y: 30), [30, 30, 30])
        XCTAssertEqual(pixel(in: dark, x: 15, y: 30), [255, 255, 255])

        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
        let rotatedPage = try XCTUnwrap(reopened.page(at: 0))
        rotatedPage.setBounds(CGRect(x: 2, y: 17, width: 36, height: 40), for: .cropBox)
        rotatedPage.rotation = 90
        let rotatedLight = try render(scale: 1) { PDFPageRendering(isDark: false).draw(rotatedPage, to: $0) }
        let rotatedDark = try render(scale: 1) { PDFPageRendering(isDark: true).draw(rotatedPage, to: $0) }
        let lightPixels = redTextPixels(rotatedLight)
        XCTAssertFalse(lightPixels.isEmpty)
        XCTAssertGreaterThan(lightPixels.intersection(redTextPixels(rotatedDark)).count, lightPixels.count / 2)
    }

    func testDarkPaletteInvertsLightnessAndKeepsHue() {
        func hue(_ c: PDFDarkPalette.RGB) -> Double { let lab = PDFDarkPalette.oklab(c); return atan2(lab.z, lab.y) }
        func luminance(_ c: PDFDarkPalette.RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.x) + 0.7152 * linear(c.y) + 0.0722 * linear(c.z)
        }
        let paper = luminance(PDFDarkPalette.color(.init(1, 1, 1)))
        func contrast(_ c: PDFDarkPalette.RGB) -> Double { (luminance(PDFDarkPalette.color(c)) + 0.05) / (paper + 0.05) }
        let text: [PDFDarkPalette.RGB] = [
            .init(0.72, 0.14, 0.18), .init(0, 0, 0.8), .init(0.13, 0.33, 0.70), .init(0, 0.4, 0.1), .init(0.45, 0.1, 0.5)
        ]
        for color in text {
            let shown = PDFDarkPalette.color(color)
            XCTAssertEqual(cos(hue(shown) - hue(color)), 1, accuracy: 0.002, "\(color) became \(shown)")
            XCTAssertGreaterThan(contrast(color), 4.5, "\(color) is hard to read as \(shown)")
        }
        // Markers stay visible on the paper, and the text on top of them stays readable.
        for marker in [PDFDarkPalette.RGB(1, 0.94, 0.45), .init(1, 0.75, 0.85), .init(0.7, 0.95, 0.7)] {
            let shown = PDFDarkPalette.color(marker)
            XCTAssertEqual(cos(hue(shown) - hue(marker)), 1, accuracy: 0.002)
            XCTAssertGreaterThan(contrast(marker), 1.3)
            let ink = luminance(PDFDarkPalette.color(.init(0, 0, 0)))
            XCTAssertGreaterThan((ink + 0.05) / (luminance(shown) + 0.05), 4.5)
        }
    }

    func testFastPixelPathMatchesThePalette() {
        var pixels: [UInt32] = [0xFFFFFFFF, 0xFF000000, 0xFF808080, 0xFFB8242E, 0xFF2154B3, 0xFFFFF073, 0xFF2154B3]
        let source = pixels
        PDFDarkPalette.apply(to: &pixels, width: pixels.count, height: 1, rowLength: pixels.count)
        for (before, after) in zip(source, pixels) {
            func channels(_ p: UInt32) -> PDFDarkPalette.RGB {
                .init(Double(p >> 16 & 0xFF), Double(p >> 8 & 0xFF), Double(p & 0xFF)) / 255
            }
            let expected = PDFDarkPalette.color(channels(before)), actual = channels(after)
            for i in 0..<3 { XCTAssertEqual(actual[i], expected[i], accuracy: 5.0 / 255) }
        }
    }

    @MainActor
    func testScannedPagesTurnDarkWhilePhotosKeepTheirColors() throws {
        func page(imagePaper: CGFloat) throws -> PDFPage {
            let image = try render(scale: 1) { context in
                context.setFillColor(red: imagePaper, green: imagePaper, blue: imagePaper * 0.96, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
                context.setFillColor(gray: 0, alpha: 1)
                context.fill(CGRect(x: 10, y: 10, width: 10, height: 40))
            }
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: 40, height: 60)
            let pdf = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
            pdf.beginPDFPage(nil)
            pdf.draw(image, in: box)
            pdf.endPDFPage()
            pdf.closePDF()
            let document = try XCTUnwrap(PDFDocument(data: data as Data))
            retainedDocuments.append(document)
            return try XCTUnwrap(document.page(at: 0))
        }
        defer { retainedDocuments.removeAll() }
        let scan = try render(scale: 1) { [page = try page(imagePaper: 0.97)] in PDFPageRendering(isDark: true).draw(page, to: $0) }
        XCTAssertLessThan(pixel(in: scan, x: 30, y: 30)[0], 60)
        XCTAssertGreaterThan(pixel(in: scan, x: 15, y: 30)[0], 200)
        let photo = try render(scale: 1) { [page = try page(imagePaper: 0.4)] in PDFPageRendering(isDark: true).draw(page, to: $0) }
        XCTAssertEqual(Double(pixel(in: photo, x: 30, y: 30)[0]), 102, accuracy: 4)
        XCTAssertLessThan(pixel(in: photo, x: 15, y: 30)[0], 10)
    }

    @MainActor
    func testDarkTextIsAsStrongAsLightText() throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 200, height: 40), for: .mediaBox)
        let box = PDFAnnotation(bounds: CGRect(x: 5, y: 5, width: 190, height: 30), forType: .freeText, withProperties: nil)
        box.contents = "However, glosses are not enough."
        box.font = NSFont(name: "Times New Roman", size: 9)
        box.fontColor = .black
        box.color = .clear
        page.addAnnotation(box)
        func render(isDark: Bool) throws -> [UInt8] {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 1600,
                space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            context.setShouldSmoothFonts(true)
            context.scaleBy(x: 2, y: 2)
            PDFPageRendering(isDark: isDark).draw(page, to: context)
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            return stride(from: 0, to: 1600 * 80, by: 4).map { bytes[$0 + 1] }
        }
        let light = try render(isDark: false), dark = try render(isDark: true)
        XCTAssertGreaterThan(light.filter { $0 < 100 }.count, 200, "The text must be visible")
        let largestDifference = zip(light, dark)
            .map { abs(Double($1) - PDFDarkPalette.gray(Double($0) / 255) * 255) }.max() ?? 0
        XCTAssertLessThan(largestDifference, 3, "Dark pages must draw the same strokes as light ones")
    }

    @MainActor
    func testDarkTilesLineUpWithoutSeams() throws {
        let document = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let page = try XCTUnwrap(document.page(at: 0))
        let whole = try render(scale: 2) { PDFPageRendering(isDark: true).draw(page, to: $0) }
        let tiled = try render(scale: 2) { context in
            for tile in [CGRect(x: 0, y: 0, width: 15.3, height: 60), CGRect(x: 15.3, y: 0, width: 24.7, height: 60)] {
                context.saveGState()
                context.setShouldAntialias(false)
                context.clip(to: tile)
                PDFPageRendering(isDark: true).draw(page, to: context)
                context.restoreGState()
            }
        }
        for x in 0..<80 { XCTAssertEqual(pixel(in: tiled, x: x, y: 60), pixel(in: whole, x: x, y: 60)) }
    }

    @MainActor
    func testTextBoxDisplayColorMatchesRenderedPDFGlyphPixelsInDarkAndLightMode() throws {
        let colors: [NSColor] = [
            .black,
            NSColor(srgbRed: 0.72, green: 0.14, blue: 0.18, alpha: 1),
            NSColor(srgbRed: 0.13, green: 0.33, blue: 0.70, alpha: 1)
        ]

        for storedColor in colors {
            for usesDarkPages in [false, true] {
                let data = NSMutableData()
                let consumer = try XCTUnwrap(CGDataConsumer(data: data))
                var mediaBox = CGRect(x: 0, y: 0, width: 40, height: 60)
                let pdfContext = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
                pdfContext.beginPDFPage(nil)
                pdfContext.endPDFPage()
                pdfContext.closePDF()

                let doc = try XCTUnwrap(PDFDocument(data: data as Data))
                let page = try XCTUnwrap(doc.page(at: 0))
                let annotation = PDFAnnotation(bounds: CGRect(x: 8, y: 20, width: 24, height: 24), forType: .freeText, withProperties: nil)
                annotation.contents = "M"
                annotation.font = .boldSystemFont(ofSize: 20)
                annotation.fontColor = storedColor
                annotation.color = .clear
                page.addAnnotation(annotation)

                let rendered = try render(scale: 1) { PDFPageRendering(isDark: usesDarkPages).draw(page, to: $0) }
                let expected = PDFPageAppearance.displayColor(storedColor, usesDarkPages: usesDarkPages)
                    .usingColorSpace(.sRGB)!
                let expectedRGB = (expected.redComponent * 255, expected.greenComponent * 255, expected.blueComponent * 255)

                // Find rendered pixel closest to expected text color inside annotation area
                var bestDistance = Double.greatestFiniteMagnitude
                for y in 0..<rendered.height {
                    for x in 0..<rendered.width {
                        let px = pixel(in: rendered, x: x, y: y)
                        let dist = hypot(hypot(Double(px[0]) - expectedRGB.0, Double(px[1]) - expectedRGB.1),
                                         Double(px[2]) - expectedRGB.2)
                        bestDistance = min(bestDistance, dist)
                    }
                }
                XCTAssertLessThan(bestDistance, 18.0, "Expected \(expectedRGB) to match rendered PDF pixels (usesDarkPages=\(usesDarkPages))")
            }
        }
    }

    @MainActor
    func testAddingFreeTextAnnotationDoesNotResetDocumentOrTriggerDarkLightFlicker() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let view = PDFCanvasView(
            document: doc,
            currentPageIndex: .constant(0),
            zoomScale: .constant(1.0),
            usesDarkPages: true
        )
        let coordinator = PDFCanvasView.Coordinator(parent: view)
        let pdfView = coordinator.makePDFView()
        pdfView.setFrameSize(CGSize(width: 240, height: 320))
        coordinator.update(pdfView, from: view)
        XCTAssertTrue(pdfView.document === doc)

        final class DocResetObserver: NSObject {
            var didChangeDocument = false
            @objc func documentChanged(_: Notification) { didChangeDocument = true }
        }
        let observer = DocResetObserver()
        NotificationCenter.default.addObserver(
            observer,
            selector: #selector(DocResetObserver.documentChanged(_:)),
            name: .PDFViewDocumentChanged,
            object: pdfView
        )
        defer { NotificationCenter.default.removeObserver(observer) }

        let page = try XCTUnwrap(doc.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 8, y: 20, width: 24, height: 24), forType: .freeText, withProperties: nil)
        annotation.contents = "Hi"
        annotation.fontColor = NSColor(srgbRed: 0.72, green: 0.14, blue: 0.18, alpha: 1)
        page.addAnnotation(annotation)

        let updatedView = PDFCanvasView(
            document: doc,
            currentPageIndex: .constant(0),
            zoomScale: .constant(1.0),
            usesDarkPages: true,
            annotationRevision: 1
        )
        coordinator.update(pdfView, from: updatedView)
        XCTAssertFalse(observer.didChangeDocument, "Adding FreeText must refresh via annotationsChanged without tearing down pdfView.document")
    }

    @MainActor
    func testDarkPagePaperBackingLayerPreventsWhiteFlashOnAnnotationsChanged() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 240, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let pdfView = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 240, height: 320))
        pdfView.wantsLayer = true
        window.contentView = pdfView
        pdfView.document = doc
        pdfView.setDarkPages(true, refreshExistingTiles: false)
        pdfView.layoutDocumentView()
        window.displayIfNeeded()

        let page = try XCTUnwrap(doc.page(at: 0))
        let annotation = PDFAnnotation(bounds: CGRect(x: 8, y: 20, width: 24, height: 24), forType: .freeText, withProperties: nil)
        annotation.contents = "Hi"
        page.addAnnotation(annotation)
        pdfView.annotationsChanged(on: page)
        window.displayIfNeeded()

        func findShieldLayers(in layer: CALayer) -> [CALayer] {
            var matches: [CALayer] = []
            if layer.name == "PreviewPlusPlusDarkPaperBacking" {
                matches.append(layer)
            }
            for sub in layer.sublayers ?? [] {
                matches.append(contentsOf: findShieldLayers(in: sub))
            }
            return matches
        }

        let shields = findShieldLayers(in: try XCTUnwrap(pdfView.layer))
        XCTAssertFalse(shields.isEmpty)
        for shield in shields {
            XCTAssertFalse(shield.isHidden)
            XCTAssertEqual(shield.zPosition, -850)
            XCTAssertEqual(shield.backgroundColor, PDFPageRendering.darkPaperColor)
        }

        pdfView.setDarkPages(false, refreshExistingTiles: false)
        for shield in findShieldLayers(in: try XCTUnwrap(pdfView.layer)) {
            XCTAssertTrue(shield.isHidden)
        }
    }

    @MainActor
    func testCanvasInvertsVectorMarksAndPaperAtDifferentScales() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let page = try XCTUnwrap(doc.page(at: 0))
        let view = InteractivePDFView()
        view.document = doc

        for scale: CGFloat in [1, 2, 8, 16] {
            let light = try render(scale: scale) { view.draw(page, to: $0) }
            view.setDarkPages(true, refreshExistingTiles: true)
            let dark = try render(scale: scale) { view.draw(page, to: $0) }
            view.setDarkPages(false, refreshExistingTiles: true)

            XCTAssertEqual(pixel(in: light, x: 5, y: 30, scale: scale), [255, 255, 255])
            XCTAssertEqual(pixel(in: light, x: 15, y: 30, scale: scale), [0, 0, 0])
            XCTAssertEqual(pixel(in: dark, x: 5, y: 30, scale: scale), [30, 30, 30])
            XCTAssertEqual(pixel(in: dark, x: 15, y: 30, scale: scale), [255, 255, 255])
            // The one-point-wide mark retains the same edge after color inversion.
            for x in 14 * Int(scale)..<17 * Int(scale) {
                let lightChannel = Double(pixel(in: light, x: x, y: 30 * Int(scale))[0])
                let darkChannel = Double(pixel(in: dark, x: x, y: 30 * Int(scale))[0])
                XCTAssertEqual(darkChannel, 30 + 225 * (1 - lightChannel / 255), accuracy: 1)
            }
            XCTAssertEqual(Double(pixel(in: dark, x: 9, y: 30, scale: scale)[0]), 143, accuracy: 1)
        }
    }

    @MainActor
    func testInversionPreservesImagesInFormsAndInlineImagesWithClips() throws {
        let doc = try makeImageFixture()
        let page = try XCTUnwrap(doc.page(at: 0))
        let light = try render(scale: 1) { PDFPageRendering(isDark: false).draw(page, to: $0) }
        let dark = try render(scale: 1) { PDFPageRendering(isDark: true).draw(page, to: $0) }
        let imageRegions = try XCTUnwrap(PDFImageRegions.path(for: page))

        // The form draws a red image twice, with overlap. A clip trims both copies.
        for x in [9, 15, 20] {
            XCTAssertTrue(imageRegions.contains(CGPoint(x: x, y: 30)))
            XCTAssertEqual(pixel(in: light, x: x, y: 30), [255, 0, 0])
            XCTAssertEqual(pixel(in: dark, x: x, y: 30), [255, 0, 0])
        }
        // An inline image follows the form and sits outside the former clip.
        XCTAssertEqual(pixel(in: light, x: 30, y: 30), [0, 255, 0])
        XCTAssertEqual(pixel(in: dark, x: 30, y: 30), [0, 255, 0])
        for x in [3, 5, 23, 35] {
            XCTAssertFalse(imageRegions.contains(CGPoint(x: x, y: 30)))
            XCTAssertEqual(pixel(in: dark, x: x, y: 30), [30, 30, 30])
        }
        XCTAssertEqual(pixel(in: dark, x: 38, y: 30), [255, 255, 255])
    }

    @MainActor
    func testDarkTextBoxEditorBackdropUsesDarkPaperAndPreservesEmbeddedImages() throws {
        let document = try makeImageFixture()
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = CGRect(x: 2, y: 24, width: 34, height: 12)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = "Edit me"
        page.addAnnotation(annotation)
        let textBoxes = TextBoxController()
        XCTAssertTrue(textBoxes.begin(
            tabID: UUID(), document: document, pageIndex: 0, displayBox: .cropBox, annotation: annotation
        ))
        let editor = TextBoxEditorView(session: try XCTUnwrap(textBoxes.editing), delegate: nil, usesDarkPages: true)
        editor.setFrameSize(bounds.size)

        let backing = try render(scale: 1) { context in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            editor.draw(editor.bounds)
        }

        XCTAssertEqual(pixel(in: backing, x: 3, y: 53), [30, 30, 30])
        XCTAssertEqual(pixel(in: backing, x: 13, y: 53), [255, 0, 0])
    }

    @MainActor
    func testDarkThumbnailKeepsImageColorsWithRotatedCrop() async throws {
        let doc = try makeImageFixture()
        let page = try XCTUnwrap(doc.page(at: 0))
        page.setBounds(CGRect(x: 2, y: 10, width: 36, height: 40), for: .cropBox)
        page.rotation = 90
        let thumbnail = await PDFDocumentEngine().readerThumbnail(
            for: page, in: doc, size: CGSize(width: 40, height: 40), usesDarkPages: true
        )
        let image = try XCTUnwrap(thumbnail)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let transform = page.transform(for: .cropBox)
        let imagePoint = CGPoint(x: 15, y: 30).applying(transform)
        let paperPoint = CGPoint(x: 5, y: 30).applying(transform)
        let preserved = try XCTUnwrap(bitmap.colorAt(x: Int(imagePoint.x * 2), y: bitmap.pixelsHigh - 1 - Int(imagePoint.y * 2)))
        XCTAssertGreaterThan(preserved.redComponent, 0.95)
        XCTAssertLessThan(preserved.greenComponent, 0.05)
        XCTAssertLessThan(preserved.blueComponent, 0.05)
        XCTAssertEqual(cgImage.colorSpace?.name as String?, CGColorSpace.sRGB as String)
        XCTAssertEqual(
            pixel(in: cgImage, x: Int(paperPoint.x * 2), y: cgImage.height - 1 - Int(paperPoint.y * 2)),
            [30, 30, 30]
        )
    }

    @MainActor
    func testImageStampsKeepTheirColorsInDarkMode() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let page = try XCTUnwrap(doc.page(at: 0))
        let image = try render(scale: 1) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 8, y: 12, width: 24, height: 36))
        }
        let draft = ImageObjectDraft(
            image: ImageObjectSource(cgImage: image), size: CGSize(width: 12, height: 12),
            center: CGPoint(x: 28, y: 30), pageIndex: 0
        )
        let stamp = PDFImageStampStore.compileAnnotation(for: draft, matching: page)
        page.addAnnotation(stamp)

        let light = try render(scale: 1) { PDFPageRendering(isDark: false).draw(page, to: $0) }
        let dark = try render(scale: 1) { PDFPageRendering(isDark: true).draw(page, to: $0) }
        XCTAssertEqual(pixel(in: light, x: 28, y: 30), [0, 0, 255])
        XCTAssertEqual(pixel(in: dark, x: 28, y: 30), [0, 0, 255])
        XCTAssertEqual(pixel(in: dark, x: 23, y: 30), [255, 255, 255])
        XCTAssertEqual(pixel(in: dark, x: 5, y: 30), [30, 30, 30])
    }

    @MainActor
    func testTogglingKeepsDocumentViewportAndOutputColors() throws {
        let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: sourceURL) }
        let source = try makePDFData(pageCount: 3)
        try source.write(to: sourceURL)
        let doc = try XCTUnwrap(PDFDocument(url: sourceURL))
        let page = try XCTUnwrap(doc.page(at: 1))
        let view = InteractivePDFView(frame: NSRect(x: 0, y: 0, width: 120, height: 100))
        view.displayMode = .singlePage
        view.document = doc
        view.scaleFactor = 4
        view.go(to: page)
        view.layoutDocumentView()
        let clip = try XCTUnwrap(view.documentView?.enclosingScrollView?.contentView)
        clip.scroll(to: CGPoint(x: 30, y: 20))
        let scrollPosition = clip.bounds.origin
        let hit = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 1)))
        view.setCurrentSelection(hit, animate: false)
        view.highlightedSelections = [hit]

        view.setDarkPages(true, refreshExistingTiles: true)

        XCTAssertTrue(view.document === doc)
        XCTAssertTrue(view.currentPage === page)
        XCTAssertEqual(view.scaleFactor, 4)
        XCTAssertEqual(view.currentSelection?.string, hit.string)
        XCTAssertEqual(view.highlightedSelections?.first?.string, hit.string)
        XCTAssertEqual(view.documentView?.enclosingScrollView?.contentView.bounds.origin, scrollPosition)
        let screen = try render(scale: 1) { view.draw(page, to: $0) }
        let export = try XCTUnwrap(PDFDocument(data: XCTUnwrap(doc.dataRepresentation())))
        let exportedPage = try XCTUnwrap(export.page(at: 1))
        let original = try render(scale: 1) { context in
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            exportedPage.draw(with: .cropBox, to: context)
        }

        XCTAssertEqual(pixel(in: screen, x: 15, y: 30), [255, 255, 255])
        XCTAssertEqual(pixel(in: original, x: 15, y: 30), [0, 0, 0])
        XCTAssertEqual(try Data(contentsOf: sourceURL), source)
    }

    @MainActor
    func testPasswordProtectedPageUsesAppearanceAfterUnlock() throws {
        let doc = try XCTUnwrap(PDFDocument(data: makePDFData()))
        let data = try XCTUnwrap(doc.dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "owner-password",
            PDFDocumentWriteOption.userPasswordOption: "reader-password"
        ]))
        let locked = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertTrue(locked.isLocked)
        let view = InteractivePDFView()
        view.document = locked
        view.setDarkPages(true, refreshExistingTiles: true)

        XCTAssertTrue(locked.unlock(withPassword: "reader-password"))
        let page = try XCTUnwrap(locked.page(at: 0))
        let image = try render(scale: 1) { view.draw(page, to: $0) }
        XCTAssertEqual(pixel(in: image, x: 5, y: 30), [30, 30, 30])
        XCTAssertEqual(pixel(in: image, x: 15, y: 30), [255, 255, 255])
    }

    private func makeImageFixture() throws -> PDFDocument {
        func stream(_ dictionary: String, _ contents: String) -> String {
            "<< \(dictionary) /Length \(contents.utf8.count) >>\nstream\n\(contents)\nendstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 40 60] /Resources << /XObject << /F 5 0 R /Img 6 0 R >> >> /Contents 4 0 R >>",
            stream("", """
            q 8 20 13 20 re W n 1 0 0 1 3 0 cm /F Do 1 0 0 1 8 0 cm /F Do Q
            q 5 0 0 10 27 25 cm
            BI /W 1 /H 1 /CS /RGB /BPC 8 /F /AHx ID 00ff00> EI
            Q
            0 g 37 25 3 10 re f
            """),
            stream("/Type /XObject /Subtype /Form /BBox [0 0 14 20] /Matrix [1 0 0 1 0 20]", "14 0 0 20 0 0 cm /Img Do"),
            stream("/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /ASCIIHexDecode", "ff0000>")
        ]
        var data = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xref = data.count
        data.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
        for offset in offsets {
            data.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        data.append(Data("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        return try XCTUnwrap(PDFDocument(data: data))
    }

    @MainActor
    private func makePDFData(pageCount: Int = 1) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 40, height: 60)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 15, y: 0, width: 1, height: 60))
            context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 8, y: 25, width: 3, height: 10))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.textPosition = CGPoint(x: 22, y: 5)
            let label = NSAttributedString(string: "A", attributes: [
                .font: NSFont.systemFont(ofSize: 8)
            ])
            CTLineDraw(CTLineCreateWithAttributedString(label), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func render(scale: CGFloat, draw: (CGContext) -> Void) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(40 * scale), height: Int(60 * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.scaleBy(x: scale, y: scale)
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    private func pixel(in image: CGImage, x: Int, y: Int, scale: CGFloat = 1) -> [UInt8] {
        let bytes = CFDataGetBytePtr(image.dataProvider?.data)
        let offset = y * Int(scale) * image.bytesPerRow + x * Int(scale) * 4
        return (0..<3).map { bytes?[offset + $0] ?? 0 }
    }
}
