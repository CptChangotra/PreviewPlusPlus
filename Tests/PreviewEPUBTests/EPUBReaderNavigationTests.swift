import AppKit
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
            \(String(repeating: "<p>Example EPUB paragraph</p>", count: 100))
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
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

        // WebKit can now scroll the root document, which is also the native wheel target.
        let rootScroll = try await webView.evaluateJavaScript("window.scrollTo(0, 144); window.scrollY") as? Int
        XCTAssertEqual(rootScroll, 144)
        let scrollOffsets = try await webView.evaluateJavaScript("""
        ['ArrowDown', 'ArrowUp', 'ArrowRight', 'ArrowLeft'].map(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
            return window.scrollY;
        });
        """) as? [Int]
        XCTAssertEqual(scrollOffsets, [192, 144, 192, 144])

        let intercepted = try await webView.evaluateJavaScript("""
        ['ArrowLeft', 'ArrowRight'].map(key => {
            const event = new KeyboardEvent('keydown', {
                key, metaKey: true, altKey: true, bubbles: true, cancelable: true
            });
            document.body.dispatchEvent(event);
            return event.defaultPrevented;
        });
        """) as? [Bool]
        let finalOffset = try await webView.evaluateJavaScript("window.scrollY") as? Int
        XCTAssertEqual(intercepted, [false, false])
        XCTAssertEqual(finalOffset, 144)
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
