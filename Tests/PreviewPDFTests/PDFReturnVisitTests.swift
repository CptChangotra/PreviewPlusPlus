import AppKit
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

/// Switching tabs builds a new view for a document that is already loaded. Left to itself, PDFKit then
/// waits about a quarter of a second before it asks for the pages.
@MainActor
final class PDFReturnVisitTests: XCTestCase {
    private struct Canvas: View {
        let id: Int
        let document: PDFDocument
        let page: Int
        var onApplied: () -> Void
        var onView: (InteractivePDFView?) -> Void

        var body: some View {
            PDFCanvasView(
                document: document,
                currentPageIndex: .constant(page),
                zoomScale: .constant(1),
                zoomMode: .constant(.custom),
                onOpenZoomApplied: onApplied,
                onViewRegistered: onView
            )
            .id(id)
        }
    }

    func testReturningToADocumentLaysOutItsPagesAtOnceAndKeepsThePlace() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 500, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        var host: NSHostingView<Canvas>?
        var view: InteractivePDFView?
        defer {
            window.contentView = nil
            window.close()
        }

        /// The page layers that exist one turn after the view has its opening zoom.
        func show(_ id: Int, _ document: PDFDocument, page: Int) -> Int {
            var layers: Int?
            let canvas = Canvas(id: id, document: document, page: page, onApplied: {
                DispatchQueue.main.async { layers = Self.pageLayerCount(in: view?.layer) }
            }, onView: { if let registered = $0 { view = registered } })
            if let host {
                host.rootView = canvas
            } else {
                let created = NSHostingView(rootView: canvas)
                host = created
                window.contentView = created
                window.orderFrontRegardless()
            }
            let deadline = Date().addingTimeInterval(5)
            while layers == nil, Date() < deadline { spin(0.005) }
            return layers ?? -1
        }

        func place() throws -> (page: Int, scroll: NSPoint) {
            spin(0.5)
            let shown = try XCTUnwrap(view)
            let current = try XCTUnwrap(shown.currentPage)
            let clip = try XCTUnwrap(shown.documentView?.enclosingScrollView?.contentView)
            return (try XCTUnwrap(shown.document).index(for: current), clip.bounds.origin)
        }

        let first = try makeDocument()
        let second = try makeDocument()
        var id = 0
        /// Shows the second document, then returns to page 4 of the first.
        func leaveAndReturn() throws -> (page: Int, scroll: NSPoint) {
            id += 1
            XCTAssertGreaterThan(show(id, second, page: 0), 0)
            spin(0.5)
            id += 1
            XCTAssertGreaterThan(show(id, first, page: 3), 0)
            return try place()
        }

        XCTAssertGreaterThan(show(id, first, page: 3), 0)
        spin(0.5)
        let once = try leaveAndReturn()
        let again = try leaveAndReturn()

        XCTAssertEqual(once.page, 3)
        XCTAssertEqual(again.page, 3)
        XCTAssertEqual(again.scroll.x, once.scroll.x, accuracy: 1)
        XCTAssertEqual(again.scroll.y, once.scroll.y, accuracy: 1)
    }

    private static func pageLayerCount(in layer: CALayer?) -> Int {
        guard let layer else { return 0 }
        let own = NSStringFromClass(type(of: layer)) == "PDFPageLayer" ? 1 : 0
        return (layer.sublayers ?? []).reduce(own) { $0 + pageLayerCount(in: $1) }
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
    }

    private func makeDocument() throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0..<6 {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 72, y: 600, width: 300, height: 80))
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }
}
