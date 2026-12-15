import AppKit
import PDFKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class EmbeddedPDFFitTests: XCTestCase {
    private func makePDFPage(width: CGFloat, height: CGFloat, rotation: Int = 0) throws -> PDFPage {
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw XCTSkip("Could not create CGContext for PDF page")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        let page = try XCTUnwrap(doc.page(at: 0))
        if rotation != 0 {
            page.rotation = rotation
        }
        return page
    }

    private func writePDF(pages: [(width: CGFloat, height: CGFloat, rotation: Int)], to url: URL) throws {
        let doc = PDFDocument()
        for (idx, spec) in pages.enumerated() {
            let page = try makePDFPage(width: spec.width, height: spec.height, rotation: spec.rotation)
            doc.insert(page, at: idx)
        }
        XCTAssertTrue(doc.write(to: url))
    }

    private func makeBlock(
        markdown: String,
        url: URL,
        frame: CGRect
    ) async throws -> (EmbeddedPDFBlockView, EmbeddedPDFKitView) {
        _ = NSApplication.shared
        let embed = try XCTUnwrap(MarkdownPDFEmbed.parse(markdown).first)
        let block = EmbeddedPDFBlockView(frame: frame)
        block.configure(embed, url: url)
        block.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        let pdfView = try XCTUnwrap(block.subviews.compactMap { $0 as? EmbeddedPDFKitView }.first)
        return (block, pdfView)
    }

    private func allButtons(in root: NSView) -> [NSButton] {
        root.subviews.compactMap { $0 as? NSButton } + root.subviews.flatMap { allButtons(in: $0) }
    }

    private func effectiveViewportSize(of pdfView: PDFView) -> CGSize {
        if let scroll = pdfView.subviews.compactMap({ $0 as? NSScrollView }).first,
           scroll.contentSize.width > 0, scroll.contentSize.height > 0 {
            return scroll.contentSize
        }
        return pdfView.bounds.size
    }

    func testOrientationDetectionAndScaleCalculation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Portrait A4 (595x842) -> fits height
        let portraitMem = try makePDFPage(width: 595, height: 842)
        XCTAssertTrue(EmbeddedPDFBlockView.shouldFitHeight(for: portraitMem))
        let portraitScale = EmbeddedPDFBlockView.defaultFitScale(
            for: portraitMem,
            viewportSize: CGSize(width: 700, height: 300)
        )
        XCTAssertEqual(portraitScale, (300 - 12) / 842.0, accuracy: 0.001)

        // 2. Landscape slide (842x595) -> fits width
        let landscapeMem = try makePDFPage(width: 842, height: 595)
        XCTAssertFalse(EmbeddedPDFBlockView.shouldFitHeight(for: landscapeMem))
        let landscapeScale = EmbeddedPDFBlockView.defaultFitScale(
            for: landscapeMem,
            viewportSize: CGSize(width: 700, height: 300)
        )
        XCTAssertEqual(landscapeScale, (700 - 18) / 842.0, accuracy: 0.001)

        // 3. Square page (500x500) -> counts as landscape (fits width)
        let squareMem = try makePDFPage(width: 500, height: 500)
        XCTAssertFalse(EmbeddedPDFBlockView.shouldFitHeight(for: squareMem))
        let squareScale = EmbeddedPDFBlockView.defaultFitScale(
            for: squareMem,
            viewportSize: CGSize(width: 600, height: 200)
        )
        XCTAssertEqual(squareScale, (600 - 18) / 500.0, accuracy: 0.001)

        // 4. Rotated page (595x842 with /Rotate 90 -> 842x595 landscape)
        let rotatedMem = try makePDFPage(width: 595, height: 842, rotation: 90)
        XCTAssertFalse(EmbeddedPDFBlockView.shouldFitHeight(for: rotatedMem))

        let diskURL = dir.appendingPathComponent("Rotated.pdf")
        try writePDF(pages: [(595, 842, 90)], to: diskURL)
        let reloaded = try XCTUnwrap(PDFDocument(url: diskURL))
        let reloadedRotatedPage = try XCTUnwrap(reloaded.page(at: 0))
        let displayed = EmbeddedPDFBlockView.displayedPageSize(of: reloadedRotatedPage)
        XCTAssertGreaterThan(displayed.width, displayed.height)
        XCTAssertFalse(EmbeddedPDFBlockView.shouldFitHeight(for: reloadedRotatedPage))

        // 5. Very narrow block -> clamped to >= 0.1, no crash
        let narrowScale = EmbeddedPDFBlockView.defaultFitScale(
            for: landscapeMem,
            viewportSize: CGSize(width: 20, height: 300)
        )
        XCTAssertTrue(narrowScale.isFinite)
        XCTAssertEqual(narrowScale, 0.1, accuracy: 0.001)
    }

    func testEmbeddedPortraitFitsHeightAndLandscapeFitsWidthInBlock() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let portraitURL = dir.appendingPathComponent("Portrait.pdf")
        try writePDF(pages: [(595, 842, 0)], to: portraitURL)
        let (pBlock, pView) = try await makeBlock(
            markdown: "![[Portrait.pdf#height=400]]",
            url: portraitURL,
            frame: CGRect(x: 0, y: 0, width: 700, height: 400)
        )
        _ = pBlock
        let pExpected = EmbeddedPDFBlockView.defaultFitScale(
            for: try XCTUnwrap(pView.document?.page(at: 0)),
            displayBox: pView.displayBox,
            viewportSize: effectiveViewportSize(of: pView)
        )
        XCTAssertEqual(pView.scaleFactor, pExpected, accuracy: 0.005)
        // Portrait fit height is significantly smaller than fitting width (682 / 595 = 1.14)
        XCTAssertLessThan(pView.scaleFactor, 0.6)

        let landscapeURL = dir.appendingPathComponent("Landscape.pdf")
        try writePDF(pages: [(842, 595, 0)], to: landscapeURL)
        let (lBlock, lView) = try await makeBlock(
            markdown: "![[Landscape.pdf#height=300]]",
            url: landscapeURL,
            frame: CGRect(x: 0, y: 0, width: 700, height: 300)
        )
        _ = lBlock
        let lExpected = EmbeddedPDFBlockView.defaultFitScale(
            for: try XCTUnwrap(lView.document?.page(at: 0)),
            displayBox: lView.displayBox,
            viewportSize: effectiveViewportSize(of: lView)
        )
        XCTAssertEqual(lView.scaleFactor, lExpected, accuracy: 0.005)
    }

    func testMixedOrientationUsesFirstDisplayedPageFragment() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let mixedURL = dir.appendingPathComponent("Mixed.pdf")
        try writePDF(
            pages: [
                (595, 842, 0), // page 1: portrait
                (595, 842, 0), // page 2: portrait
                (842, 595, 0), // page 3: landscape
            ],
            to: mixedURL
        )

        // Frame width=700, height=300 => content height = 237 (portrait fits height ~0.27; landscape fits width ~0.81)
        let frame = CGRect(x: 0, y: 0, width: 700, height: 300)
        let (_, page1View) = try await makeBlock(markdown: "![[Mixed.pdf#height=300]]", url: mixedURL, frame: frame)
        let (_, page3View) = try await makeBlock(markdown: "![[Mixed.pdf#page=3&height=300]]", url: mixedURL, frame: frame)

        // Page 1 uses portrait fit-to-height (~0.27); Page 3 uses landscape fit-to-width (~0.81)
        XCTAssertLessThan(page1View.scaleFactor, 0.4)
        XCTAssertGreaterThan(page3View.scaleFactor, 0.7)
    }

    func testManualZoomPreservedOnResizeAndResetOnFitButtonOrDoubleClick() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("Deck.pdf")
        try writePDF(pages: [(842, 595, 0)], to: url)

        let (block, pdfView) = try await makeBlock(
            markdown: "![[Deck.pdf#height=320]]",
            url: url,
            frame: CGRect(x: 0, y: 0, width: 640, height: 320)
        )
        let initialFit = pdfView.scaleFactor

        // 1. Resizing before manual zoom refits to new block width
        block.setFrameSize(NSSize(width: 480, height: 320))
        block.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        let resizedFit = pdfView.scaleFactor
        XCTAssertLessThan(resizedFit, initialFit)

        // 2. Manual zoom in, then resize -> zoom stays preserved
        let buttons = allButtons(in: block)
        let zoomIn = try XCTUnwrap(buttons.first { $0.toolTip == "Zoom In" })
        let fitButton = try XCTUnwrap(buttons.first { $0.toolTip == "Fit" })

        zoomIn.performClick(nil)
        try await Task.sleep(for: .milliseconds(60))
        let manualScale = pdfView.scaleFactor
        XCTAssertGreaterThan(manualScale, resizedFit)

        block.setFrameSize(NSSize(width: 760, height: 320))
        block.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(pdfView.scaleFactor, manualScale, accuracy: 0.001)

        // 3. Toolbar Fit button refits at current block width
        fitButton.performClick(nil)
        try await Task.sleep(for: .milliseconds(60))
        let wideFit = EmbeddedPDFBlockView.defaultFitScale(
            for: try XCTUnwrap(pdfView.document?.page(at: 0)),
            displayBox: pdfView.displayBox,
            viewportSize: effectiveViewportSize(of: pdfView)
        )
        XCTAssertEqual(pdfView.scaleFactor, wideFit, accuracy: 0.005)

        // 4. Manual zoom then double-click on EmbeddedPDFKitView refits
        zoomIn.performClick(nil)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThan(pdfView.scaleFactor, wideFit)

        let doubleClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 2,
            pressure: 1.0
        ))
        pdfView.mouseDown(with: doubleClick)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(pdfView.scaleFactor, wideFit, accuracy: 0.005)

        // 5. Very narrow block mount clamps to >= 0.1 without crashing
        block.setFrameSize(NSSize(width: 24, height: 320))
        block.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThanOrEqual(pdfView.scaleFactor, 0.1)
        XCTAssertTrue(pdfView.scaleFactor.isFinite)
    }
}
