import AppKit
import PDFKit
@testable import PreviewPDF
import XCTest

/// PDFKit multiplies highlights with the page below them. On dark paper that hid the highlight and tinted its text.
@MainActor
final class PDFDarkHighlightTests: XCTestCase {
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
}
