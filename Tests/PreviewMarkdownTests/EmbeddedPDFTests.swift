import AppKit
import PDFKit
import WebKit
import XCTest
@testable import PreviewMarkdown

final class EmbeddedPDFTests: XCTestCase {
    func testParsesOptionsAndPreservesSyntaxWhenResizing() throws {
        let source = #"""
        ![[Slides.pdf#page=3&height=300]]
        ![](<folder/Another File.pdf#page=0>)
        ![](path/encoded%20file.pdf#height=9999)
        ```markdown
        ![[inside-fence.pdf]]
        ```
        ~~~markdown
        ![[inside-tilde.pdf]]
        ~~~
        Inline code `![[inside-code.pdf]]`
        """#
        let embeds = MarkdownPDFEmbed.parse(source)
        XCTAssertEqual(embeds.map(\.path), ["Slides.pdf", "folder/Another File.pdf", "path/encoded file.pdf"])
        XCTAssertEqual(embeds.map(\.page), [3, 1, 1])
        XCTAssertEqual(embeds.map(\.height), [300, 400, 1200])
        XCTAssertEqual(embeds[0].resizing(to: 620), "![[Slides.pdf#page=3&height=620]]")
        XCTAssertEqual(embeds[1].resizing(to: 100), "![](<folder/Another File.pdf#page=0&height=120>)")

        let html = MarkdownHTMLRenderer().renderBodyHTML(source)
        XCTAssertEqual(html.components(separatedBy: "data-preview-pdf-embed=").count - 1, 3)
        XCTAssertTrue(html.contains("height: 300px"))
    }

    @MainActor
    func testNoteInAWorkspaceOnlyShowsPDFsFromThatWorkspace() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let workspace = folder.appendingPathComponent("Workspace")
        let notes = workspace.appendingPathComponent("Notes")
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let outside = folder.appendingPathComponent("Private.pdf")
        for file in [outside, workspace.appendingPathComponent("Slides.pdf"), notes.appendingPathComponent("Beside.pdf")] {
            try Data("%PDF".utf8).write(to: file)
        }
        try fm.createSymbolicLink(at: notes.appendingPathComponent("Link.pdf"), withDestinationURL: outside)
        try fm.createSymbolicLink(
            at: notes.appendingPathComponent("Alias.pdf"), withDestinationURL: workspace.appendingPathComponent("Slides.pdf")
        )

        let resolver = MarkdownPDFResolver()
        func resolved(_ markdown: String) throws -> String? {
            resolver.resolve(try XCTUnwrap(MarkdownPDFEmbed.parse(markdown).first))?.lastPathComponent
        }
        resolver.configure(base: notes, workspace: workspace, revision: 0)
        for blocked in ["![](../../Private.pdf)", "![[../../Private.pdf]]", "![](../Private.pdf)", "![](Link.pdf)", "![[Link.pdf]]"] {
            XCTAssertNil(try resolved(blocked), blocked)
        }
        XCTAssertEqual(try resolved("![](Beside.pdf)"), "Beside.pdf")
        XCTAssertEqual(try resolved("![](../Slides.pdf)"), "Slides.pdf")
        XCTAssertEqual(try resolved("![](Slides.pdf)"), "Slides.pdf")
        XCTAssertEqual(try resolved("![[Slides.pdf]]"), "Slides.pdf")
        XCTAssertEqual(try resolved("![[Alias.pdf]]"), "Alias.pdf")

        // A note opened on its own has no workspace to stay inside.
        resolver.configure(base: notes, workspace: nil, revision: 0)
        XCTAssertEqual(try resolved("![](../Slides.pdf)"), "Slides.pdf")
    }

    @MainActor
    func testRenderedNoteLoadsVisiblePDFViewsWithIndependentPages() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let image = NSImage(size: NSSize(width: 350, height: 250), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        let source = PDFDocument()
        for index in 0..<4 {
            source.insert(try XCTUnwrap(PDFPage(image: image)), at: index)
        }
        XCTAssertTrue(source.write(to: folder.appendingPathComponent("Deck.pdf")))

        let markdown = (0..<50).map { index in
            "![[Deck.pdf#page=\(index % 4 + 1)&height=120]]"
        }.joined(separator: "\n\n")
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let bridge = EmbeddedPDFWebBridge()
        bridge.attach(to: webView)
        defer { bridge.detach() }
        bridge.configure(markdown, base: folder, root: folder, revision: 0)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader
        try await loader.load(html: MarkdownHTMLRenderer().renderDocument(markdown), baseURL: folder, in: webView)
        let placeholders = try await webView.evaluateJavaScript("document.querySelectorAll('[data-preview-pdf-embed]').length") as? Int
        XCTAssertEqual(placeholders, 50)
        bridge.install()

        func descendants(of view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap { descendants(of: $0) }
        }
        var visible: [EmbeddedPDFBlockView] = []
        for _ in 0..<40 {
            visible = descendants(of: webView).compactMap { $0 as? EmbeddedPDFBlockView }
            if visible.count >= 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertGreaterThanOrEqual(visible.count, 2)
        XCTAssertLessThanOrEqual(visible.count, 5)
        let pdfViews = visible.flatMap { $0.subviews.compactMap { $0 as? PDFView } }
        let first = try XCTUnwrap(pdfViews.first?.document)
        XCTAssertTrue(pdfViews.allSatisfy { $0.document === first })
        let pages = Set(pdfViews.compactMap { view in view.currentPage.map { first.index(for: $0) } })
        XCTAssertGreaterThan(pages.count, 1)
        let block = try XCTUnwrap(visible.first)
        let zoomedView = try XCTUnwrap(pdfViews.first)
        let otherView = try XCTUnwrap(pdfViews.dropFirst().first)
        try await Task.sleep(for: .milliseconds(50))
        let initialZoom = zoomedView.scaleFactor
        let otherZoom = otherView.scaleFactor
        let zoomIn = try XCTUnwrap(descendants(of: block).compactMap { $0 as? NSButton }.first { $0.toolTip == "Zoom In" })
        let fitButton = try XCTUnwrap(descendants(of: block).compactMap { $0 as? NSButton }.first { $0.toolTip == "Fit" })
        zoomIn.performClick(nil)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertGreaterThan(zoomedView.scaleFactor, initialZoom)
        XCTAssertEqual(otherView.scaleFactor, otherZoom, accuracy: 0.001)
        fitButton.performClick(nil)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(zoomedView.scaleFactor, initialZoom, accuracy: 0.01)

    }

}
