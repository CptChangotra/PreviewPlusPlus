import AppKit
@testable import PreviewQuickLook
import WebKit
import XCTest

final class PreviewViewControllerTests: XCTestCase {
    /// Quick Look only keeps the controller. Math and diagrams arrive after the text, so the controller has to keep the preview.
    @MainActor
    func testMathAndDiagramsArriveAfterThePreviewIsHandedOver() async throws {
        _ = NSApplication.shared
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("QuickLook-\(UUID()).md")
        try "$$x^2$$\n\n```mermaid\ngraph LR\n  A --> B\n```".write(to: note, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: note) }
        let controller = PreviewViewController()
        try await controller.preparePreviewOfFile(at: note)
        let webView = try XCTUnwrap(webView(in: controller.view))
        for _ in 0..<100 {
            let isDone = try await webView.evaluateJavaScript("!!document.querySelector('mjx-container svg') && !!document.querySelector('figure.mermaid svg')") as? Bool
            if isDone == true { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Math or the diagram never appeared")
    }

    @MainActor
    private func webView(in view: NSView) -> WKWebView? {
        view as? WKWebView ?? view.subviews.lazy.compactMap { self.webView(in: $0) }.first
    }
}
