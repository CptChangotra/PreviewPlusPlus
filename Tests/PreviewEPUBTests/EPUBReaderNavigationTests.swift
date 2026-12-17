import AppKit
import PreviewCore
import WebKit
@testable import PreviewEPUB
import XCTest

final class EPUBReaderNavigationTests: XCTestCase {
    @MainActor
    func testAllPlainArrowsScrollAndModifiedArrowsPassThrough() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        let markup = """
        <html xmlns="http://www.w3.org/1999/xhtml" style="overflow: hidden !important; height: 100px !important">
          <head><title>Test chapter</title></head>
          <body style="overflow: hidden !important; height: 100px !important">
            \(String(repeating: "<p>Example EPUB paragraph with enough text to test scrolling steps cleanly across the viewport.</p>", count: 100))
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        coordinator.reduceMotion = true
        let config = WKWebViewConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "XHTML loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        let overflow = try await webView.evaluateJavaScript("getComputedStyle(document.documentElement).overflowY") as? String
        let styleNamespace = try await webView.evaluateJavaScript("document.getElementById('previewpp-epub-style').namespaceURI") as? String
        XCTAssertEqual(overflow, "auto")
        XCTAssertEqual(styleNamespace, "http://www.w3.org/1999/xhtml")

        // 15% of 480 = 72 px step per Forward/Backward KEY_MAP arrow in continuous mode.
        let rootScroll = try await webView.evaluateJavaScript("window.scrollTo(0, 144); window.scrollY") as? Int
        XCTAssertEqual(rootScroll, 144)
        let scrollOffsets = try await webView.evaluateJavaScript("""
        ['ArrowDown', 'ArrowUp', 'ArrowRight', 'ArrowLeft'].map(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
            return Math.round(window.scrollY);
        });
        """) as? [Int]
        XCTAssertEqual(scrollOffsets, [216, 144, 216, 144])

        // Shift+Arrow and Cmd+Opt+Arrow are not hijacked.
        let intercepted = try await webView.evaluateJavaScript("""
        [
            new KeyboardEvent('keydown', { key: 'ArrowRight', shiftKey: true, bubbles: true, cancelable: true }),
            new KeyboardEvent('keydown', { key: 'ArrowLeft', metaKey: true, altKey: true, bubbles: true, cancelable: true }),
            new KeyboardEvent('keydown', { key: 'ArrowRight', metaKey: true, altKey: true, bubbles: true, cancelable: true })
        ].map(event => {
            document.body.dispatchEvent(event);
            return event.defaultPrevented;
        });
        """) as? [Bool]
        let finalOffset = try await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        XCTAssertEqual(intercepted, [false, false, false])
        XCTAssertEqual(finalOffset, 144)
    }

    @MainActor
    func testLayoutModesApplyCSSAndPaginatedArrowsAndRTLKeyMap() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        let markup = """
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Layout test</title></head>
          <body>
            \(String(repeating: "<p>Long paragraph content for testing single-page, two-up, and continuous EPUB layouts across pages.</p>", count: 90))
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        coordinator.reduceMotion = true
        let config = WKWebViewConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 500), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "XHTML loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        // Two-up continuous applies 2 columns
        coordinator.displayMode = .twoUpContinuous
        coordinator.zoomMode = .fitWidth
        coordinator.fontScalePercent = 120
        coordinator.applyTypographyCSS(to: webView)
        let twoUpContLayout = try await webView.evaluateJavaScript("document.documentElement.dataset.epubLayout") as? String
        let twoUpContCols = try await webView.evaluateJavaScript("getComputedStyle(document.body).columnCount") as? String
        XCTAssertEqual(twoUpContLayout, "twoUpContinuous")
        XCTAssertEqual(twoUpContCols, "2")

        // Single-page paginated switches to horizontal pagination and LTR KEY_MAP flips forward on ArrowRight / ArrowDown
        coordinator.displayMode = .singlePage
        coordinator.isRTL = false
        coordinator.applyTypographyCSS(to: webView)
        let singlePageLayout = try await webView.evaluateJavaScript("document.documentElement.dataset.epubLayout") as? String
        let singleOverflowX = try await webView.evaluateJavaScript("getComputedStyle(document.documentElement).overflowX") as? String
        let singleOverflowY = try await webView.evaluateJavaScript("getComputedStyle(document.documentElement).overflowY") as? String
        XCTAssertEqual(singlePageLayout, "singlePage")
        XCTAssertEqual(singleOverflowX, "auto")
        XCTAssertEqual(singleOverflowY, "hidden")

        let ltrOffsets = try await webView.evaluateJavaScript("""
        ['ArrowRight', 'ArrowDown', 'ArrowUp', 'ArrowLeft'].map(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
            return Math.round(window.scrollX);
        });
        """) as? [Int]
        XCTAssertEqual(ltrOffsets, [800, 1600, 800, 0])

        // RTL book reverses ArrowLeft (Forward) and ArrowRight (Backward) while keeping ArrowDown/ArrowUp unchanged.
        coordinator.isRTL = true
        coordinator.applyTypographyCSS(to: webView)
        let rtlOffsets = try await webView.evaluateJavaScript("""
        ['ArrowLeft', 'ArrowDown', 'ArrowUp', 'ArrowRight'].map(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
            return Math.round(window.scrollX);
        });
        """) as? [Int]
        XCTAssertEqual(rtlOffsets, [800, 1600, 800, 0])

        // Two-up paginated uses ~half-viewport columns and horizontal pagination
        coordinator.displayMode = .twoUp
        coordinator.applyTypographyCSS(to: webView)
        let twoUpLayout = try await webView.evaluateJavaScript("document.documentElement.dataset.epubLayout") as? String
        let twoUpWidth = try await webView.evaluateJavaScript("parseFloat(getComputedStyle(document.body).columnWidth)") as? Double ?? 0
        XCTAssertEqual(twoUpLayout, "twoUp")
        XCTAssertLessThan(twoUpWidth, 450)
        XCTAssertGreaterThan(twoUpWidth, 300)
    }

    func testOPFPackageParserExtractsRTLFixedLayoutAndRenditionSpread() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("opf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let opfXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Manga Fixed Layout</dc:title>
            <dc:creator>Artist</dc:creator>
            <meta property="rendition:layout">pre-paginated</meta>
            <meta property="rendition:spread">landscape</meta>
          </metadata>
          <manifest>
            <item id="p1" href="page1.xhtml" media-type="application/xhtml+xml"/>
            <item id="p2" href="page2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine page-progression-direction="rtl">
            <itemref idref="p1" properties="page-spread-right"/>
            <itemref idref="p2" properties="page-spread-left"/>
          </spine>
        </package>
        """
        let parsed = OPFPackageParser.parse(data: Data(opfXML.utf8), opfDirectory: tmp)
        XCTAssertEqual(parsed.title, "Manga Fixed Layout")
        XCTAssertEqual(parsed.author, "Artist")
        XCTAssertEqual(parsed.progressionDirection, .rtl)
        XCTAssertTrue(parsed.isFixedLayout)
        XCTAssertEqual(parsed.renditionSpread, "landscape")
        XCTAssertEqual(parsed.chapters.count, 2)
        XCTAssertTrue(parsed.chapters[0].properties.contains("page-spread-right"))
        XCTAssertTrue(parsed.chapters[1].properties.contains("page-spread-left"))
    }

    @MainActor
    func testFormattedPageIndicatorAndGoToPageParsing() {
        XCTAssertEqual(
            EPUBReaderView.formattedPageIndicator(globalPage: 12, totalPages: 340, isEstimate: true, isTwoUp: false),
            "Page 12 of ~340"
        )
        XCTAssertEqual(
            EPUBReaderView.formattedPageIndicator(globalPage: 12, totalPages: 340, isEstimate: false, isTwoUp: true),
            "Pages 12–13 of 340"
        )
        XCTAssertEqual(EPUBReaderView.parseGoToPageInput("42", totalPages: 100), 42)
        XCTAssertEqual(EPUBReaderView.parseGoToPageInput("50%", totalPages: 200), 100)
        XCTAssertEqual(EPUBReaderView.parseGoToPageInput("999", totalPages: 200), 200)
        XCTAssertNil(EPUBReaderView.parseGoToPageInput("abc", totalPages: 200))
    }
}

@MainActor
private final class ChapterLoadObserver: NSObject, WKNavigationDelegate {
    let coordinator: EPUBWebView.Coordinator
    let didFinish: () -> Void

    init(coordinator: EPUBWebView.Coordinator, didFinish: @escaping () -> Void) {
        self.coordinator = coordinator
        self.didFinish = didFinish
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        coordinator.webView(webView, didFinish: navigation)
        didFinish()
    }
}
