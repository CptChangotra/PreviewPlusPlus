import AppKit
import PDFKit
import WebKit
@testable import PreviewMarkdown
import XCTest

final class MermaidPreviewTests: XCTestCase {
    func testMermaidFencePreservesSourceAsEscapedText() {
        let body = MarkdownHTMLRenderer().renderBodyHTML("""
        ```mermaid
        flowchart LR
            A["A & B"] --> C
        ```
        """)
        XCTAssertTrue(MermaidPreview.hasDiagrams(body))
        XCTAssertTrue(body.contains("A &amp; B"))
        XCTAssertFalse(body.contains("<script"))
    }

    @MainActor
    func testBundledMermaidRendersFlowchartAndSequenceAndKeepsInvalidSource() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1000), configuration: configuration)
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader
        let html = MarkdownHTMLRenderer().renderDocument("""
        ```mermaid
        flowchart LR
            Draft --> Review --> Publish
        ```

        ```mermaid
        sequenceDiagram
            Alice->>Bob: Hello
        ```

        ```mermaid
        this is not a diagram
        ```
        """)
        try await loader.load(html: html, baseURL: nil, in: view)
        try await MermaidPreview.render(in: view)
        let count = try await view.evaluateJavaScript("document.querySelectorAll('figure.mermaid svg').length") as? Int
        let errors = try await view.evaluateJavaScript("document.querySelectorAll('.mermaid-error').length") as? Int
        let labels = try await view.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(count, 2, labels ?? "")
        XCTAssertEqual(errors, 1)
        XCTAssertTrue(labels?.contains("Draft") == true)
        XCTAssertTrue(labels?.contains("Hello") == true)
        XCTAssertTrue(labels?.contains("this is not a diagram") == true)
    }

    @MainActor
    func testMarkdownPDFExportIncludesRenderedMermaidDiagram() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let markdown = """
        ```mermaid
        flowchart LR
            Draft --> Publish
        ```
        """
        try await MarkdownEditorController().exportPDF(markdown: markdown, title: "Diagram", baseDirectoryURL: nil, to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let text = try XCTUnwrap(document.string)
        XCTAssertTrue(text.contains("Draft"))
        XCTAssertTrue(text.contains("Publish"))
        XCTAssertFalse(text.contains("flowchart LR"))
    }
}
