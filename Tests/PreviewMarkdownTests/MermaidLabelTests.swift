import WebKit
import XCTest
@testable import PreviewMarkdown

final class MermaidLabelTests: XCTestCase {
    @MainActor
    func testStateNamesAreCentredAndArrowsDoNotShowThroughLabels() async throws {
        let renderer = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(isInsideWorkspace: false))
        let source = "```mermaid\nstateDiagram-v2\n    direction LR\n    [*] --> p\n    p --> dead : 1 (was undefined)\n```"
        let html = renderer.renderDocument(bodyHTML: renderer.renderBodyHTML(source), title: "")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 600))
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader
        try await loader.load(html: html, baseURL: nil, in: view)
        try await MermaidPreview.render(in: view)

        // How far each state name is from the middle of its box, and how solid the box behind a label is.
        let result = try await view.callAsyncJavaScript("""
            const offsets = [...document.querySelectorAll('.statediagram-state')].map(state => {
                const box = state.querySelector('.label-container').getBoundingClientRect();
                const text = state.querySelector('text').getBoundingClientRect();
                return Math.abs((text.left + text.right) / 2 - (box.left + box.right) / 2);
            });
            return [offsets.length, Math.max(...offsets),
                    Number(getComputedStyle(document.querySelector('.edgeLabel rect')).opacity)];
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let values = try XCTUnwrap(result as? [Double])
        XCTAssertEqual(values[0], 2)
        XCTAssertLessThan(values[1], 2)
        XCTAssertEqual(values[2], 1)
    }
}
