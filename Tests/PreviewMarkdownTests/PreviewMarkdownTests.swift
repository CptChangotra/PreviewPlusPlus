import AppKit
@testable import PreviewMarkdown
import WebKit
import XCTest

final class PreviewMarkdownTests: XCTestCase {
    private let renderer = MarkdownHTMLRenderer()
    private let highlighter = MarkdownSyntaxHighlighter()
    private let autocomplete = MarkdownAutocompleteEngine()

    func testHTMLRendererSupportsCoreAndGFMConstructs() {
        let md = """
        # Lecture Notes

        - [ ] Read chapter 4
        - [x] Complete **exercise** and `code`

        > Key insight with [[Syllabus]]

        | Topic | Status |
        | --- | --- |
        | Graphs | Done |

        ```swift
        let x = 42
        ```
        """

        let html = renderer.renderDocument(md, title: "Notes")
        XCTAssertTrue(html.contains("<h1 id=\"lecture-notes\">Lecture Notes</h1>"))
        XCTAssertTrue(html.contains("<li class=\"task-item\"><input type=\"checkbox\" disabled>Read chapter 4</li>"))
        XCTAssertTrue(html.contains("<strong>exercise</strong>"))
        XCTAssertTrue(html.contains("<code>code</code>"))
        XCTAssertTrue(html.contains("<a class=\"wikilink\" href=\"previewpp-note:Syllabus\">Syllabus</a>"))
        XCTAssertTrue(html.contains("<table><thead><tr><th>Topic</th><th>Status</th></tr></thead>"))
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift\"><span class=\"code-keyword\">let</span> x <span class=\"code-operator\">=</span> <span class=\"code-number\">42</span></code></pre>"))
    }

    func testPreviewRendersNestedListsHeadingsLinksAndBreaks() {
        let source = #"""
        Setext Heading
        ==============

        - parent
          - child
            3. nested

        3. first
        4. second

        A  \x20
        B \*literal\* _italic_ snake_case_word

        [jump](#setext-heading) [ref][site] <https://example.com>

        [site]: https://example.com

            indented code

        ``a`b``

        | **left** | right |
        | :--- | ---: |
        | one | two |
        """#.replacingOccurrences(of: #" \x20"#, with: " ")
        let html = renderer.renderBodyHTML(source)
        XCTAssertTrue(html.contains("<h1 id=\"setext-heading\">Setext Heading</h1>"))
        XCTAssertTrue(html.contains("<ul><li>parent<ul><li>child<ol start=\"3\"><li>nested</li></ol></li></ul></li></ul>"))
        XCTAssertTrue(html.contains("<ol start=\"3\"><li>first</li><li>second</li></ol>"))
        XCTAssertTrue(html.contains("A<br>"))
        XCTAssertTrue(html.contains("*literal* <em>italic</em> snake_case_word"))
        XCTAssertTrue(html.contains("<a href=\"#setext-heading\">jump</a>"))
        XCTAssertTrue(html.contains("<a href=\"https://example.com\">ref</a>"))
        XCTAssertTrue(html.contains("<a href=\"https://example.com\">https://example.com</a>"))
        XCTAssertTrue(html.contains("<pre><code>indented code</code></pre>"))
        XCTAssertTrue(html.contains("<code>a`b</code>"))
        XCTAssertTrue(html.contains("<th style=\"text-align:left\"><strong>left</strong></th>"))
        XCTAssertTrue(html.contains("<td style=\"text-align:right\">two</td>"))
    }

    func testPreviewFiltersActiveURLsAndLimitsPathologicalNesting() {
        let html = renderer.renderDocument("""
        [forbidden link](javascript:void) ![invalid image](data:placeholder)
        <script>sample</script>
        [allowed](https://example.com) ![local](./image.png)
        """)
        XCTAssertFalse(html.contains("href=\"javascript:"))
        XCTAssertFalse(html.contains("src=\"data:"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("img src=\"./image.png\""))
        XCTAssertTrue(html.contains("script-src 'none'"))
        let deep = renderer.renderBodyHTML(String(repeating: "> ", count: 10_000) + "Text")
        XCTAssertTrue(deep.contains("Text"))
        XCTAssertLessThan(deep.components(separatedBy: "<blockquote>").count, 40)
        XCTAssertTrue(renderer.renderInline(#"$x\,dx$"#).contains("mspace"))
        XCTAssertTrue(renderer.renderInline(#"$\unsupported$"#).contains("math-error"))
    }

    @MainActor
    func testCodeCopyPreservesCodeTextAndHidesControlsForPrint() async throws {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        MarkdownCodeCopy(pasteboard: pasteboard).install(in: configuration.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader

        let code = "\n    let symbol = \"<&✓>\"\n\tprint(symbol)  \n"
        let markdown = "```swift\n\(code)\n```\n\n    echo plain\n\n`inline code`"
        try await loader.load(html: renderer.renderDocument(markdown), baseURL: nil, in: view)

        let count = try await view.evaluateJavaScript("document.querySelectorAll('.code-block > button.copy-code').length") as? Int
        XCTAssertEqual(count, 2)
        let icon = try await view.evaluateJavaScript("document.querySelector('.copy-code-icon').textContent") as? String
        let label = try await view.evaluateJavaScript("document.querySelector('.copy-code-label').textContent") as? String
        XCTAssertEqual(icon, "📋")
        XCTAssertEqual(label, "Copy code")
        let copied = try await view.callAsyncJavaScript("""
        const code = document.querySelector('.code-block pre code');
        return await window.webkit.messageHandlers.copyCode.postMessage(code.textContent);
        """, arguments: [:], in: nil, contentWorld: MarkdownCodeCopy.world) as? Bool
        XCTAssertEqual(copied, true)
        XCTAssertEqual(pasteboard.string(forType: .string), code)

        view.mediaType = "print"
        let buttonDisplay = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('.copy-code')).display") as? String
        XCTAssertEqual(buttonDisplay, "none")
    }

    @MainActor
    func testEditorDrawsRoundedCodeBlockAcrossTheTextColumn() throws {
        _ = NSApplication.shared
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        view.appearance = NSAppearance(named: .darkAqua)
        view.backgroundColor = .white
        view.drawsBackground = true
        view.textContainerInset = NSSize(width: 28, height: 24)
        view.string = "Intro\n```swift\nlet x = 1\n```\nOutro"
        let storage = try XCTUnwrap(view.textStorage)
        highlighter.applyHighlighting(to: storage, roundedCodeBlocks: true)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        let start = (view.string as NSString).range(of: "```swift")
        let glyph = layout.glyphRange(forCharacterRange: start, actualCharacterRange: nil).location
        let top = view.textContainerOrigin.y + layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        let left = view.textContainerOrigin.x - 3

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        func red(atX x: CGFloat, y: CGFloat) throws -> CGFloat {
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)))
            return try XCTUnwrap(color.usingColorSpace(.deviceRGB)).redComponent
        }

        XCTAssertGreaterThan(try red(atX: left + 1, y: top + 2), 0.9)
        XCTAssertLessThan(try red(atX: left + 16, y: top + 2), 0.5)
        XCTAssertLessThan(try red(atX: left + 1, y: top + 12), 0.5)
    }

    func testSyntaxHighlighterSkipsTokensInsideCodeBlocks() {
        let md = """
        # Heading
        **bold**

        ```
        # Not a heading
        **not bold**
        ```
        """
        let tokens = highlighter.tokenize(md)
        XCTAssertEqual(tokens.filter { $0.kind == .heading1 }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .bold }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .fencedCodeBlock }.count, 1)
    }

    func testAutocompleteSlashAndWikilinksAndContinuation() {
        let slashText = "Notes\n/to"
        let slashMatch = autocomplete.completions(in: slashText, cursorUTF16Offset: (slashText as NSString).length)
        XCTAssertEqual(slashMatch?.items.first?.id, "todo")

        let wikiText = "See [[Lec"
        let wikiMatch = autocomplete.completions(
            in: wikiText,
            cursorUTF16Offset: (wikiText as NSString).length,
            workspaceFileNames: ["Lecture 1.md", "Homework.pdf"]
        )
        XCTAssertEqual(wikiMatch?.items.map(\.title), ["Lecture 1"])

        let listLine = "- [ ] First task"
        let cont = autocomplete.continuationForNewline(in: listLine, cursorUTF16Offset: (listLine as NSString).length)
        XCTAssertEqual(cont?.insertText, "\n- [ ] ")

        let emptyListLine = "- "
        let exitCont = autocomplete.continuationForNewline(in: emptyListLine, cursorUTF16Offset: (emptyListLine as NSString).length)
        XCTAssertEqual(exitCont?.insertText, "")
    }

    func testAutoFormatAndToggleWrap() {
        let messy = "#Title   \r\n\r\n\r\n+   First item\n```py\n#keep_unmodified\n```\n"
        let formatted = autocomplete.formatDocument(messy)
        XCTAssertEqual(formatted, "# Title\n\n- First item\n```py\n#keep_unmodified\n```\n")

        let wrapped = autocomplete.toggleWrap(in: "hello world", selectedRange: NSRange(location: 6, length: 5), marker: "**")
        XCTAssertEqual(wrapped.newText, "hello **world**")
    }

    @MainActor
    func testArmedMarkdownFormatAppliesToSelectedTextAndCollapsesCursor() {
        let textView = NSTextView()
        textView.string = "Select this phrase"
        textView.setSelectedRange(NSRange(location: 7, length: 4))

        let controller = MarkdownEditorController()
        controller.textView = textView

        XCTAssertTrue(controller.hasSelection)
        controller.applyArmedFormat(.bold)

        XCTAssertEqual(textView.string, "Select **this** phrase")
        XCTAssertEqual(textView.selectedRange().length, 0)
        XCTAssertFalse(controller.hasSelection)
    }

    @MainActor
    func testMarkdownFormattingSupportsUndoAndRedo() {
        let textView = NSTextView()
        textView.allowsUndo = true
        textView.string = "Hello world"
        textView.setSelectedRange(NSRange(location: 6, length: 5))

        let controller = MarkdownEditorController()
        controller.textView = textView

        controller.toggleBold()
        XCTAssertEqual(textView.string, "Hello **world**")
        XCTAssertTrue(controller.canUndo)

        controller.undo()
        XCTAssertEqual(textView.string, "Hello world")
        XCTAssertTrue(controller.canRedo)

        controller.redo()
        XCTAssertEqual(textView.string, "Hello **world**")
    }

    func testObsidianMathLatexCalloutsHighlightsAndFootnotes() {
        let renderer = MarkdownHTMLRenderer()
        let md = """
        ---
        title: Calculus
        ---
        # Lecture 1

        Inline math $E = mc^2$ and ==highlighted== #physics [^1]

        $$
        \\frac{\\alpha + \\beta}{\\sqrt{x^2 + 1}}
        $$

        > [!tip] Exam Tip
        > Remember $\\sum_{i=1}^n i$.

        [^1]: Einstein 1905
        """
        let html = renderer.renderBodyHTML(md)
        XCTAssertTrue(html.contains("<math xmlns=\"http://www.w3.org/1998/Math/MathML\""))
        XCTAssertTrue(html.contains("<mfrac>"))
        XCTAssertTrue(html.contains("<msqrt>"))
        XCTAssertTrue(html.contains("<mark>highlighted</mark>"))
        XCTAssertTrue(html.contains("<span class=\"tag\">#physics</span>"))
        XCTAssertTrue(html.contains("callout-tip"))
        XCTAssertTrue(html.contains("Exam Tip"))
        XCTAssertTrue(html.contains("fn-1"))
        XCTAssertFalse(html.contains("title: Calculus"))
    }

    @MainActor
    func testSyntaxHighlighterTokenizesHighlightsTagsCalloutsAndLivePreview() {
        let highlighter = MarkdownSyntaxHighlighter()
        let md = "> [!note] Reminder\nUse ==key formula== for #calculus and **bold**"
        let tokens = highlighter.tokenize(md)
        let kinds = Set(tokens.map(\.kind))
        XCTAssertTrue(kinds.contains(.callout))
        XCTAssertTrue(kinds.contains(.highlight))
        XCTAssertTrue(kinds.contains(.tag))
        XCTAssertTrue(kinds.contains(.bold))

        let storage = NSTextStorage(string: "**bold** text")
        highlighter.applyHighlighting(to: storage, cursorLocation: (md as NSString).length)
        // Delimiter at index 0 should collapse when cursor is away
        let fontAtZero = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(fontAtZero?.pointSize, 1)
    }

    func testSpellCheckIgnoresLaTeXSymbolsAndMathBlocks() {
        let text = #"Use \chevron or $\alpha + \frac{1}{2}$ and `myVar` in prose."#
        let ignored = highlighter.ignoredSpellCheckRanges(in: text)
        let nsText = text as NSString

        let chevronRange = nsText.range(of: #"\chevron"#)
        XCTAssertTrue(ignored.contains { NSIntersectionRange($0, chevronRange).length == chevronRange.length })

        let mathRange = nsText.range(of: #"\alpha"#)
        XCTAssertTrue(ignored.contains { NSIntersectionRange($0, mathRange).length == mathRange.length })

        let codeRange = nsText.range(of: "myVar")
        XCTAssertTrue(ignored.contains { NSIntersectionRange($0, codeRange).length == codeRange.length })

        let proseRange = nsText.range(of: "prose")
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, proseRange).length > 0 })
    }

    @MainActor
    func testSpellCheckIgnoresFencedTildeIndentedAndMultiBacktickCodeBlocksWhileKeepingListProse() {
        let highlighter = MarkdownSyntaxHighlighter()
        let md = """
        Prose with a mispelledd word here.

        ```swift
        let tehBadIdentifier = foooBar()
        // mispelledComment
        ```

        - List item
          ```python
          def baad_func():
              pass
          ```
            - Nested list proseWord

        ~~~bash
        echo tehTildeCode
        ~~~

            let indentedBadVar = 42

        Multi ``code with ` baadTick`` and normalWord.
        """
        let ignored = highlighter.ignoredSpellCheckRanges(in: md)
        let ns = md as NSString

        func isFullyIgnored(_ needle: String) -> Bool {
            let r = ns.range(of: needle)
            XCTAssertNotEqual(r.location, NSNotFound)
            return ignored.contains { NSIntersectionRange($0, r).length == r.length }
        }

        XCTAssertTrue(isFullyIgnored("tehBadIdentifier"))
        XCTAssertTrue(isFullyIgnored("mispelledComment"))
        XCTAssertTrue(isFullyIgnored("baad_func"))
        XCTAssertTrue(isFullyIgnored("tehTildeCode"))
        XCTAssertTrue(isFullyIgnored("indentedBadVar"))
        XCTAssertTrue(isFullyIgnored("baadTick"))

        // Prose and nested list prose must still be spell-checked
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, ns.range(of: "mispelledd")).length > 0 })
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, ns.range(of: "proseWord")).length > 0 })
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, ns.range(of: "normalWord")).length > 0 })

        // Verify Coordinator delegate filters .spelling, .grammar, and .correction inside code blocks
        let editor = MarkdownEditorView(text: .constant(md), controller: MarkdownEditorController())
        let coordinator = editor.makeCoordinator()
        let tv = NSTextView()
        tv.string = md
        let results: [NSTextCheckingResult] = [
            NSTextCheckingResult.spellCheckingResult(range: ns.range(of: "tehBadIdentifier")),
            NSTextCheckingResult.grammarCheckingResult(range: ns.range(of: "baad_func"), details: []),
            NSTextCheckingResult.correctionCheckingResult(range: ns.range(of: "tehTildeCode"), replacementString: "test"),
            NSTextCheckingResult.spellCheckingResult(range: ns.range(of: "mispelledd"))
        ]
        let filtered = coordinator.textView(
            tv,
            didCheckTextIn: NSRange(location: 0, length: ns.length),
            types: NSTextCheckingAllSystemTypes,
            options: [:],
            results: results,
            orthography: NSOrthography.defaultOrthography(forLanguage: "en"),
            wordCount: 30
        )
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.range, ns.range(of: "mispelledd"))
    }

    @MainActor
    func testAyuMidasCodeSyntaxHighlightingInEditorAndHTMLPreview() {
        let md = """
        ```swift
        // Build user
        func greetUser(count: Int) -> String {
            let label = "hi"
            return "\\(label) \\(42)"
        }
        ```
        """

        let html = MarkdownHTMLRenderer().renderDocument(md, title: "Code")
        XCTAssertTrue(html.contains("background: #0d1017;"))
        XCTAssertTrue(html.contains("<span class=\"code-comment\">// Build user</span>"))
        XCTAssertTrue(html.contains("<span class=\"code-keyword\">func</span>"))
        XCTAssertTrue(html.contains("<span class=\"code-function\">greetUser</span>"))
        XCTAssertTrue(html.contains("<span class=\"code-type\">Int</span>"))
        XCTAssertTrue(html.contains("<span class=\"code-string\">&quot;hi&quot;</span>"))

        let highlighter = MarkdownSyntaxHighlighter()
        let storage = NSTextStorage(string: md)
        highlighter.applyHighlighting(to: storage, cursorLocation: 0, isDarkAppearance: true)

        let ns = md as NSString
        func fgColor(of needle: String) -> NSColor? {
            let r = ns.range(of: needle)
            XCTAssertNotEqual(r.location, NSNotFound)
            return storage.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? NSColor
        }

        XCTAssertEqual(fgColor(of: "func"), CodeSyntaxHighlighter.nsColor(for: .keyword, isDarkAppearance: true))
        XCTAssertEqual(fgColor(of: "greetUser"), CodeSyntaxHighlighter.nsColor(for: .function, isDarkAppearance: true))
        XCTAssertEqual(fgColor(of: "Int"), CodeSyntaxHighlighter.nsColor(for: .type, isDarkAppearance: true))
        XCTAssertEqual(fgColor(of: "\"hi\""), CodeSyntaxHighlighter.nsColor(for: .string, isDarkAppearance: true))
        XCTAssertEqual(fgColor(of: "// Build user"), CodeSyntaxHighlighter.nsColor(for: .comment, isDarkAppearance: true))
    }
}
