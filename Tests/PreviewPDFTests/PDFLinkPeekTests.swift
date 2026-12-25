import PDFKit
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class PDFLinkPeekTests: XCTestCase {
    private let everyPage = ["", "", ""]

    // MARK: Which links

    func testFindsLinksWithAnActionOrADestinationAndNoOthers() throws {
        let inside = ["/Dest[4 0 R/XYZ 50 120 0]", "/A<</S/GoTo/D[4 0 R/XYZ 50 120 0]>>"]
        let elsewhere = [
            "/A<</S/URI/URI(https://example.com)>>", "/A<</S/URI/URI(two.pdf)>>", "/A<</S/Launch/F(two.pdf)>>",
            "/A<</S/GoToR/F(two.pdf)/D[2/Fit]>>", "/A<</S/Named/N/NextPage>>",
            // A named place, an object and a page number that the document does not have.
            "/A<</S/URI/URI(https://example.com)>>/Dest[4 0 R/XYZ 50 120 0]", "/A<</S/GoTo/D/missing>>", "/Dest[99 0 R/XYZ 50 120 0]", "/Dest[40/XYZ 50 120 0]"
        ]
        for link in inside + elsewhere {
            let document = try Self.document(link: link, pages: everyPage)
            let annotation = try XCTUnwrap(document.page(at: 0)?.annotations.first)
            let before = Self.withoutSaveMarks(document)
            let target = PDFLinkTarget(of: annotation, in: document)
            XCTAssertEqual(Self.withoutSaveMarks(document), before, "Looking at a link must not change the file: \(link)")
            XCTAssertEqual(target != nil, inside.contains(link), link)
            if let target {
                XCTAssertEqual(document.index(for: target.page), 1, link)
                XCTAssertEqual(target.point, CGPoint(x: 50, y: 120), link)
            }
        }
    }

    func testOnlyLinksCountAndOnlyIntoTheSameDocument() throws {
        let document = try Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage)
        let link = try XCTUnwrap(document.page(at: 0)?.annotations.first)
        XCTAssertNil(PDFLinkTarget(of: link, in: PDFDocument()))
        XCTAssertNil(PDFLinkTarget(of: link, in: nil))
        let note = PDFAnnotation(bounds: link.bounds, forType: .highlight, withProperties: nil)
        note.destination = link.destination
        XCTAssertNil(PDFLinkTarget(of: note, in: document))
    }

    // MARK: Which place

    func testPlaceFollowsRotationAndCropping() throws {
        // The crop box is 300 by 500 points and starts at (100, 200). The target is 30 points from its left
        // edge and 40 from its top.
        let places: [Int: CGPoint] = [
            0: CGPoint(x: 30, y: 40), 90: CGPoint(x: 460, y: 30),
            180: CGPoint(x: 270, y: 460), 270: CGPoint(x: 40, y: 270)
        ]
        for (rotation, expected) in places {
            let target = try target("/Dest[4 0 R/XYZ 130 660 0]", page: "/CropBox[100 200 400 700]/Rotate \(rotation)")
            XCTAssertEqual(target.positionFromTopLeft.x, expected.x, accuracy: 0.01, "\(rotation)")
            XCTAssertEqual(target.positionFromTopLeft.y, expected.y, accuracy: 0.01, "\(rotation)")
        }
    }

    func testPlaceWithoutAPointIsTheTopOfThePageAsShown() throws {
        for rotation in [0, 90, 180, 270] {
            for link in ["/Dest[4 0 R/Fit]", "/Dest[4 0 R/XYZ null null null]"] {
                let target = try target(link, page: "/Rotate \(rotation)")
                XCTAssertEqual(target.positionFromTopLeft, .zero, "\(link) \(rotation)")
            }
        }
        XCTAssertEqual(try target("/Dest[4 0 R/XYZ null 700 null]", page: "").positionFromTopLeft, CGPoint(x: 0, y: 92))
        XCTAssertEqual(try target("/Dest[4 0 R/XYZ 80 null null]", page: "").positionFromTopLeft, CGPoint(x: 80, y: 0))
        // On a page turned sideways, the horizontal coordinate decides the height.
        XCTAssertEqual(try target("/Dest[4 0 R/XYZ null 700 null]", page: "/Rotate 90").positionFromTopLeft.y, 0)
    }

    func testPlaceOutsideThePageStaysOnIt() throws {
        XCTAssertEqual(try target("/Dest[4 0 R/XYZ -50 5000 0]", page: "").positionFromTopLeft, .zero)
        XCTAssertEqual(try target("/Dest[4 0 R/XYZ 5000 -50 0]", page: "").positionFromTopLeft, CGPoint(x: 612, y: 792))
    }

    // MARK: The picture

    func testPreviewStartsJustAboveThePlaceAndEndsWithThePage() async throws {
        let middle = try await loadedView(for: "/Dest[4 0 R/XYZ 72 500 0]")
        let page = try XCTUnwrap(middle.documentView)
        let scale = page.frame.height / 792
        XCTAssertGreaterThan(scale, 420.0 / 612, "The margins are cut, so the text is larger than on a page fitted to the width")
        XCTAssertLessThanOrEqual(scale, 1.5 * 420 / 612 + 0.001)
        XCTAssertEqual(middle.documentVisibleRect.minY, (792 - 500) * scale - PDFLinkPeekView.leadingSpace, accuracy: 1)

        let bottom = try await loadedView(for: "/Dest[4 0 R/XYZ 72 20 0]")
        XCTAssertEqual(bottom.documentVisibleRect.maxY, try XCTUnwrap(bottom.documentView).frame.height, accuracy: 1)
        let top = try await loadedView(for: "/Dest[4 0 R/Fit]")
        XCTAssertEqual(top.documentVisibleRect.minY, 0)
    }

    func testMarginsAreCutAroundWhatThePageShows() throws {
        let text = "0 0 0 rg 150 100 300 600 re f"
        for isDark in [false, true] {
            let picture = try XCTUnwrap(picture(of: text, isDark: isDark))
            // 324 points with its margin, but no more than one and a half times larger.
            XCTAssertEqual(picture.columns.length, 408, accuracy: 0.5)
            XCTAssertEqual(picture.columns.start, 96, accuracy: 1.5)
            let wide = try XCTUnwrap(self.picture(of: "0 0 0 rg 50 100 500 600 re f", isDark: isDark))
            XCTAssertEqual(wide.columns.start, 38, accuracy: 1.5)
            XCTAssertEqual(wide.columns.length, 524, accuracy: 2)
            for full in ["", "0.2 0.4 0.8 rg 0 0 612 792 re f"] {
                let picture = try XCTUnwrap(self.picture(of: full, isDark: isDark))
                XCTAssertEqual(picture.columns.start, 0)
                XCTAssertEqual(picture.columns.length, 612)
            }
        }
    }

    func testPreviewUsesThePageColorsOfTheTab() throws {
        for (isDark, expected) in [(false, 1.0), (true, PDFDarkPalette.paper)] {
            let image = try XCTUnwrap(picture(of: "", isDark: isDark)).image
            let blue = try XCTUnwrap(image.dataProvider?.data as Data?).first
            XCTAssertEqual(Double(try XCTUnwrap(blue)) / 255, expected, accuracy: 0.01)
        }
    }

    func testAWidePageGetsAShorterPreviewAndAHugeOneStaysSmallInMemory() throws {
        let slide = PDFLinkPeekView(try target("/Dest[4 0 R/Fit]", page: "/MediaBox[0 0 960 540]"), usesDarkPages: false)
        XCTAssertEqual(slide.frame.size, CGSize(width: 420, height: 420.0 * 540 / 960))
        let scroll = try target("/Dest[4 0 R/Fit]", page: "/MediaBox[0 0 100 14000]")
        let picture = try XCTUnwrap(PDFLinkPeekPage(page: scroll.page, isDark: false).picture())
        XCTAssertLessThanOrEqual(picture.image.height, 8192)
    }

    // MARK: Pointing

    func testCommandOpensThePreviewAndLettingGoClosesIt() async throws {
        let reader = try Reader(document: Self.document(link: "/Dest[4 0 R/XYZ 72 500 0]", pages: everyPage))
        defer { reader.close() }
        let view = reader.view
        let before = try XCTUnwrap(Self.withoutSaveMarks(view.document))
        let responder = reader.window.firstResponder
        // PDFKit finishes its first layout on the next turn of the run loop, which moves the page.
        try await Task.sleep(for: .milliseconds(200))

        reader.point(at: reader.link, [])
        XCTAssertFalse(view.linkPeek.isShown, "Pointing alone does nothing")
        reader.point(at: reader.link, .command)
        XCTAssertTrue(view.linkPeek.isShown)
        XCTAssertTrue(reader.window.firstResponder === responder)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(view.linkPeek.isShown)
        XCTAssertEqual(Self.withoutSaveMarks(view.document), before, "Drawing the page must not change the document")
        XCTAssertEqual(view.document?.index(for: try XCTUnwrap(view.currentPage)), 0)
        reader.point(at: reader.link, [])
        XCTAssertFalse(view.linkPeek.isShown)

        reader.point(at: reader.link, .command)
        XCTAssertTrue(view.linkPeek.isShown)
        reader.point(at: CGPoint(x: reader.link.x, y: reader.link.y - 200), .command)
        XCTAssertFalse(view.linkPeek.isShown, "Moving away closes it")
        XCTAssertEqual(Self.withoutSaveMarks(view.document), before)
    }

    func testClickingTheLinkStillJumps() throws {
        let reader = try Reader(document: Self.document(link: "/Dest[5 0 R/XYZ 72 500 0]", pages: everyPage))
        defer { reader.close() }
        reader.point(at: reader.link, .command)
        XCTAssertTrue(reader.view.linkPeek.isShown)
        reader.view.perform(try XCTUnwrap(reader.view.document?.page(at: 0)?.annotations.first?.action))
        XCTAssertEqual(reader.view.document?.index(for: try XCTUnwrap(reader.view.currentPage)), 2)
        XCTAssertFalse(reader.view.linkPeek.isShown, "The page moved away from under it")
        XCTAssertTrue(reader.view.canGoBack)
    }

    func testScrollingClosesThePreviewAndKeepsItClosedUntilItStops() throws {
        let reader = try Reader(document: Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage))
        defer { reader.close() }
        reader.point(at: reader.link, .command)
        XCTAssertTrue(reader.view.linkPeek.isShown)
        let clip = try XCTUnwrap(reader.view.documentView?.enclosingScrollView?.contentView)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY - 5))
        XCTAssertFalse(reader.view.linkPeek.isShown)
        reader.point(at: reader.link, .command)
        XCTAssertFalse(reader.view.linkPeek.isShown)
        reader.view.linkPeekLastScroll -= 1
        reader.point(at: reader.link, .command)
        XCTAssertTrue(reader.view.linkPeek.isShown)
    }

    func testArmedToolsKeepThePreviewClosed() throws {
        let reader = try Reader(document: Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage))
        defer { reader.close() }
        for mode in [PDFInteractionMode.highlight, .ink, .eraseInk, .redact, .stickyNote, .freeText, .placeImage, .arrow] {
            reader.view.interactionMode = mode
            reader.point(at: reader.link, .command)
            XCTAssertFalse(reader.view.linkPeek.isShown, mode.rawValue)
        }
        reader.view.interactionMode = .browse
        reader.view.isPencilEraserActive = true
        reader.point(at: reader.link, .command)
        XCTAssertFalse(reader.view.linkPeek.isShown)
        reader.view.isPencilEraserActive = false
        reader.view.linkPeekPressedButtons = { 1 }
        reader.point(at: reader.link, .command)
        XCTAssertFalse(reader.view.linkPeek.isShown, "A click or drag is under way")
        reader.view.linkPeekPressedButtons = { 0 }
        reader.point(at: reader.link, .command)
        XCTAssertTrue(reader.view.linkPeek.isShown)

        var armed = reader.canvas
        armed.interactionMode = .ink
        reader.coordinator.update(reader.view, from: armed)
        XCTAssertFalse(reader.view.linkPeek.isShown, "A tool picked with the keyboard closes it")
    }

    func testPreviewClosesWithItsDocument() throws {
        let document = try Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage)
        let reader = try Reader(document: document)
        defer { reader.close() }
        reader.point(at: reader.link, .command)
        XCTAssertTrue(reader.view.linkPeek.isShown)
        let other = PDFCanvasView(document: nil, currentPageIndex: .constant(0), zoomScale: .constant(1))
        reader.coordinator.update(reader.view, from: other)
        XCTAssertFalse(reader.view.linkPeek.isShown)

        let second = try Reader(document: document)
        second.point(at: second.link, .command)
        XCTAssertTrue(second.view.linkPeek.isShown)
        second.close()
        XCTAssertFalse(second.view.linkPeek.isShown)
        XCTAssertNil(second.view.linkPeekMonitor)
    }

    func testSomethingDrawnOverALinkIsNotTheLink() throws {
        let reader = try Reader(document: Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage))
        defer { reader.close() }
        XCTAssertNotNil(reader.view.peekableLink(at: reader.link))
        let page = try XCTUnwrap(reader.view.document?.page(at: 0))
        let link = try XCTUnwrap(page.annotations.first)
        page.addAnnotation(PDFAnnotation(bounds: link.bounds, forType: .highlight, withProperties: nil))
        XCTAssertNil(reader.view.peekableLink(at: reader.link))
        // The same answer PDFKit gives for a click there.
        XCTAssertFalse(reader.view.areaOfInterest(for: reader.link).contains(.linkArea))
    }

    // MARK: Helpers

    @MainActor
    private final class Reader {
        let canvas: PDFCanvasView
        let coordinator: PDFCanvasView.Coordinator
        let view: InteractivePDFView
        let window: NSWindow
        let link: CGPoint
        private let originalPointer = FileHoverPreview.pointer

        init(document: PDFDocument) throws {
            canvas = PDFCanvasView(document: document, currentPageIndex: .constant(0), zoomScale: .constant(1))
            coordinator = canvas.makeCoordinator()
            view = coordinator.makePDFView()
            view.linkPeekPressedButtons = { 0 }
            window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 700, height: 800), styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            view.frame = CGRect(x: 0, y: 0, width: 700, height: 800)
            window.contentView = view
            window.orderFrontRegardless()
            coordinator.update(view, from: canvas)
            view.layoutSubtreeIfNeeded()
            let page = try XCTUnwrap(document.page(at: 0))
            view.go(to: page)
            let bounds = view.convert(try XCTUnwrap(page.annotations.first).bounds, from: page)
            link = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        func point(at place: CGPoint, _ modifiers: NSEvent.ModifierFlags) {
            let location = window.convertPoint(toScreen: view.convert(place, to: nil))
            FileHoverPreview.pointer = { (location, modifiers) }
            view.updateLinkPeek(at: place, modifiers: modifiers)
        }

        func close() {
            coordinator.tearDown(view)
            window.close()
            FileHoverPreview.pointer = originalPointer
        }
    }

    private func target(_ link: String, page: String) throws -> PDFLinkTarget {
        let document = try Self.document(link: link, pages: ["", page, ""])
        let target = try XCTUnwrap(PDFLinkTarget(of: XCTUnwrap(document.page(at: 0)?.annotations.first), in: document))
        // A page does not keep its document alive.
        addTeardownBlock { _ = document }
        return target
    }

    private func loadedView(for link: String) async throws -> PDFLinkPeekView {
        let document = try Self.document(link: link, pages: everyPage, content: "0 0 0 rg 72 72 468 648 re f")
        let target = try XCTUnwrap(PDFLinkTarget(of: XCTUnwrap(document.page(at: 0)?.annotations.first), in: document))
        let view = PDFLinkPeekView(target, usesDarkPages: false)
        await view.rendering?.value
        return view
    }

    private func picture(of content: String, isDark: Bool) throws -> PDFLinkPeekPicture? {
        let document = try Self.document(link: "/Dest[4 0 R/Fit]", pages: everyPage, content: content)
        return PDFLinkPeekPage(page: try XCTUnwrap(document.page(at: 1)), isDark: isDark).picture()
    }

    /// The document as it would be saved, without the identifier and the dates that every save renews.
    private static func withoutSaveMarks(_ document: PDFDocument?) -> String? {
        document?.dataRepresentation().map { String(decoding: $0, as: UTF8.self) }?
            .replacing(/\/ID \[[^\]]*\]/, with: "")
            .replacing(/D:\d{14}Z/, with: "")
    }

    /// A letter-size PDF with one link on its first page. `pages` adds keys to each page.
    /// The pages are objects 3, 4, 5 and so on.
    static func document(link: String, pages: [String], content: String = "") throws -> PDFDocument {
        let first = 3, stream = first + pages.count, annotation = stream + 1
        var objects = [
            "<</Type/Catalog/Pages 2 0 R>>",
            "<</Type/Pages/Kids[\(pages.indices.map { "\(first + $0) 0 R" }.joined(separator: " "))]/Count \(pages.count)>>"
        ]
        for (index, keys) in pages.enumerated() {
            let box = keys.contains("/MediaBox") ? "" : "/MediaBox[0 0 612 792]"
            let links = index == 0 ? "/Annots[\(annotation) 0 R]" : ""
            objects.append("<</Type/Page/Parent 2 0 R\(box)\(keys)\(links)/Contents \(stream) 0 R>>")
        }
        objects.append("<</Length \(content.utf8.count)>>stream\n\(content)\nendstream")
        objects.append("<</Type/Annot/Subtype/Link/Rect[200 600 300 620]\(link)>>")
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        let count = objects.count + 1
        text += "xref\n0 \(count)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        text += "trailer<</Size \(count)/Root 1 0 R>>\nstartxref\n\(start)\n%%EOF"
        return try XCTUnwrap(PDFDocument(data: Data(text.utf8)))
    }
}
