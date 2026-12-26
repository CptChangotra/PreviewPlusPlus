import AppKit
import PreviewCore
@testable import PreviewMarkdown
import WebKit
import XCTest

final class MarkdownHTMLRenderingTests: XCTestCase {
    /// Renders with raw HTML on and off, which take separate paths to the same result.
    private func checkInline(_ markdown: String, _ expected: String, line: UInt = #line) {
        for renderHTML in [true, false] {
            let renderer = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(isInsideWorkspace: false, renderHTML: renderHTML))
            XCTAssertEqual(renderer.renderInline(markdown), expected, "raw HTML \(renderHTML ? "on" : "off")", line: line)
        }
    }

    private func math(_ tex: String) -> String { #"<span class="math-inline" data-preview-tex>\(\#(tex)\)</span>"# }

    func testEscapedDollarSignsArePlainText() {
        checkInline(#"Tickets cost \$5 to 10\$"#, "Tickets cost $5 to 10$")
        checkInline(#"\$5"#, "$5")
        checkInline(#"**\$5** and [\$6](https://example.com)"#, #"<strong>$5</strong> and <a href="https://example.com">$6</a>"#)
        checkInline("$5 and $10", "$5 and $10")
        checkInline(#"\$5 is $x$"#, "$5 is " + math("x"))
    }

    func testEveryEscapedSymbolLosesItsBackslash() {
        checkInline(#"\$ \< \> \= \+ \~ \^ \| \`"#, "$ &lt; &gt; = + ~ ^ | `")
        // The rest of the ASCII punctuation, which already worked.
        checkInline(##"\! \" \# \% \& \' \( \) \* \, \- \. \/ \: \; \? \@ \[ \\ \] \_ \{ \}"##,
                    #"! &quot; # % &amp; ' ( ) * , - . / : ; ? @ [ \ ] _ { }"#)
        checkInline(#"\a \1 \é"#, #"\a \1 \é"#)
        checkInline(#"\~\~kept\~\~ \=\=kept\=\= \`kept\`"#, "~~kept~~ ==kept== `kept`")
        checkInline(#"\<b>"#, "&lt;b&gt;")
    }

    func testMathReadsABackslashAndTheNextCharacterTogether() {
        checkInline("$x+1$", math("x+1"))
        checkInline(#"$\$5$"#, math(#"\$5"#))
        checkInline(#"$5\$$"#, math(#"5\$"#))
        checkInline(#"$\{a \| b\}$ and $c$"#, math(#"\{a \| b\}"#) + " and " + math("c"))
        checkInline(#"$a < b$"#, math("a &lt; b"))
        // An escaped backslash leaves the dollar sign after it alone.
        checkInline(#"\\$x$"#, #"\"# + math("x"))
        checkInline(#"$x\\$"#, math(#"x\\"#))
        checkInline(#"$x\$"#, "$x$")
    }

    func testBackslashesInCodeStayAsTyped() {
        checkInline(#"`\$5 \< \|` and `C:\`"#, #"<code>\$5 \&lt; \|</code> and <code>C:\</code>"#)
        let block = MarkdownHTMLRenderer().renderBodyHTML("```\n\\$a to b\\$\n```")
        XCTAssertTrue(block.contains(#"\$a to b\$"#), block)
    }

    func testEscapesInATableCell() {
        for renderHTML in [true, false] {
            let html = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(isInsideWorkspace: false, renderHTML: renderHTML))
                .renderBodyHTML("| Name | Price |\n|---|---|\n| a \\| b | \\$5 to 10\\$ |")
            XCTAssertTrue(html.contains("<tr><td>a | b</td><td>$5 to 10$</td></tr>"), html)
        }
        // In a cell, the bar between a note and its label has to be escaped.
        let link = MarkdownHTMLRenderer().renderBodyHTML("| Note |\n|---|\n| [[Fair\\|Summer fair]] |")
        XCTAssertTrue(link.contains(#"href="previewpp-note:Fair""#) && link.contains(">Summer fair</a>"), link)
    }

    func testAnImageDescriptionKeepsItsEscapedSymbols() {
        for renderHTML in [true, false] {
            let html = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(isInsideWorkspace: true, renderHTML: renderHTML))
                .renderInline(#"![Costs \$5 \<net\>|200](price.png)"#)
            XCTAssertTrue(html.contains(#"alt="Costs $5 &lt;net&gt;""#), html)
            XCTAssertTrue(html.contains("200px"), html)
        }
    }

    /// The editor draws formulas and code from its own tokens, so it has to agree with the preview.
    func testEditorAgreesOnWhatIsEscaped() {
        func tokens(_ kind: MarkdownTokenKind, _ source: String) -> [String] {
            MarkdownSyntaxHighlighter().tokenize(source).filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
        }
        XCTAssertEqual(tokens(.math, #"Tickets cost \$5 to 10\$"#), [])
        XCTAssertEqual(tokens(.escape, #"Tickets cost \$5 to 10\$"#), [#"\$"#, #"\$"#])
        XCTAssertEqual(tokens(.math, #"$\$5$, \$6, $x+1$, \\$y$"#), [#"$\$5$"#, "$x+1$", "$y$"])
        XCTAssertEqual(tokens(.math, "$5 and $10"), [])
        XCTAssertEqual(tokens(.math, "$$\na\n$$ and $b$"), ["$$\na\n$$", "$b$"])
        XCTAssertEqual(tokens(.inlineCode, #"\`plain\` and `code\`"#), [#"`code\`"#])
    }

    @MainActor
    func testEditorTableCellHidesTheBackslash() {
        let cell = MarkdownTableCellFormatter.attributedCell(#"\$5 to 10\$, `\$`"#, isHeader: false, alignment: .left, isDark: false)
        XCTAssertEqual(cell.string, #"$5 to 10$, \$"#)
        XCTAssertEqual(MarkdownTableCellFormatter.attributedCell(#"a \< b"#, isHeader: false, alignment: .left, isDark: false).string, "a < b")
    }

    func testDetailsSummaryAndBlankLineCommonMarkMarkdownInsideDetails() {
        let md = """
        <details><summary>Title</summary>content</details>

        <details>
        <summary>Multiline</summary>
        plain body
        </details>

        <details open>
        <summary>Expanded Guide</summary>

        ## Subheading

        Paragraph with **bold** and `inline` plus:

        - First item
        - Second item

        </details>
        """
        let html = MarkdownHTMLRenderer().renderBodyHTML(md)
        XCTAssertTrue(html.contains("<details data-details-index=\"0\"><summary>Title</summary>content</details>"))
        XCTAssertTrue(html.contains("<details data-details-index=\"1\">\n<summary>Multiline</summary>\nplain body\n</details>"))
        XCTAssertTrue(html.contains("<details open data-details-index=\"2\">"))
        XCTAssertTrue(html.contains("<summary>Expanded Guide</summary>"))
        XCTAssertTrue(html.contains("<h2 id=\"subheading\">Subheading</h2>"))
        XCTAssertTrue(html.contains("<strong>bold</strong>"))
        XCTAssertTrue(html.contains("<code>inline</code>"))
        XCTAssertTrue(html.contains("<ul><li>First item</li><li>Second item</li></ul>"))
    }

    @MainActor
    func testCenteredImageWithWidthHonoursWidthAndCentresInWKWebView() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.setColor(.red, atX: 0, y: 0)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: dir.appendingPathComponent("logo.png"))

        let md = #"<div align="center"><img src="logo.png" width="200"></div>"#
        let html = MarkdownHTMLRenderer(baseDirectoryURL: dir).renderDocument(md, title: "Neo4j")

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let handler = MarkdownLocalImages()
        config.setURLSchemeHandler(handler, forURLScheme: MarkdownLocalImages.scheme)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 760, height: 400), configuration: config)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader
        try await loader.load(html: html, baseURL: dir, in: webView)
        try await Task.sleep(for: .milliseconds(50))

        let metricsJSON = try await webView.callAsyncJavaScript("""
        const div = document.querySelector('main div[align="center"]');
        const img = div ? div.querySelector('img') : null;
        if (!div || !img) {
          return JSON.stringify({ missing: document.querySelector('main')?.innerHTML ?? 'no-main' });
        }
        const dr = div.getBoundingClientRect();
        const ir = img.getBoundingClientRect();
        return JSON.stringify({
          imgWidth: Math.round(ir.width),
          imgHeight: Math.round(ir.height),
          leftGap: Math.round(ir.left - dr.left),
          rightGap: Math.round(dr.right - ir.right),
          naturalWidth: img.naturalWidth
        });
        """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
        let data = try XCTUnwrap(metricsJSON?.data(using: .utf8))
        let metrics = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(metrics["missing"])
        XCTAssertEqual(metrics["naturalWidth"] as? Int, 400)
        XCTAssertEqual(metrics["imgWidth"] as? Int, 200)
        XCTAssertEqual(metrics["imgHeight"] as? Int, 60)
        let leftGap = try XCTUnwrap(metrics["leftGap"] as? Int)
        let rightGap = try XCTUnwrap(metrics["rightGap"] as? Int)
        XCTAssertLessThanOrEqual(abs(leftGap - rightGap), 2)
    }

    func testSecurityStripsScriptsEventsIframesDangerousURLsAndUnsafeStyles() {
        let md = """
        <script>alert(1)</script>
        <p onclick="alert(1)" onerror="evil()">Safe text</p>
        <iframe src="https://evil.example"></iframe>
        <form action="https://evil.example"><input type="text"><button>Send</button></form>
        <style>body { background: red; }</style>
        <svg><script>alert(2)</script></svg>
        <a href="javascript:alert(1)">Bad JS</a>
        <a href="&#x6A;avascript:alert(1)">Encoded JS</a>
        <a href="data:text/html,<script>alert(1)</script>">Data HTML</a>
        <a href="https://neo4j.com" target="_blank">Good Link</a>
        <div style="color: #123456; background-color: #eee; position: fixed; background-image: url(https://evil.com); display: flex; width: 90%; behavior: url(x.htc);">Styled</div>
        <span style="display: fixed;">Bad display</span>
        """
        let html = MarkdownHTMLRenderer().renderBodyHTML(md)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("alert("))
        XCTAssertFalse(html.contains("onclick"))
        XCTAssertFalse(html.contains("onerror"))
        XCTAssertFalse(html.contains("<iframe"))
        XCTAssertFalse(html.contains("<form"))
        XCTAssertFalse(html.contains("<input"))
        XCTAssertFalse(html.contains("<button"))
        XCTAssertFalse(html.contains("<style"))
        XCTAssertFalse(html.contains("<svg"))
        XCTAssertFalse(html.contains("javascript:"))
        XCTAssertFalse(html.contains("data:text/html"))
        XCTAssertTrue(html.contains("Safe text"))
        XCTAssertTrue(html.contains("Bad JS"))
        XCTAssertTrue(html.contains("Encoded JS"))
        XCTAssertTrue(html.contains("Data HTML"))
        XCTAssertTrue(html.contains("<a href=\"https://neo4j.com\">Good Link</a>"))
        XCTAssertTrue(html.contains("color: #123456"))
        XCTAssertTrue(html.contains("display: flex"))
        XCTAssertFalse(html.contains("position:"))
        XCTAssertFalse(html.contains("url("))
        XCTAssertFalse(html.contains("behavior"))
        XCTAssertFalse(html.contains("display: fixed"))
    }

    func testRemoteMediaBlockedByDefaultAndAllowedWhenSettingEnabled() {
        let md = """
        <img src="https://example.com/banner.png" width="300">
        <video controls><source src="https://example.com/clip.mp4" type="video/mp4"></video>
        """
        let blockedCtx = MarkdownHTMLRenderContext(loadRemoteImages: false)
        let blockedHTML = MarkdownHTMLRenderer(context: blockedCtx).renderDocument(md)
        XCTAssertFalse(blockedHTML.contains("https://example.com/banner.png"))
        XCTAssertFalse(blockedHTML.contains("https://example.com/clip.mp4"))
        XCTAssertTrue(blockedHTML.contains("previewpp-load-remote:1"))
        XCTAssertTrue(blockedHTML.contains(">Load</a>"))
        XCTAssertTrue(blockedHTML.contains("img-src previewpp-image:; media-src previewpp-image:"))

        let allowedCtx = MarkdownHTMLRenderContext(loadRemoteImages: true)
        let allowedHTML = MarkdownHTMLRenderer(context: allowedCtx).renderDocument(md)
        XCTAssertTrue(allowedHTML.contains("src=\"https://example.com/banner.png\""))
        XCTAssertTrue(allowedHTML.contains("src=\"https://example.com/clip.mp4\""))
        XCTAssertTrue(allowedHTML.contains("<video controls>"))
    }

    func testHTMLInCodeBlocksCommentsUnknownTagsUnclosedTagsHTMLTablesAndToggleOff() {
        let md = """
        <!-- hidden comment -->
        <!-- multi-line
        hidden comment -->

        ```html
        <div align="center"><b>Inside code</b></div>
        <script>alert(1)</script>
        ```

        Inline `<details><summary>Code</summary></details>` stays code.

        Unknown: <custom-widget>hello</custom-widget> and `Array<String>` and List<Int>.

        <div><b>Unclosed bold inside unclosed div

        # Following Heading

        <table>
          <thead><tr><th>Name</th><th>Role</th></tr></thead>
          <tbody><tr><td>Neo4j</td><td>Graph</td></tr></tbody>
        </table>

        Press <kbd>⌘</kbd>+<kbd>P</kbd> with H<sub>2</sub>O and x<sup>2</sup>.
        """
        let html = MarkdownHTMLRenderer().renderBodyHTML(md)

        // Comments hidden
        XCTAssertFalse(html.contains("hidden comment"))

        // Code blocks keep raw HTML escaped as code
        XCTAssertTrue(html.contains("&lt;div"))
        XCTAssertTrue(html.contains("<span class=\"code-type\">Inside</span> code"))
        XCTAssertTrue(html.contains("<code>&lt;details&gt;&lt;summary&gt;Code&lt;/summary&gt;&lt;/details&gt;</code>"))

        // Unknown tags escaped, not swallowed
        XCTAssertTrue(html.contains("&lt;custom-widget&gt;hello&lt;/custom-widget&gt;"))
        XCTAssertTrue(html.contains("&lt;Int&gt;"))

        // Unclosed tags auto-closed within block without leaking into Following Heading
        XCTAssertTrue(html.contains("<div>\n<b>Unclosed bold inside unclosed div</b>\n</div>"))
        XCTAssertTrue(html.contains("<h1 id=\"following-heading\">Following Heading</h1>"))

        // HTML table wrapped in .table-scroll for rounded corners
        XCTAssertTrue(html.contains("<div class=\"table-scroll\"><table>"))
        XCTAssertTrue(html.contains("</table></div>"))

        // Inline HTML tags
        XCTAssertTrue(html.contains("<kbd>⌘</kbd>+<kbd>P</kbd>"))
        XCTAssertTrue(html.contains("H<sub>2</sub>O"))
        XCTAssertTrue(html.contains("x<sup>2</sup>"))

        // Toggle off renders raw HTML as escaped text
        let disabledCtx = MarkdownHTMLRenderContext(renderHTML: false)
        let rawHTML = MarkdownHTMLRenderer(context: disabledCtx).renderBodyHTML("<details><summary>Title</summary>body</details>")
        XCTAssertFalse(rawHTML.contains("<details"))
        XCTAssertTrue(rawHTML.contains("&lt;details&gt;&lt;summary&gt;Title&lt;/summary&gt;body&lt;/details&gt;"))
    }

    @MainActor
    func testDetailsOpenStatePreservedAcrossSessionRerenderInWKWebView() async throws {
        _ = NSApplication.shared
        let controller = MarkdownEditorController()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        let coordinator = MarkdownWebPreviewView.Coordinator()
        coordinator.controller = controller
        coordinator.installDetailsStateHandler(in: config.userContentController)

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 400), configuration: config)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader

        let md1 = "<details><summary>Section</summary>First</details>"
        let html1 = MarkdownHTMLRenderer().renderDocument(md1)
        try await loader.load(html: html1, baseURL: nil, in: webView)

        // Toggle <details> open via DOM and verify message handler captures state
        _ = try await webView.evaluateJavaScript("""
        (() => {
          const d = document.querySelector('details');
          d.open = true;
          d.dispatchEvent(new Event('toggle'));
          return d.open;
        })()
        """, in: nil, contentWorld: MarkdownWebPreviewView.Coordinator.detailsWorld)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.detailsOpenState[0], true)

        // Simulate reload / incremental rerender and restore details state
        let md2 = "<details><summary>Section</summary>Updated content</details>"
        let html2 = MarkdownHTMLRenderer().renderDocument(md2)
        try await loader.load(html: html2, baseURL: nil, in: webView)
        coordinator.restoreDetailsOpenState(in: webView)
        try await Task.sleep(for: .milliseconds(50))

        let restoredOpen = try await webView.evaluateJavaScript("document.querySelector('details').open") as? Bool
        XCTAssertEqual(restoredOpen, true)
    }
}
