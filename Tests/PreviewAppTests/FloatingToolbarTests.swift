import AppKit
import PDFKit
import PreviewCore
import PreviewImage
import SwiftUI
import XCTest
@testable import PreviewApp
@testable import PreviewMarkdown
@testable import PreviewPDF

@MainActor
final class FloatingToolbarTests: XCTestCase {
    func testInactiveTabsAreFaintAndDividedOnlyFromEachOther() {
        XCTAssertEqual(TopTabBarView.contentOpacity(isActive: true, isHovered: false), 1)
        XCTAssertLessThan(TopTabBarView.contentOpacity(isActive: false, isHovered: false), 0.5)
        XCTAssertGreaterThan(TopTabBarView.contentOpacity(isActive: false, isHovered: false, highContrast: true), 0.7)

        // Tabs: plain, plain, focused, plain, plain
        let highlighted = [false, false, true, false, false]
        XCTAssertEqual(highlighted.indices.map { TopTabBarView.showsDivider(after: $0, highlighted: highlighted) },
                       [true, false, false, true, false])
    }

    func testTopInsetKeepsTheStartOfADocumentInView() {
        for isFlipped in [true, false] {
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
            let document = isFlipped ? FlippedView() : NSView()
            document.frame = CGRect(x: 0, y: 0, width: 300, height: 1000)
            scroll.documentView = document
            scroll.contentView.scroll(to: scroll.topOrigin)

            scroll.setDocumentTopInset(40)
            XCTAssertEqual(scroll.contentView.bounds.minY, isFlipped ? -40 : 840)
        }
    }

    func testPlainTextOpensBelowTheToolbar() async throws {
        let text = (1...200).map { "Line \($0)" }.joined(separator: "\n")
        let (window, host) = show(PlainTextEditorView(text: .constant(text), isJSON: false, controller: MarkdownEditorController()))
        defer { window.close() }
        let scroll = try XCTUnwrap(Self.first(NSScrollView.self, in: host))
        XCTAssertEqual(scroll.contentInsets.top, 40)
        XCTAssertEqual(scroll.contentView.bounds.minY, -40, accuracy: 1)
        window.setContentSize(CGSize(width: 500, height: 420))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.contentView.bounds.minY, -40, accuracy: 1)
    }

    func testImageShrinksToFitBelowTheToolbar() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fit-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let pixels = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(pixels.representation(using: .png, properties: [:])).write(to: url)
        let (window, host) = show(ImageViewerView(
            url: url, zoomScale: .constant(1), zoomMode: .constant(.fitPage), rotationDegrees: .constant(0)))
        defer { window.close() }
        for _ in 0..<40 where Self.first(NSImageView.self, in: host) == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(Self.first(NSImageView.self, in: host))
        XCTAssertEqual(image.bounds.width / image.bounds.height, 4.0 / 3, accuracy: 0.02)
        XCTAssertLessThanOrEqual(image.bounds.height, host.bounds.height - 40)
        XCTAssertGreaterThan(image.bounds.height, 400)
    }

    func testFittedPDFPageStaysClearOfTheToolbar() throws {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 900, height: 700))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.document = document
        view.displayMode = .singlePage
        view.topInset = 40
        XCTAssertEqual(view.unobscuredSize.height, 660)
        view.scaleFactor = view.scaleFactorForSizeToFit
        view.layoutDocumentView()
        let page = try XCTUnwrap(document.page(at: 0))
        let frame = view.convert(page.bounds(for: view.displayBox), from: page)
        XCTAssertLessThanOrEqual(view.isFlipped ? view.bounds.height - frame.minY : frame.maxY, 660.5)
        XCTAssertGreaterThanOrEqual(frame.minY, -0.5)
    }

    private func show(_ view: some View) -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: view.environment(\.documentTopInset, 40))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    private static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
