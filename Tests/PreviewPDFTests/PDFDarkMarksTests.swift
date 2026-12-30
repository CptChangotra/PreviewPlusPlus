import AppKit
import PDFKit
@testable import PreviewPDF
import XCTest

/// PDFKit multiplies highlights with the page below them. On dark paper that hid the highlight and tinted its text.
@MainActor
final class PDFDarkMarksTests: XCTestCase {
    private let yellow = NSColor(srgbRed: 1, green: 0.9, blue: 0.35, alpha: 1)

    private func highlights(in view: PDFView) -> [(filter: String, color: NSColor)] {
        var found: [(String, NSColor)] = []
        func walk(_ layer: CALayer) {
            if NSStringFromClass(type(of: layer)) == "PDFPageLayerMarkupAnnotationEffect",
               let color = layer.sublayers?.first?.backgroundColor.flatMap(NSColor.init(cgColor:)) {
                found.append((layer.compositingFilter as? String ?? "", color))
            }
            layer.sublayers?.forEach(walk)
        }
        view.layer.map(walk)
        return found
    }

    private func assertHighlight(
        in view: PDFView, _ filter: String, _ expected: NSColor, _ message: String, line: UInt = #line
    ) {
        func matches() -> Bool {
            let found = highlights(in: view)
            return found.count == 1 && found[0].filter == filter
                && TextBoxColorMath.colorsEqual(found[0].color, expected, tolerance: 0.02)
        }
        let deadline = Date().addingTimeInterval(5)
        while !matches(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        // PDFKit may set its own color a moment later.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(matches(), "\(message): \(highlights(in: view))", line: line)
    }

    func testHighlightsKeepTheirDarkColorThroughEditsAndSwitches() throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 200, height: 200), for: .mediaBox)
        let document = PDFDocument()
        document.insert(page, at: 0)
        let canvas = PDFCanvasView(
            document: document, currentPageIndex: .constant(0), zoomScale: .constant(1), interactionMode: .browse
        )
        let coordinator = canvas.makeCoordinator()
        let view = coordinator.makePDFView()
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        let window = NSWindow(
            contentRect: CGRect(x: -5000, y: -5000, width: 300, height: 300),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        view.setDarkPages(true, refreshExistingTiles: false)
        view.document = document
        func dark(_ color: NSColor) -> NSColor { PDFPageAppearance.displayColor(color, usesDarkPages: true) }

        let highlight = PDFAnnotation(bounds: CGRect(x: 20, y: 100, width: 80, height: 20), forType: .highlight, withProperties: nil)
        highlight.color = yellow
        page.addAnnotation(highlight)
        view.annotationsChanged(on: page)
        assertHighlight(in: view, "lightenBlendMode", dark(yellow), "Added on a dark page")

        let pink = NSColor(srgbRed: 1, green: 0.6, blue: 0.7, alpha: 1)
        highlight.color = pink
        assertHighlight(in: view, "lightenBlendMode", dark(pink), "New color")

        view.setDarkPages(false, refreshExistingTiles: true)
        assertHighlight(in: view, "multiplyBlendMode", pink, "Light again")

        view.setDarkPages(true, refreshExistingTiles: true)
        assertHighlight(in: view, "lightenBlendMode", dark(pink), "Dark again")
        withExtendedLifetime(coordinator) {}
    }

    /// Opening a file adds the marks at some later moment, with no layout or edit afterwards to hang on to.
    func testMarksInAnOpenedFileSelectionsAndSearchHitsAreRecolored() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("selected found" as NSString).draw(at: CGPoint(x: 20, y: 150), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
        context.endPDFPage()
        context.closePDF()
        let source = try XCTUnwrap(PDFDocument(data: data as Data))
        for type in [PDFAnnotationSubtype.highlight, .underline, .strikeOut] {
            let mark = PDFAnnotation(bounds: CGRect(x: 20, y: 60, width: 80, height: 16), forType: type, withProperties: nil)
            mark.color = type == .highlight ? yellow : .black
            source.page(at: 0)?.addAnnotation(mark)
        }
        let document = try XCTUnwrap(PDFDocument(data: XCTUnwrap(source.dataRepresentation())))
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let window = NSWindow(
            contentRect: CGRect(x: -5000, y: -5000, width: 300, height: 300),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        view.setDarkPages(true, refreshExistingTiles: false)
        view.document = document
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        view.setCurrentSelection(try XCTUnwrap(document.findString("selected", withOptions: []).first), animate: false)
        let hit = try XCTUnwrap(document.findString("found", withOptions: []).first)
        hit.color = .systemYellow
        view.highlightedSelections = [hit]
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))

        func blended(_ filter: String) -> [CGColor] {
            var found: [CGColor] = []
            func walk(_ layer: CALayer) {
                if layer.compositingFilter as? String == filter { found += layer.sublayers?.compactMap(\.backgroundColor) ?? [] }
                layer.sublayers?.forEach(walk)
            }
            view.layer.map(walk)
            return found
        }
        XCTAssertEqual(blended("multiplyBlendMode").count, 0)
        XCTAssertEqual(blended("lightenBlendMode").count, 5, "Three marks, the selection and the search hit")
        let white = blended("lightenBlendMode").compactMap(NSColor.init(cgColor:))
            .filter { TextBoxColorMath.colorsEqual($0, .white, tolerance: 0.02) }
        XCTAssertEqual(white.count, 2, "Black lines turn white")

        XCTAssertTrue(view.darkMarks.isRunning)
        view.setDarkPages(false, refreshExistingTiles: false)
        XCTAssertFalse(view.darkMarks.isRunning, "Light pages need no watching")
        XCTAssertEqual(blended("lightenBlendMode").count, 0)
        view.setDarkPages(true, refreshExistingTiles: false)
        window.contentView = nil
        XCTAssertFalse(view.darkMarks.isRunning, "A view that left its window stops")
        window.orderOut(nil)
    }

    /// PDFKit sets the paper color again on scroll steps and when the pointer enters or leaves a mark, and adds the
    /// marks of a new page while a frame is being put together. One frame in the wrong color is a flicker.
    func testNoFrameShowsPaperColorsWhileScrollingOrHovering() throws {
        let document = PDFDocument()
        for index in 0..<8 {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 300, height: 300), for: .mediaBox)
            let mark = PDFAnnotation(bounds: CGRect(x: 40, y: 140, width: 200, height: 30), forType: .highlight, withProperties: nil)
            mark.color = yellow
            page.addAnnotation(mark)
            page.addAnnotation(makeBox(CGRect(x: 40, y: 60, width: 90, height: 24)))
            document.insert(page, at: index)
        }
        let (view, window) = show(document)
        defer { window.orderOut(nil) }
        nonisolated(unsafe) var wrong: [String] = [], marks = 0, frames = 0
        nonisolated(unsafe) var step = "opening"
        @MainActor func look(_ moment: String) {
            func walk(_ layer: CALayer) {
                let filter = layer.compositingFilter as? String
                for mark in layer.sublayers ?? [] where filter != nil {
                    guard let color = mark.backgroundColor.flatMap(NSColor.init(cgColor:)) else { continue }
                    marks += 1
                    let dark = PDFPageAppearance.displayColor(self.yellow, usesDarkPages: true)
                    if filter != "lightenBlendMode" || !TextBoxColorMath.colorsEqual(color, dark, tolerance: 0.02) {
                        wrong.append("\(step), \(moment): highlight")
                    }
                }
                if NSStringFromClass(type(of: layer)) == "PDFPageLayerAnnotationEffect", layer.opacity != 0 {
                    wrong.append("\(step), \(moment): text box")
                }
                layer.sublayers?.forEach(walk)
            }
            view.layer.map(walk)
        }
        let afterCommit = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 2_000_500
        ) { _, _ in
            MainActor.assumeIsolated {
                frames += 1
                look("in a frame")
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), afterCommit, .commonModes)
        defer { CFRunLoopObserverInvalidate(afterCommit) }
        settle(0.6)

        step = "scrolling"
        let scroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let clip = scroll.contentView, start = clip.bounds.origin.y
        let down: CGFloat = start > 100 ? -1 : 1
        for offset in Array(stride(from: 0, through: 1600, by: 40)) + Array(stride(from: 1600, through: 0, by: -40)) {
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: start + down * CGFloat(offset)))
            scroll.reflectScrolledClipView(clip)
            look("at once")
            settle(0.01)
        }

        step = "hovering"
        let page = try XCTUnwrap(view.currentPage)
        for y in stride(from: 100, through: 210, by: 5) {
            let point = view.convert(view.convert(CGPoint(x: 100, y: y), from: page), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ))
            view.mouseMoved(with: event)
            look("at once")
            settle(0.01)
        }
        XCTAssertGreaterThan(marks, 200)
        XCTAssertGreaterThan(frames, 50)
        XCTAssertEqual(Set(wrong), [])
    }

    // MARK: - Text boxes, drawings and shapes

    private func pictures(in view: PDFView) -> [(picture: CALayer?, original: CALayer)] {
        var found: [(CALayer?, CALayer)] = []
        func walk(_ layer: CALayer) {
            let layers = layer.sublayers ?? []
            for (index, original) in layers.enumerated()
            where NSStringFromClass(type(of: original)) == "PDFPageLayerAnnotationEffect" {
                let next = index + 1 < layers.count ? layers[index + 1] : nil
                found.append((next?.name == "PreviewPlusPlusDarkMark" ? next : nil, original))
            }
            layers.forEach(walk)
        }
        view.layer.map(walk)
        return found
    }

    /// The average color of what is drawn, and how much of the picture that is.
    private func ink(of layer: CALayer?) throws -> (color: [Double], pixels: Int) {
        let image = try XCTUnwrap(layer?.contents) as! CGImage
        let context = try XCTUnwrap(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var sum = [0.0, 0, 0], count = 0
        for pixel in 0..<image.width * image.height where bytes[pixel * 4 + 3] > 240 {
            for channel in 0..<3 { sum[channel] += Double(bytes[pixel * 4 + channel]) }
            count += 1
        }
        return (sum.map { $0 / Double(max(1, count)) }, count)
    }

    private func show(_ document: PDFDocument) -> (InteractivePDFView, NSWindow) {
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        let window = NSWindow(
            contentRect: CGRect(x: -5000, y: -5000, width: 400, height: 400),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        view.setDarkPages(true, refreshExistingTiles: false)
        view.document = document
        return (view, window)
    }

    private func settle(_ seconds: TimeInterval = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func makeBox(_ rect: CGRect, border: CGFloat = 0, dashed: Bool = false) -> PDFFreeTextBoxAnnotation {
        let box = PDFFreeTextBoxAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
        box.contents = "Hello"
        box.font = NSFont(name: "Helvetica", size: 14)
        box.fontColor = .black
        box.color = .clear
        if border > 0 {
            let line = PDFBorder()
            line.lineWidth = border
            if dashed {
                line.style = .dashed
                line.dashPattern = [4, 3]
            }
            box.border = line
        }
        return box
    }

    func testBlackTextBoxesDrawingsAndShapesTurnWhiteOnEveryKindOfPage() throws {
        for (rotation, crop) in [(0, CGRect(x: 0, y: 0, width: 200, height: 200)), (90, CGRect(x: 15, y: 25, width: 170, height: 165))] {
            let page = PDFPage()
            page.setBounds(CGRect(x: 0, y: 0, width: 200, height: 200), for: .mediaBox)
            page.setBounds(crop, for: .cropBox)
            page.rotation = rotation
            let document = PDFDocument()
            document.insert(page, at: 0)
            page.addAnnotation(makeBox(CGRect(x: 30, y: 150, width: 70, height: 22)))
            page.addAnnotation(makeBox(CGRect(x: 30, y: 120, width: 70, height: 22), border: 1.5))
            page.addAnnotation(makeBox(CGRect(x: 30, y: 90, width: 70, height: 22), border: 5))
            page.addAnnotation(makeBox(CGRect(x: 30, y: 60, width: 70, height: 22), border: 1.5, dashed: true))
            let square = PDFAnnotation(bounds: CGRect(x: 120, y: 60, width: 50, height: 40), forType: .square, withProperties: nil)
            square.color = .black
            page.addAnnotation(square)
            let ink = PDFAnnotation(bounds: CGRect(x: 120, y: 120, width: 50, height: 40), forType: .ink, withProperties: nil)
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 5, y: 5))
            path.line(to: CGPoint(x: 45, y: 35))
            ink.add(path)
            ink.color = .black
            let border = PDFBorder()
            border.lineWidth = 3
            ink.border = border
            page.addAnnotation(ink)
            let note = PDFAnnotation(bounds: CGRect(x: 120, y: 30, width: 20, height: 20), forType: .text, withProperties: nil)
            note.color = .yellow
            page.addAnnotation(note)
            let (view, window) = show(document)
            settle(0.8)

            let shown = pictures(in: view)
            XCTAssertEqual(shown.count, 7)
            XCTAssertEqual(shown.filter { $0.picture == nil }.count, 1, "Only the sticky note keeps its colors, at rotation \(rotation)")
            for (picture, original) in shown {
                XCTAssertEqual(original.opacity, picture == nil ? 1 : 0)
                guard let picture else { continue }
                XCTAssertEqual(picture.frame, original.frame)
                let drawn = try self.ink(of: picture)
                XCTAssertGreaterThan(drawn.pixels, 10, "Nothing drawn at \(original.frame), rotation \(rotation)")
                XCTAssertGreaterThan(drawn.color.min() ?? 0, 235, "Not white at \(original.frame), rotation \(rotation)")
            }

            view.setDarkPages(false, refreshExistingTiles: false)
            XCTAssertTrue(pictures(in: view).allSatisfy { $0.picture == nil && $0.original.opacity == 1 }, "Light pages are PDFKit's own")
            window.orderOut(nil)
        }
    }

    func testPictureFollowsEditsMovesUndoAndDeletion() throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 200, height: 200), for: .mediaBox)
        let document = PDFDocument()
        document.insert(page, at: 0)
        let box = makeBox(CGRect(x: 30, y: 150, width: 90, height: 24))
        page.addAnnotation(box)
        let (view, window) = show(document)
        defer { window.orderOut(nil) }
        settle(0.8)
        let controller = TextBoxController(), undo = UndoManager()
        func drawn() throws -> (color: [Double], pixels: Int) { try ink(of: pictures(in: view).first?.picture) }
        let short = try drawn().pixels

        controller.begin(tabID: UUID(), document: document, pageIndex: 0, displayBox: .cropBox, annotation: box)
        controller.update(text: "Hello again")
        controller.commit(document: document, undoManager: undo) { view.annotationsChanged(on: page) }
        settle()
        let long = try drawn().pixels
        XCTAssertGreaterThan(long, short + 20, "The new text is shown")

        controller.select(box, in: UUID())
        controller.formatSelection(
            in: document, displayBox: .cropBox, undoManager: undo, apply: { $0.textColor = NSColor(srgbRed: 0.7, green: 0.1, blue: 0.1, alpha: 1) }
        ) { view.annotationsChanged(on: page) }
        settle()
        let red = try drawn().color
        XCTAssertGreaterThan(red[0], red[2] + 60, "Red stays red: \(red)")

        undo.undo()
        CATransaction.flush()
        settle()
        let white = try drawn().color
        XCTAssertGreaterThan(white.min() ?? 0, 235, "A display right after the change does not leave the old picture: \(white)")

        controller.change(box, bounds: box.bounds.offsetBy(dx: 40, dy: -60), on: page, displayBox: .cropBox, undoManager: undo) {
            view.annotationsChanged(on: page)
        }
        settle()
        let moved = try XCTUnwrap(pictures(in: view).first)
        let movedFrame = moved.original.frame
        XCTAssertEqual(moved.picture?.frame, movedFrame)

        undo.undo()
        settle()
        let back = try XCTUnwrap(pictures(in: view).first)
        XCTAssertEqual(back.picture?.frame, back.original.frame)
        XCTAssertNotEqual(back.original.frame, movedFrame)

        page.removeAnnotation(box)
        view.annotationsChanged(on: page)
        settle()
        XCTAssertTrue(pictures(in: view).isEmpty)
        func leftovers(_ layer: CALayer) -> Int {
            (layer.name == "PreviewPlusPlusDarkMark" ? 1 : 0) + (layer.sublayers ?? []).map(leftovers).reduce(0, +)
        }
        XCTAssertEqual(view.layer.map(leftovers), 0, "A deleted box leaves nothing behind")
    }
}
