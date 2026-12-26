import AppKit
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

/// Every page layer PDFKit creates must have its dark shield before the run loop turn that shows it
/// ends. These tests never call `annotationsChanged` or `syncDarkPaperBackingLayers`, which add the
/// shield themselves and would hide the bug.
@MainActor
final class PDFDarkPaperShieldTests: XCTestCase {
    private let shieldName = "PreviewPlusPlusDarkPaperBacking"

    private struct Canvas: View {
        let id: Int
        let document: PDFDocument
        let dark: Bool
        var mode: PDFDisplayMode = .singlePageContinuous
        var page = 0
        var onView: (InteractivePDFView?) -> Void

        var body: some View {
            PDFCanvasView(
                document: document,
                currentPageIndex: .constant(page),
                zoomScale: .constant(1),
                zoomMode: .constant(.custom),
                displayMode: mode,
                usesDarkPages: dark,
                onViewRegistered: onView
            )
            .id(id)
        }
    }

    private final class Stage {
        let window: NSWindow
        var view: InteractivePDFView?
        private var host: NSHostingView<Canvas>?

        @MainActor
        init() {
            _ = NSApplication.shared
            window = NSWindow(
                contentRect: NSRect(x: 80, y: 80, width: 360, height: 300),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
        }

        @MainActor
        func show(_ id: Int, _ document: PDFDocument, dark: Bool, mode: PDFDisplayMode = .singlePageContinuous, page: Int = 0) {
            let canvas = Canvas(id: id, document: document, dark: dark, mode: mode, page: page) { [weak self] view in
                if let view { self?.view = view }
            }
            if let host {
                host.rootView = canvas
            } else {
                let created = NSHostingView(rootView: canvas)
                host = created
                window.contentView = created
                window.orderFrontRegardless()
            }
        }

        @MainActor
        func close() {
            window.contentView = nil
            window.close()
        }
    }

    func testNewDarkCanvasShieldsEveryPageLayer() throws {
        let stage = Stage()
        defer { stage.close() }
        stage.show(1, try makeDocument(), dark: true)
        assertShielded(stage, "new canvas")
    }

    func testSwitchingBetweenDarkDocumentsStaysShielded() throws {
        let stage = Stage()
        defer { stage.close() }
        let documents = [try makeDocument(), try makeDocument()]
        for turn in 0..<6 {
            stage.show(turn % 2, documents[turn % 2], dark: true)
            assertShielded(stage, "switch \(turn)")
            assertAtMostOneShieldPerPage(stage)
        }
    }

    func testSwitchingBetweenLightAndDarkTabs() throws {
        let stage = Stage()
        defer { stage.close() }
        let light = try makeDocument(), dark = try makeDocument()
        stage.show(1, light, dark: false)
        assertNoVisibleShield(stage, "light tab")
        stage.show(2, dark, dark: true)
        assertShielded(stage, "dark tab")
        stage.show(1, light, dark: false)
        assertNoVisibleShield(stage, "back to light")
    }

    func testTurningDarkPagesOnInAnOpenDocument() throws {
        let stage = Stage()
        defer { stage.close() }
        let document = try makeDocument()
        stage.show(1, document, dark: false)
        assertNoVisibleShield(stage, "before")
        stage.show(1, document, dark: true)
        assertShielded(stage, "after turning dark pages on")
        stage.show(1, document, dark: false)
        assertNoVisibleShield(stage, "after turning them off")
    }

    func testScrollingToPagesThatHadNoLayer() throws {
        let stage = Stage()
        defer { stage.close() }
        let document = try makeDocument(pageCount: 8)
        stage.show(1, document, dark: true)
        assertShielded(stage, "first pages")
        let view = try XCTUnwrap(stage.view)
        for index in [3, 5, 7, 0] {
            view.go(to: try XCTUnwrap(document.page(at: index)))
            assertShielded(stage, "page \(index)")
            assertAtMostOneShieldPerPage(stage)
        }
    }

    func testEveryLayoutIsShielded() throws {
        for mode in [PDFDisplayMode.singlePage, .singlePageContinuous, .twoUp, .twoUpContinuous] {
            let stage = Stage()
            defer { stage.close() }
            let document = try makeDocument()
            stage.show(1, document, dark: true, mode: mode)
            assertShielded(stage, "layout \(mode.rawValue)")
            stage.show(1, document, dark: true, mode: mode, page: 3)
            assertShielded(stage, "layout \(mode.rawValue), later page")
        }
    }

    // MARK: - Helpers

    private func pageLayers(in layer: CALayer?) -> [CALayer] {
        guard let layer else { return [] }
        if NSStringFromClass(type(of: layer)) == "PDFPageLayer" { return [layer] }
        return (layer.sublayers ?? []).flatMap { pageLayers(in: $0) }
    }

    private func shields(of page: CALayer) -> [CALayer] {
        (page.sublayers ?? []).filter { $0.name == shieldName }
    }

    /// Checks after every short run loop turn, so a shield that arrives late fails.
    private func turns(_ body: ([CALayer]) -> Void, _ stage: Stage) -> Bool {
        var sawPages = false
        let limit = Date().addingTimeInterval(3)
        var extra = 0
        while Date() < limit, extra < 40 {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
            let pages = pageLayers(in: stage.view?.layer)
            if !pages.isEmpty {
                sawPages = true
                extra += 1
                body(pages)
            }
        }
        return sawPages
    }

    private func assertShielded(_ stage: Stage, _ context: String, line: UInt = #line) {
        var bare = 0
        let sawPages = turns({ pages in
            bare = max(bare, pages.filter { shields(of: $0).first.map { $0.isHidden } ?? true }.count)
        }, stage)
        XCTAssertTrue(sawPages, "No page layers: \(context)", line: line)
        XCTAssertEqual(bare, 0, "Page layers without a visible shield: \(context)", line: line)
    }

    private func assertNoVisibleShield(_ stage: Stage, _ context: String, line: UInt = #line) {
        var visible = 0
        _ = turns({ pages in
            visible = max(visible, pages.flatMap { shields(of: $0) }.filter { !$0.isHidden }.count)
        }, stage)
        XCTAssertEqual(visible, 0, "Light pages show a shield: \(context)", line: line)
    }

    private func assertAtMostOneShieldPerPage(_ stage: Stage, line: UInt = #line) {
        for page in pageLayers(in: stage.view?.layer) {
            XCTAssertLessThanOrEqual(shields(of: page).count, 1, line: line)
        }
    }

    private func makeDocument(pageCount: Int = 6) throws -> PDFDocument {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 200, height: 260)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 20, y: 20, width: 100, height: 8))
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }
}
