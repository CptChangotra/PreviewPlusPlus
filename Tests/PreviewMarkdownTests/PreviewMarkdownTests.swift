import AppKit
import PreviewCore
@testable import PreviewMarkdown
import WebKit
import XCTest

final class PreviewMarkdownTests: XCTestCase {
    private let renderer = MarkdownHTMLRenderer()
    private let highlighter = MarkdownSyntaxHighlighter()
    private let autocomplete = MarkdownAutocompleteEngine()

    func testPreviewPlacesLiteralFilenameBeforeMarkdownHeadings() {
        let filename = "Draft 2.1 & <notes>.MARKDOWN"
        let title = MarkdownPDFExporter.cleanTitleBaseName(from: filename)
        let bodyHTML = renderer.renderBodyHTML("# Draft contents\n\nBody text.")
        let preview = renderer.renderPreviewBodyHTML(bodyHTML, inlineTitle: title)

        XCTAssertTrue(preview.hasPrefix("<h1 class=\"note-title\">Draft 2.1 &amp; &lt;notes&gt;</h1>\n"))
        XCTAssertTrue(preview.contains("<h1 id=\"draft-contents\">Draft contents</h1>"))
        XCTAssertEqual(renderer.renderPreviewBodyHTML(bodyHTML, inlineTitle: nil), bodyHTML)
    }

    @MainActor
    func testEditorInlineTitleChangesWithoutEditingTheNote() throws {
        let editor = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        editor.string = "# Contents\n\nBody text."
        editor.allowsUndo = true
        let selectedRange = NSRange(location: 2, length: 8)
        editor.setSelectedRange(selectedRange)

        editor.setInlineTitle("Draft")
        editor.setInlineTitle("Renamed Draft")
        editor.layoutSubtreeIfNeeded()

        let labels = editor.subviews.compactMap { $0 as? NSTextField }
        let label = try XCTUnwrap(labels.first)
        XCTAssertEqual(labels.map(\.stringValue), ["Renamed Draft"])
        XCTAssertGreaterThan(label.frame.width, 0)
        XCTAssertGreaterThan(label.frame.height, 0)
        XCTAssertLessThan(label.frame.maxY, editor.textContainerOrigin.y)
        XCTAssertEqual(editor.string, "# Contents\n\nBody text.")
        XCTAssertEqual(editor.selectedRange(), selectedRange)
        XCTAssertFalse(editor.isolatedUndoManager.canUndo)

        editor.setInlineTitle(nil)
        XCTAssertNil(label.superview)
    }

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
        XCTAssertTrue(renderer.renderInline(#"$x\,dx$"#).contains("data-preview-tex"))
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
        let langLabels = try await view.evaluateJavaScript("[...document.querySelectorAll('.code-block > .code-language')].map(el => el.textContent)") as? [String]
        XCTAssertEqual(langLabels, ["swift"])
        let validIcons = try await view.evaluateJavaScript("""
        [...document.querySelectorAll('button.copy-code')].every(button => {
            const icon = button.querySelector('svg.copy-code-icon[aria-hidden="true"]');
            const path = icon?.querySelector('path');
            return path instanceof SVGPathElement && path.getTotalLength() > 0
                && getComputedStyle(path).stroke === getComputedStyle(button).color
                && button.title === 'Copy code';
        })
        """) as? Bool
        let label = try await view.evaluateJavaScript("document.querySelector('.copy-code-label').textContent") as? String
        XCTAssertEqual(validIcons, true)
        XCTAssertEqual(label, "Copy code")
        let copied = try await view.callAsyncJavaScript("""
        const code = document.querySelector('.code-block pre code');
        return await window.webkit.messageHandlers.copyCode.postMessage(code.textContent);
        """, arguments: [:], in: nil, contentWorld: MarkdownCodeCopy.world) as? Bool
        XCTAssertEqual(copied, true)
        XCTAssertEqual(pasteboard.string(forType: .string), code)

        view.mediaType = "print"
        let buttonDisplay = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('.copy-code')).display") as? String
        let langDisplay = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('.code-language')).display") as? String
        XCTAssertEqual(buttonDisplay, "none")
        XCTAssertEqual(langDisplay, "none")
    }

    @MainActor
    func testEditorRoundsMathAndInlineCodeWithoutChangingSourceOrOtherHighlights() throws {
        let source = "Use $x$ and `f(x)` with ==focus==.\n$$\ny=x\n$$\n```\n$literal$\n```"
        let storage = NSTextStorage(string: source)
        let text = source as NSString
        func attribute(_ key: NSAttributedString.Key, _ needle: String) -> Any? {
            storage.attribute(key, at: text.range(of: needle).location, effectiveRange: nil)
        }
        for dark in [false, true] {
            highlighter.applyHighlighting(to: storage, cursorLocation: 0, isDarkAppearance: dark, roundedCodeBlocks: true)
            XCTAssertEqual(storage.string, source)
            for needle in ["$x$", "f(x)"] {
                XCTAssertNotNil(attribute(.markdownInlineBackground, needle) as? NSColor)
                XCTAssertNil(attribute(.backgroundColor, needle))
            }
            XCTAssertNotNil(attribute(.markdownMathBlock, "y=x"))
            XCTAssertNil(attribute(.markdownInlineBackground, "$literal$"))
            XCTAssertNotNil(attribute(.markdownCodeBlock, "$literal$"))
            XCTAssertNotNil(attribute(.markdownInlineBackground, "focus"))
        }
        highlighter.applyHighlighting(to: storage)
        XCTAssertNil(attribute(.markdownMathBlock, "y=x"))
        XCTAssertNil(attribute(.markdownInlineBackground, "f(x)"))
        XCTAssertNotNil(attribute(.backgroundColor, "f(x)"))
        XCTAssertNotNil(attribute(.backgroundColor, "y=x"))
    }

    @MainActor
    func testEditorDrawsRoundedCodeBlockAcrossTheTextColumn() throws {
        _ = NSApplication.shared
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        view.appearance = NSAppearance(named: .darkAqua)
        view.backgroundColor = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1.0)
        view.drawsBackground = true
        view.textContainerInset = NSSize(width: 28, height: 24)
        view.string = "Intro\n```swift\nlet x = 1\n```\nOutro"
        let storage = try XCTUnwrap(view.textStorage)
        highlighter.applyHighlighting(to: storage, isDarkAppearance: true, roundedCodeBlocks: true)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        let start = (view.string as NSString).range(of: "```swift")
        let glyph = layout.glyphRange(forCharacterRange: start, actualCharacterRange: nil).location
        let top = view.textContainerOrigin.y + layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + MarkdownBlockMetrics.margin
        let left = view.textContainerOrigin.x

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        func red(atX x: CGFloat, y: CGFloat) throws -> CGFloat {
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(x * scale), y: Int(y * scale)))
            return try XCTUnwrap(color.usingColorSpace(.sRGB)).redComponent
        }

        let corner = try red(atX: left + 1, y: top + 2)
        let insideTop = try red(atX: left + 16, y: top + 2)
        let insideLeft = try red(atX: left + 1, y: top + 12)
        XCTAssertLessThan(abs(corner - 0.12), 0.02)
        XCTAssertGreaterThan(insideTop, corner + 0.02)
        XCTAssertLessThan(insideTop - corner, 0.10)
        XCTAssertGreaterThan(insideLeft, corner + 0.02)
        XCTAssertLessThan(insideLeft - corner, 0.10)
    }

    @MainActor
    func testDarkModeCodeAndMathBlocksAreLowContrastAndPreserveLightMode() throws {
        let darkCodeBG = CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: true)
        let lightCodeBG = CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: false)
        XCTAssertLessThanOrEqual(darkCodeBG.alphaComponent, 0.06)
        XCTAssertEqual(lightCodeBG.alphaComponent, 0.06, accuracy: 0.001)

        let darkMathBG = MarkdownSyntaxHighlighter.mathBackground(isDarkAppearance: true)
        let lightMathBG = MarkdownSyntaxHighlighter.mathBackground(isDarkAppearance: false)
        XCTAssertLessThanOrEqual(darkMathBG.alphaComponent, 0.06)
        XCTAssertEqual(lightMathBG.alphaComponent, 0.07, accuracy: 0.001)

        let darkMathFG = try XCTUnwrap(MarkdownSyntaxHighlighter.mathForeground(isDarkAppearance: true).usingColorSpace(.sRGB))
        XCTAssertLessThan(darkMathFG.saturationComponent, 0.30)

        let source = "Use `code` and $x$."
        let storage = NSTextStorage(string: source)
        let ns = source as NSString
        highlighter.applyHighlighting(to: storage, cursorLocation: 0, isDarkAppearance: true, roundedCodeBlocks: true)
        let inlineBG = try XCTUnwrap(storage.attribute(.markdownInlineBackground, at: ns.range(of: "code").location, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(inlineBG.alphaComponent, 0.08, accuracy: 0.001)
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
        XCTAssertTrue(html.contains("data-preview-tex"))
        XCTAssertTrue(html.contains(#"\frac{\alpha + \beta}{\sqrt{x^2 + 1}}"#))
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
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, ns.range(of: "Nested")).length > 0 })
        XCTAssertFalse(ignored.contains { NSIntersectionRange($0, ns.range(of: "Multi")).length > 0 })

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
    func testMarkdownNSTextViewSuppressesSpellingStateInMathAndCodeOnInitialLoad() throws {
        let md = """
        Prose with mispelledd word.
        Math $\\foobarr + \\bazqux$ and `inlinCodeErr`.

        ```swift
        let tehBadIdentifier = 1
        ```

        $$
        \\displayMathErr = 2
        $$
        """
        let ns = md as NSString
        let textView = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.string = md
        textView.isContinuousSpellCheckingEnabled = true
        let editor = MarkdownEditorView(text: .constant(md), controller: MarkdownEditorController())
        let coordinator = editor.makeCoordinator()
        coordinator.applyHighlighting(to: textView, cursor: 0)

        let layout = try XCTUnwrap(textView.layoutManager)
        let spellingFlag = 1
        for needle in ["mispelledd", "foobarr", "inlinCodeErr", "tehBadIdentifier", "displayMathErr"] {
            let range = ns.range(of: needle)
            XCTAssertNotEqual(range.location, NSNotFound)
            textView.setSpellingState(spellingFlag, range: range)
        }

        XCTAssertNotNil(layout.temporaryAttribute(.spellingState, atCharacterIndex: ns.range(of: "mispelledd").location, effectiveRange: nil))
        for ignored in ["foobarr", "inlinCodeErr", "tehBadIdentifier", "displayMathErr"] {
            XCTAssertNil(
                layout.temporaryAttribute(.spellingState, atCharacterIndex: ns.range(of: ignored).location, effectiveRange: nil),
                "Expected .spellingState to be suppressed for \(ignored)"
            )
        }
    }

    @MainActor
    func testSemanticCodeSyntaxHighlightingInEditorAndHTMLPreview() {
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
        XCTAssertTrue(html.contains("background: color-mix(in srgb, CanvasText 6%, transparent);"))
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

        XCTAssertEqual(fgColor(of: "func"), CodeSyntaxHighlighter.markdownColor(for: .keyword))
        XCTAssertEqual(fgColor(of: "greetUser"), CodeSyntaxHighlighter.markdownColor(for: .function))
        XCTAssertEqual(fgColor(of: "Int"), CodeSyntaxHighlighter.markdownColor(for: .type))
        XCTAssertEqual(fgColor(of: "\"hi\""), CodeSyntaxHighlighter.markdownColor(for: .string))
        XCTAssertEqual(fgColor(of: "// Build user"), CodeSyntaxHighlighter.markdownColor(for: .comment))
    }

    func testRenderedMarkdownIncludesRoundedTableCSSRules() {
        let html = renderer.renderDocument("| A | B |\n| --- | --- |\n| 1 | 2 |\n")
        XCTAssertTrue(html.contains("border-radius: 8px;"))
        XCTAssertTrue(html.contains("border-collapse: separate;"))
        XCTAssertTrue(html.contains("border-spacing: 0;"))
        XCTAssertTrue(html.contains(".table-scroll"))
    }

    @MainActor
    func testTableRoundedCornersAndEdgeCasesInLightAndDarkWKWebView() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 480, height: 600), configuration: config)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader

        let wideCols = (1...12).map { "Column_\($0)_Header" }.joined(separator: " | ")
        let wideSep = Array(repeating: "---", count: 12).joined(separator: " | ")
        let wideVals = (1...12).map { "LongValue_\($0)_Content" }.joined(separator: " | ")
        let md = """
        | A | B |
        | --- | --- |
        | 1 | 2 |
        | 3 | 4 |

        | HeaderOnlyA | HeaderOnlyB |
        | --- | --- |

        | SingleCol |
        | --- |
        |  |

        | \(wideCols) |
        | \(wideSep) |
        | \(wideVals) |
        """
        let html = renderer.renderDocument(md, title: "Tables")

        for appearanceName: NSAppearance.Name in [.aqua, .darkAqua] {
            webView.appearance = NSAppearance(named: appearanceName)
            try await loader.load(html: html, baseURL: nil, in: webView)

            let checkJSON = try await webView.evaluateJavaScript(#"""
            (() => {
              const wrappers = [...document.querySelectorAll('.table-scroll')];
              const tables = wrappers.map(w => w.querySelector('table'));
              const std = tables[0];
              const stdStyle = getComputedStyle(std);
              const wrap0Style = getComputedStyle(wrappers[0]);
              const th0 = std.querySelector('thead th:first-child');
              const th1 = std.querySelector('thead th:last-child');
              const tdLastRow0 = std.querySelector('tbody tr:last-child td:first-child');
              const tdLastRow1 = std.querySelector('tbody tr:last-child td:last-child');

              const headerOnly = tables[1];
              const hoTh = headerOnly.querySelector('thead th:first-child');

              const singleCol = tables[2];
              const scTh = singleCol.querySelector('thead th');
              const scTd = singleCol.querySelector('tbody td');

              const wideWrap = wrappers[3];
              const wideWrapStyle = getComputedStyle(wideWrap);
              const wideTableStyle = getComputedStyle(tables[3]);

              return JSON.stringify({
                count: wrappers.length,
                wrapRadius: wrap0Style.borderTopLeftRadius,
                wrapBorderTop: wrap0Style.borderTopWidth,
                wrapOverflowX: wrap0Style.overflowX,
                stdCollapse: stdStyle.borderCollapse,
                th0Left: getComputedStyle(th0).borderLeftWidth,
                th0Top: getComputedStyle(th0).borderTopWidth,
                th0Right: getComputedStyle(th0).borderRightWidth,
                th0Bottom: getComputedStyle(th0).borderBottomWidth,
                th1Right: getComputedStyle(th1).borderRightWidth,
                tdLastBottom: getComputedStyle(tdLastRow0).borderBottomWidth,
                tdLastRight: getComputedStyle(tdLastRow1).borderRightWidth,
                headerOnlyThBottom: getComputedStyle(hoTh).borderBottomWidth,
                singleColThRight: getComputedStyle(scTh).borderRightWidth,
                singleColTdBottom: getComputedStyle(scTd).borderBottomWidth,
                singleColTdHeight: scTd.getBoundingClientRect().height,
                wideScrolls: wideWrap.scrollWidth > wideWrap.clientWidth,
                wideWrapRadius: wideWrapStyle.borderTopLeftRadius,
                wideTableRadius: wideTableStyle.borderTopLeftRadius
              });
            })()
            """#) as? String

            let data = try XCTUnwrap(checkJSON?.data(using: .utf8))
            let info = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(info["count"] as? Int, 4)
            XCTAssertEqual(info["wrapRadius"] as? String, "8px")
            XCTAssertEqual(info["wrapBorderTop"] as? String, "1px")
            XCTAssertEqual(info["wrapOverflowX"] as? String, "auto")
            XCTAssertEqual(info["stdCollapse"] as? String, "separate")
            XCTAssertEqual(info["th0Left"] as? String, "0px")
            XCTAssertEqual(info["th0Top"] as? String, "0px")
            XCTAssertEqual(info["th0Right"] as? String, "1px")
            XCTAssertEqual(info["th0Bottom"] as? String, "1px")
            XCTAssertEqual(info["th1Right"] as? String, "0px")
            XCTAssertEqual(info["tdLastBottom"] as? String, "0px")
            XCTAssertEqual(info["tdLastRight"] as? String, "0px")
            XCTAssertEqual(info["headerOnlyThBottom"] as? String, "0px")
            XCTAssertEqual(info["singleColThRight"] as? String, "0px")
            XCTAssertEqual(info["singleColTdBottom"] as? String, "0px")
            XCTAssertGreaterThan(info["singleColTdHeight"] as? Double ?? 0, 10)
            XCTAssertEqual(info["wideScrolls"] as? Bool, true)
            XCTAssertEqual(info["wideWrapRadius"] as? String, "8px")
            XCTAssertEqual(info["wideTableRadius"] as? String, "0px")
        }
    }

    @MainActor
    func testMarkdownContentWidthFullAndReadablePreservesScrollAnchorAndHasNoHorizontalOverflow() async throws {
        _ = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 420), configuration: config)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader

        let paragraphs = (1...35).map { idx in
            "Paragraph \(idx): " + String(repeating: "Swift native rendering avoids layout jumps. ", count: 4)
        }.joined(separator: "\n\n")
        let md = "# Width Test\n\n" + paragraphs + "\n\nLink: https://example.com/" + String(repeating: "a", count: 90)
        let fullHTML = renderer.renderDocument(md, title: "Width")
        XCTAssertTrue(fullHTML.contains("data-content-width=\"readable\""))

        let context = MarkdownHTMLRenderContext(contentWidth: .fullWidth)
        let renderedFull = MarkdownHTMLRenderer(context: context).renderDocument(md, title: "Width")
        XCTAssertTrue(renderedFull.contains("data-content-width=\"full\""))
        try await loader.load(html: renderedFull, baseURL: nil, in: webView)

        let fullMetrics = try await webView.evaluateJavaScript("""
        JSON.stringify({
          mainWidth: Math.round(document.querySelector('main').getBoundingClientRect().width),
          clientWidth: document.documentElement.clientWidth,
          overflowX: document.documentElement.scrollWidth > document.documentElement.clientWidth
        })
        """) as? String
        let fullData = try XCTUnwrap(fullMetrics?.data(using: .utf8))
        let fullJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: fullData) as? [String: Any])
        let clientWidth = try XCTUnwrap(fullJSON["clientWidth"] as? Int)
        XCTAssertEqual(fullJSON["mainWidth"] as? Int, clientWidth - 48)
        XCTAssertEqual(fullJSON["overflowX"] as? Bool, false)

        // Scroll to a middle paragraph, toggle to readable and back, verifying scroll anchor stays near viewport top.
        let coordinator = MarkdownWebPreviewView.Coordinator()
        _ = try await webView.evaluateJavaScript("""
        (() => {
          const target = document.querySelectorAll('main p')[14];
          target.id = 'anchor-p';
          target.scrollIntoView({ block: 'start' });
          return true;
        })()
        """)
        let beforeTop = try await webView.evaluateJavaScript("document.getElementById('anchor-p').getBoundingClientRect().top") as? Double ?? 999
        XCTAssertLessThan(abs(beforeTop), 8)

        coordinator.applyContentWidth(.readable, in: webView)
        try await Task.sleep(for: .milliseconds(50))
        let readableMainWidth = try await webView.evaluateJavaScript("Math.round(document.querySelector('main').getBoundingClientRect().width)") as? Int ?? 9999
        let afterReadableTop = try await webView.evaluateJavaScript("document.getElementById('anchor-p').getBoundingClientRect().top") as? Double ?? 999
        let scrollYReadable = try await webView.evaluateJavaScript("window.scrollY") as? Double ?? 0
        XCTAssertLessThan(readableMainWidth, 900)
        XCTAssertGreaterThan(scrollYReadable, 100)
        XCTAssertLessThan(abs(afterReadableTop - beforeTop), 20)

        coordinator.applyContentWidth(.fullWidth, in: webView)
        try await Task.sleep(for: .milliseconds(50))
        let afterFullTop = try await webView.evaluateJavaScript("document.getElementById('anchor-p').getBoundingClientRect().top") as? Double ?? 999
        let scrollYFull = try await webView.evaluateJavaScript("window.scrollY") as? Double ?? 0
        XCTAssertGreaterThan(scrollYFull, 100)
        XCTAssertLessThan(abs(afterFullTop - beforeTop), 20)

        // Narrow window: no horizontal overflow for normal paragraphs or long URLs.
        webView.frame = CGRect(x: 0, y: 0, width: 340, height: 420)
        try await Task.sleep(for: .milliseconds(50))
        let narrowOverflow = try await webView.evaluateJavaScript("document.documentElement.scrollWidth > window.innerWidth") as? Bool
        XCTAssertEqual(narrowOverflow, false)
    }

    func testJSONDocumentFormatterPrettyPrintsValidJSONAndReportsInvalidJSON() throws {
        let minified = #"{"z":1,"url":"https://example.com/a/b","nested":{"b":true,"a":null}}"#
        let formatted = try JSONDocumentFormatter.prettyPrint(minified).get()
        XCTAssertTrue(formatted.contains("\n"))
        XCTAssertTrue(formatted.contains("https://example.com/a/b"))
        let nestedIdx = try XCTUnwrap(formatted.range(of: "\"nested\"")?.lowerBound)
        let zIdx = try XCTUnwrap(formatted.range(of: "\"z\"")?.lowerBound)
        XCTAssertLessThan(nestedIdx, zIdx)

        let invalid = #"{"unterminated": [1, 2"#
        if case .success = JSONDocumentFormatter.prettyPrint(invalid) {
            XCTFail("Expected invalid JSON to fail formatting")
        }
    }

    @MainActor
    func testPlainTextEditorHighlightsJSONAndDisablesSpellCheckForJSONOnly() throws {
        let jsonText = #"{"name": "Preview++", "count": 42, "ok": true}"#
        let controller = MarkdownEditorController()
        let jsonView = PlainTextEditorView(text: .constant(jsonText), isJSON: true, controller: controller)
        let jsonCoord = jsonView.makeCoordinator()
        let jsonTextView = PlainTextNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        jsonTextView.string = jsonText
        jsonCoord.applyStyling(to: jsonTextView)
        let storage = try XCTUnwrap(jsonTextView.textStorage)
        let ns = jsonText as NSString
        let keyColor = try XCTUnwrap(storage.attribute(.foregroundColor, at: ns.range(of: "\"name\"").location, effectiveRange: nil) as? NSColor)
        let numColor = try XCTUnwrap(storage.attribute(.foregroundColor, at: ns.range(of: "42").location, effectiveRange: nil) as? NSColor)
        XCTAssertNotEqual(keyColor, numColor)
    }

    @MainActor
    func testQuotesShowOnlyABarAndCalloutsCarryTheirSignatureFill() throws {
        let md = "> First\n> Second\n\nText\n\n> Other"
        let storage = NSTextStorage(string: md)
        highlighter.applyHighlighting(to: storage, isDarkAppearance: true, roundedCodeBlocks: true)
        var bar = NSRange()
        let all = NSRange(location: 0, length: storage.length)
        XCTAssertNotNil(storage.attribute(.markdownBlockquote, at: 0, longestEffectiveRange: &bar, in: all))
        XCTAssertEqual(bar, (md as NSString).range(of: "> First\n> Second"), "consecutive lines share one bar")
        XCTAssertNil(storage.attribute(.backgroundColor, at: 2, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.markdownInlineBackground, at: 2, effectiveRange: nil))

        let html = MarkdownHTMLRenderer().renderDocument("> Quote\n\n> [!TIP] Title\n> Body\n\n> [!unknown]\n> Body")
        XCTAssertFalse(html.contains("--quote-bg"))
        XCTAssertTrue(html.contains("class=\"callout callout-tip tone-tip\""))
        XCTAssertTrue(html.contains("class=\"callout callout-unknown tone-note\""))
        XCTAssertTrue(html.contains(".callout.tone-tip { --callout-color: \(MarkdownCallout.tip.tone.css); }"))
        XCTAssertTrue(html.contains("var(--callout-color) 18%"))
    }

    @MainActor
    func testPaletteStaysReadableAndUnsaturated() throws {
        func contrast(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        for dark in [true, false] {
            let page = NSColor(srgbRed: dark ? 30 / 255 : 1, green: dark ? 30 / 255 : 1, blue: dark ? 30 / 255 : 1, alpha: 1)
            for kind in CodeTokenKind.allCases {
                let color = MarkdownPalette.code(kind).resolved(isDark: dark)
                let surface = try XCTUnwrap(page.blended(withFraction: 0.06, of: dark ? .white : .black))
                XCTAssertGreaterThan(contrast(MarkdownPalette.luminance(color), MarkdownPalette.luminance(surface)), 4.4, "\(kind) dark: \(dark)")
            }
            for callout in MarkdownCallout.allCases {
                let color = callout.tone.resolved(isDark: dark)
                let fill = try XCTUnwrap(page.blended(withFraction: 0.18, of: color))
                XCTAssertGreaterThan(contrast(MarkdownPalette.luminance(color), MarkdownPalette.luminance(fill)), 4.5, "\(callout) dark: \(dark)")
            }
            for accent in [NSColor.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray] {
                let link = try XCTUnwrap(MarkdownPalette.softened(accent, isDark: dark).usingColorSpace(.sRGB))
                let source = try XCTUnwrap(accent.usingColorSpace(.sRGB))
                XCTAssertGreaterThanOrEqual(contrast(MarkdownPalette.luminance(link), MarkdownPalette.luminance(page)), 4.5)
                XCTAssertLessThanOrEqual(link.saturationComponent, source.saturationComponent * 0.65 + 0.01)
            }
        }
    }

    @MainActor
    func testUnclosedCodeFencesAndInlineBackticksStayPlainTextUntilMatched() {
        let unclosedFence = """
        Intro
        ```swift
        let x = 1
        # Heading stays normal
        """
        let fenceTokens = highlighter.tokenize(unclosedFence)
        XCTAssertTrue(fenceTokens.filter { $0.kind == .fencedCodeBlock }.isEmpty)
        XCTAssertEqual(fenceTokens.filter { $0.kind == .heading1 }.count, 1)

        let fenceStorage = NSTextStorage(string: unclosedFence)
        highlighter.applyHighlighting(to: fenceStorage, isDarkAppearance: true, roundedCodeBlocks: true)
        let letLoc = (unclosedFence as NSString).range(of: "let x = 1").location
        XCTAssertNil(fenceStorage.attribute(.markdownCodeBlock, at: letLoc, effectiveRange: nil))

        let unclosedInline = "Before `unfinished code and prose"
        let inlineTokens = highlighter.tokenize(unclosedInline)
        XCTAssertTrue(inlineTokens.filter { $0.kind == .inlineCode }.isEmpty)

        let matchedInline = "Before `code` and after"
        let matchedTokens = highlighter.tokenize(matchedInline)
        XCTAssertEqual(matchedTokens.filter { $0.kind == .inlineCode }.count, 1)

        let matchedFence = """
        ```swift
        let x = 1
        ```
        """
        let matchedFenceTokens = highlighter.tokenize(matchedFence)
        XCTAssertEqual(matchedFenceTokens.filter { $0.kind == .fencedCodeBlock }.count, 1)
    }

    @MainActor
    func testInlineCodeDelimitersCollapseInEditorOnlyAndStayVisibleInSplitRawSource() throws {
        for source in ["Use `code` here", "Use ``code`` here"] {
            let ns = source as NSString
            let markerLen = source.contains("``") ? 2 : 1
            let storage = NSTextStorage(string: source)
            let openRange = ns.range(of: String(repeating: "`", count: markerLen))
            let closeRange = ns.range(of: String(repeating: "`", count: markerLen), options: .backwards)

            // Editor-only (.livePreview): cursor away hides backticks.
            highlighter.applyHighlighting(to: storage, cursorLocation: ns.length, isDarkAppearance: true,
                                          roundedCodeBlocks: true, mode: .livePreview)
            for idx in [openRange.location, openRange.upperBound - 1, closeRange.location, closeRange.upperBound - 1] {
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(font.pointSize, 1, "Expected collapsed backtick in livePreview for \(source)")
                XCTAssertEqual(color, .clear)
            }
            XCTAssertNotNil(storage.attribute(.markdownInlineBackground, at: ns.range(of: "code").location, effectiveRange: nil))

            // Editor-only (.livePreview): cursor inside reveals softly muted backticks.
            highlighter.applyHighlighting(to: storage, cursorLocation: ns.range(of: "code").location, isDarkAppearance: true,
                                          roundedCodeBlocks: true, mode: .livePreview)
            for idx in [openRange.location, closeRange.location] {
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
                XCTAssertGreaterThan(font.pointSize, 10)
                XCTAssertGreaterThan(color.alphaComponent, 0.4)
            }

            // Split-pane (.rawSource): backticks ALWAYS remain visible even when cursor is away.
            highlighter.applyHighlighting(to: storage, cursorLocation: ns.length, isDarkAppearance: true,
                                          roundedCodeBlocks: false, mode: .rawSource)
            for idx in [openRange.location, closeRange.location] {
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(font.pointSize, 14)
                XCTAssertEqual(color, VSCodeMarkdownPalette.color(.punctuation, isDark: true))
            }
        }
    }

    @MainActor
    func testEditorOnlyHidesSyntaxForAllConstructsUntilCursorEnters() throws {
        let md = """
        # Title

        ## Subtitle

        ***both*** and _it_ and snake_case_word

        ```swift
        let x = 1
        ```

        $a + b$

        $$
        y = x
        $$

        > Quoted note

        > [!note] Exam Tip

        Visit [Example](https://example.com) and [[Target|Alias]] and ![pic](a.png)

        Footnote[^1] <!-- secret -->

        ---

        `**not bold**`
        """
        let ns = md as NSString
        let storage = NSTextStorage(string: md)

        func fontAt(_ loc: Int) throws -> NSFont {
            try XCTUnwrap(storage.attribute(.font, at: loc, effectiveRange: nil) as? NSFont)
        }
        func colorAt(_ loc: Int) throws -> NSColor {
            try XCTUnwrap(storage.attribute(.foregroundColor, at: loc, effectiveRange: nil) as? NSColor)
        }

        // Tokenize invariants: no bold inside inline code, image is not a link, snake_case is not italic.
        let tokens = highlighter.tokenize(md)
        XCTAssertTrue(tokens.filter { $0.kind == .bold }.isEmpty)
        XCTAssertEqual(tokens.filter { $0.kind == .boldItalic }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .italic }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .image }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .link }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .wikilink }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .footnote }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .htmlComment }.count, 1)

        // Cursor far away from every construct (past EOF would still be on `**not bold**`, so use a non-matching gap).
        let awayCursor = ns.range(of: "and snake_case_word").location + 2
        highlighter.applyHighlighting(to: storage, cursorLocation: awayCursor, isDarkAppearance: true,
                                      roundedCodeBlocks: true, mode: .livePreview)

        // Headings hide `# ` / `## `
        XCTAssertEqual(try fontAt(ns.range(of: "# Title").location).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(ns.range(of: "Title").location).pointSize, 18)
        XCTAssertEqual(try fontAt(ns.range(of: "## Subtitle").location).pointSize, 1)

        // Bold+italic & underscore italic hide delimiters
        XCTAssertEqual(try fontAt(ns.range(of: "***both***").location).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "_it_").location).pointSize, 1)

        // Fenced code block collapses opening & closing fence lines and records language
        let fenceOpen = ns.range(of: "```swift").location
        let fenceClose = ns.range(of: "\n```\n").location + 1
        XCTAssertEqual(try fontAt(fenceOpen).pointSize, 1)
        XCTAssertEqual(try colorAt(fenceOpen), .clear)
        XCTAssertEqual(try fontAt(fenceClose).pointSize, 1)
        let collapsedPara = try XCTUnwrap(storage.attribute(.paragraphStyle, at: fenceOpen, effectiveRange: nil) as? NSParagraphStyle)
        // The hidden fence line is only the padding above the code, with or without a language.
        XCTAssertEqual(collapsedPara.maximumLineHeight, MarkdownBlockMetrics.padding + MarkdownBlockMetrics.margin)
        XCTAssertEqual(storage.attribute(.markdownCodeLanguage, at: ns.range(of: "let x = 1").location, effectiveRange: nil) as? String, "swift")

        // Inline math & display math collapse `$` and `$$`
        let inlineMath = ns.range(of: "$a + b$")
        XCTAssertEqual(try fontAt(inlineMath.location).pointSize, 1)
        XCTAssertEqual(try fontAt(inlineMath.upperBound - 1).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(inlineMath.location + 1).pointSize, 10)
        let displayOpen = ns.range(of: "$$\ny = x").location
        let displayClose = ns.range(of: "y = x\n$$").upperBound - 1
        XCTAssertEqual(try fontAt(displayOpen).pointSize, 1)
        XCTAssertEqual(try fontAt(displayClose).pointSize, 1)

        // Blockquote hides `> `
        XCTAssertEqual(try fontAt(ns.range(of: "> Quoted note").location).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(ns.range(of: "Quoted note").location).pointSize, 10)

        // Callout hides `> `, `[!`, and `]`
        let callout = ns.range(of: "> [!note] Exam Tip")
        XCTAssertEqual(try fontAt(callout.location).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "[!note]").location).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "[!note]").upperBound - 1).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(ns.range(of: "Exam Tip").location).pointSize, 10)

        // Link hides `[` and `](url)`
        let link = ns.range(of: "[Example](https://example.com)")
        XCTAssertEqual(try fontAt(link.location).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "](https://example.com)").location).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(ns.range(of: "Example").location).pointSize, 10)

        // Wikilink with alias hides `[[Target|` and `]]`
        let wiki = ns.range(of: "[[Target|Alias]]")
        XCTAssertEqual(try fontAt(wiki.location).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "Target").location).pointSize, 1)
        XCTAssertEqual(try fontAt(wiki.upperBound - 1).pointSize, 1)
        XCTAssertGreaterThan(try fontAt(ns.range(of: "Alias").location).pointSize, 10)

        // Footnote hides `^`, HTML comment hides `<!--` and `-->`, HR draws custom rule
        XCTAssertEqual(try fontAt(ns.range(of: "[^1]").location + 1).pointSize, 1)
        XCTAssertEqual(try fontAt(ns.range(of: "<!-- secret -->").location).pointSize, 1)
        let hrLoc = ns.range(of: "\n---\n").location + 1
        XCTAssertEqual(try fontAt(hrLoc).pointSize, 1)
        XCTAssertNotNil(storage.attribute(.markdownHorizontalRule, at: hrLoc, effectiveRange: nil))

        // Selection overlap reveals the fenced code block fences
        highlighter.applyHighlighting(to: storage, selectedRange: NSRange(location: fenceOpen + 2, length: 2),
                                      isDarkAppearance: true, roundedCodeBlocks: true, mode: .livePreview)
        XCTAssertGreaterThan(try fontAt(fenceOpen).pointSize, 10)
        XCTAssertGreaterThan(try fontAt(fenceClose).pointSize, 10)
        XCTAssertNil(storage.attribute(.markdownCodeLanguage, at: ns.range(of: "let x = 1").location, effectiveRange: nil))
    }

    @MainActor
    func testSplitPaneRawSourceShowsAllMarkdownSyntaxWithVSCodeColors() throws {
        let md = """
        # Heading

        **bold** *italic* `code` $x+1$

        ```swift
        let answer = 42
        ```

        > Quote line
        > [!tip] Callout

        - Item
        [Link](https://example.com) [[Note|Alias]] #tag <!-- comment -->
        ---
        """
        let ns = md as NSString
        let storage = NSTextStorage(string: md)

        for isDark in [true, false] {
            highlighter.applyHighlighting(to: storage, cursorLocation: 0, isDarkAppearance: isDark,
                                          roundedCodeBlocks: false, mode: .rawSource)

            // Every single character stays full monospace 14 pt with visible non-clear color.
            for idx in 0..<ns.length {
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(font.pointSize, 14, "Raw source must never shrink syntax at index \(idx)")
                XCTAssertNotEqual(color, .clear, "Raw source must never hide syntax at index \(idx)")
            }

            // No live-preview rounded block / rule overlay attributes in raw source mode.
            for key: NSAttributedString.Key in [.markdownCodeBlock, .markdownMathBlock, .markdownBlockquote,
                                                .markdownInlineBackground, .markdownCodeLanguage, .markdownHorizontalRule] {
                var found = false
                storage.enumerateAttribute(key, in: NSRange(location: 0, length: ns.length)) { value, _, stop in
                    if value != nil {
                        found = true
                        stop.pointee = true
                    }
                }
                XCTAssertFalse(found, "Unexpected live-preview attribute \(key.rawValue) in rawSource mode")
            }

            // VS Code colors applied cleanly across constructs.
            let fg = { (needle: String) in
                storage.attribute(.foregroundColor, at: ns.range(of: needle).location, effectiveRange: nil) as? NSColor
            }
            XCTAssertEqual(fg("Heading"), VSCodeMarkdownPalette.color(.heading, isDark: isDark))
            XCTAssertEqual(fg("bold"), VSCodeMarkdownPalette.color(.bold, isDark: isDark))
            XCTAssertEqual(fg("italic"), VSCodeMarkdownPalette.color(.italic, isDark: isDark))
            XCTAssertEqual(fg("code"), VSCodeMarkdownPalette.color(.inlineCode, isDark: isDark))
            XCTAssertEqual(fg("x+1"), VSCodeMarkdownPalette.color(.math, isDark: isDark))
            XCTAssertEqual(fg("Quote line"), VSCodeMarkdownPalette.color(.blockquote, isDark: isDark))
            XCTAssertEqual(fg("swift"), VSCodeMarkdownPalette.color(.language, isDark: isDark))
            XCTAssertEqual(fg("https://example.com"), VSCodeMarkdownPalette.color(.linkURL, isDark: isDark))
            XCTAssertEqual(fg("#tag"), VSCodeMarkdownPalette.color(.tag, isDark: isDark))
            XCTAssertEqual(fg("<!-- comment -->"), VSCodeMarkdownPalette.color(.blockquote, isDark: isDark))
            XCTAssertEqual(fg("---"), VSCodeMarkdownPalette.color(.heading, isDark: isDark))
        }
    }

    @MainActor
    func testSplitEditorKeepsLivePreviewAndOverlays() throws {
        _ = NSApplication.shared
        let sample = "# Title\n\n**bold** and `code`\n"
        let liveEditor = MarkdownEditorView(text: .constant(sample), highlightMode: .livePreview, livePreviewImages: true)
        let splitView = MarkdownSplitEditorView(
            editor: liveEditor,
            preview: MarkdownWebPreviewView(markdown: sample, title: "Test"),
            showsPreview: true
        )
        let coordinator = splitView.makeCoordinator()
        XCTAssertEqual(coordinator.editorCoordinator.parent.highlightMode, .livePreview)
        XCTAssertTrue(coordinator.editorCoordinator.parent.livePreviewImages)

        let tv = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        tv.string = sample
        coordinator.editorCoordinator.textView = tv
        coordinator.editorCoordinator.applyHighlighting(to: tv, cursor: (sample as NSString).length)
        let storage = try XCTUnwrap(tv.textStorage)
        let hashFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(hashFont.pointSize, 1)
        let boldStarFont = try XCTUnwrap(storage.attribute(.font, at: (sample as NSString).range(of: "**bold**").location, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(boldStarFont.pointSize, 1)
    }

    @MainActor
    func testMarkdownTableParserHandlesAlignmentsEscapesCodeBlocksAndInvalidTables() throws {
        let md = """
        Intro

        | Name | Score | Ratio |
        | :--- | :---: | ---: |
        | **Alice** | `10` | a \\| b |
        | Bob | $x$ |  |

        | HeaderOnly | Col2 |
        | --- | --- |

        ```markdown
        | Not | A |
        | --- | --- |
        | Table | Here |
        ```

        | Missing | Delimiter |
        | Row | Only |

        | Mismatch | Cols |
        | --- | --- | --- |
        | 1 | 2 |

        NoLeading | Second
        --- | ---
        L | R
        """
        let tables = MarkdownParsedTable.parse(markdown: md)
        XCTAssertEqual(tables.count, 3)

        let first = tables[0]
        XCTAssertEqual(first.headers, ["Name", "Score", "Ratio"])
        XCTAssertEqual(first.alignments, [.left, .center, .right])
        XCTAssertEqual(first.rows.count, 2)
        XCTAssertEqual(first.rows[0], ["**Alice**", "`10`", "a | b"])
        XCTAssertEqual(first.rows[1], ["Bob", "$x$", ""])
        let ns = md as NSString
        XCTAssertEqual(ns.substring(with: NSRange(location: first.headerContentLocation, length: 4)), "Name")
        XCTAssertFalse(ns.substring(with: first.range).hasSuffix("\n"))

        XCTAssertEqual(tables[1].headers, ["HeaderOnly", "Col2"])
        XCTAssertTrue(tables[1].rows.isEmpty)

        let noLeading = tables[2]
        XCTAssertEqual(noLeading.headers, ["NoLeading", "Second"])
        XCTAssertEqual(noLeading.rows, [["L", "R"]])
        XCTAssertEqual(ns.substring(with: NSRange(location: noLeading.headerContentLocation, length: 9)), "NoLeading")
    }

    @MainActor
    func testEditorOnlyRendersTableInPlaceWhenCursorOutsideAndRevealsRawOnEditOrSplit() throws {
        _ = NSApplication.shared
        let md = """
        Intro line

        | Item | Price |
        | :--- | ---: |
        | **Apple** | `1.50` |
        | Banana | $2$ |

        Outro line
        """
        let ns = md as NSString
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let scrollView = NSScrollView(frame: window.contentView!.bounds)
        scrollView.hasVerticalScroller = true
        let editor = MarkdownEditorView(text: .constant(md), highlightMode: .livePreview, livePreviewImages: false)
        let coord = editor.makeCoordinator()
        let textView = editor.makeConfiguredTextView(coordinator: coord)
        scrollView.documentView = textView
        window.contentView = scrollView
        coord.textView = textView
        coord.observeScrollView(scrollView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        coord.applyHighlighting(to: textView, cursor: 0)
        coord.layoutVisibleImageCards()

        let storage = try XCTUnwrap(textView.textStorage)
        let headerLoc = ns.range(of: "| Item | Price |").location
        let bodyLoc = ns.range(of: "| Banana | $2$ |").location
        let sepLoc = ns.range(of: "| :--- | ---: |").location
        let outroLoc = ns.range(of: "Outro line").location

        // Cursor on intro -> table is rendered in place and raw lines are collapsed.
        XCTAssertEqual(coord.activeTableViews.count, 1)
        let tableView = try XCTUnwrap(coord.activeTableViews.values.first)
        XCTAssertGreaterThan(tableView.frame.height, 60)
        XCTAssertEqual((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize, 1)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: headerLoc, effectiveRange: nil) as? NSColor, .clear)
        let lastRowPara = try XCTUnwrap(storage.attribute(.paragraphStyle, at: bodyLoc, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertGreaterThan(lastRowPara.paragraphSpacing, tableView.frame.height)

        // Click rendered table -> moves caret into first header cell and reveals raw source.
        tableView.onEditSource?(try XCTUnwrap(tableView.table))
        XCTAssertEqual(textView.selectedRange().location, ns.range(of: "Item").location)
        coord.applyHighlighting(to: textView, cursor: textView.selectedRange().location)
        coord.layoutVisibleImageCards()
        XCTAssertTrue(coord.activeTableViews.isEmpty)
        XCTAssertEqual((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize, MarkdownStyle().size * 0.9)

        // Cursor on delimiter row or body row -> whole table stays raw.
        for loc in [sepLoc + 2, bodyLoc + 3] {
            textView.setSelectedRange(NSRange(location: loc, length: 0))
            coord.applyHighlighting(to: textView, cursor: loc)
            coord.layoutVisibleImageCards()
            XCTAssertTrue(coord.activeTableViews.isEmpty)
            XCTAssertNil(storage.attribute(.markdownHidden, at: ns.range(of: "**Apple**").location, effectiveRange: nil))
            XCTAssertTrue(coord.placements.isEmpty)
            XCTAssertEqual((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize, MarkdownStyle().size * 0.9)
        }

        // Cursor on Outro line -> table renders in place again.
        textView.setSelectedRange(NSRange(location: outroLoc, length: 0))
        coord.applyHighlighting(to: textView, cursor: outroLoc)
        coord.layoutVisibleImageCards()
        XCTAssertEqual(coord.activeTableViews.count, 1)

        // Selection overlapping any part of table -> raw source.
        textView.setSelectedRange(NSRange(location: outroLoc - 2, length: 3))
        coord.applyHighlighting(to: textView, cursor: outroLoc - 2)
        coord.layoutVisibleImageCards()
        XCTAssertTrue(coord.activeTableViews.isEmpty)

        // Split-pane (.rawSource) -> never renders in-place table overlays.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        var rawEditor = editor
        rawEditor.highlightMode = .rawSource
        rawEditor.applyUpdates(to: textView, coordinator: coord)
        coord.layoutVisibleImageCards()
        XCTAssertTrue(coord.activeTableViews.isEmpty)
        XCTAssertEqual((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize, 14)
        XCTAssertNotEqual(storage.attribute(.foregroundColor, at: headerLoc, effectiveRange: nil) as? NSColor, .clear)
    }

    @MainActor
    func testInlineTableCellFormatterAndWideTableHorizontalLayout() throws {
        let cell = MarkdownTableCellFormatter.attributedCell(
            "**Bold** *it* `code` [site](https://example.com) [[Note|Alias]] $x$",
            isHeader: false,
            alignment: .center,
            isDark: true
        )
        let plain = cell.string
        XCTAssertTrue(plain.contains("Bold"))
        XCTAssertTrue(plain.contains("it"))
        XCTAssertTrue(plain.contains("code"))
        XCTAssertTrue(plain.contains("site"))
        XCTAssertTrue(plain.contains("Alias"))
        XCTAssertTrue(plain.contains("x"))
        XCTAssertFalse(plain.contains("**"))
        XCTAssertFalse(plain.contains("https://"))
        XCTAssertFalse(plain.contains("[["))

        let cols = (1...10).map { "Column_\($0)_Name" }
        let aligns = Array(repeating: MarkdownTableAlignment.left, count: 10)
        let row = (1...10).map { "Long_Value_\($0)_Content" }
        let wideTable = MarkdownParsedTable(
            range: NSRange(location: 0, length: 10),
            lineRanges: [NSRange(location: 0, length: 10)],
            headers: cols,
            alignments: aligns,
            rows: [row],
            headerContentLocation: 0
        )
        let layout = MarkdownTableLayout.measure(table: wideTable, availableWidth: 420, isDark: true)
        XCTAssertGreaterThan(layout.totalSize.width, 420)
        let view = InlineMarkdownTableView(frame: NSRect(x: 0, y: 0, width: 420, height: layout.totalSize.height))
        view.configure(table: wideTable, layout: layout, isDark: true)
        XCTAssertEqual(view.layer?.cornerRadius, 8)
        XCTAssertEqual(view.layer?.borderWidth, 1)
    }

    @MainActor
    func testTwoColumnTableUsesFullWidthWithoutEarlyWrapOnRightColumn() {
        let table = MarkdownParsedTable(
            range: NSRange(location: 0, length: 10),
            lineRanges: [NSRange(location: 0, length: 10)],
            headers: ["Component", "Description"],
            alignments: [.left, .left],
            rows: [[
                "**Cards (`.phase-card`):**",
                "This is a long description that should use the full remaining horizontal width of the table instead of wrapping early at 320 points with empty space on the right."
            ]],
            headerContentLocation: 0
        )
        let available: CGFloat = 670
        let layout = MarkdownTableLayout.measure(table: table, availableWidth: available, isDark: true)
        XCTAssertEqual(layout.columnWidths.count, 2)
        XCTAssertEqual(layout.columnWidths.reduce(0, +), available, accuracy: 0.5)
        XCTAssertGreaterThan(layout.columnWidths[1], 400, "Right column should receive all remaining space after compact left column")
        XCTAssertLessThan(layout.columnWidths[0], 270, "Compact left column should keep its natural width")
    }

    @MainActor
    func testBoldWrappingInlineCodeRendersBoldAndCodeInEditorSplitAndTableCells() throws {
        let md = "**Cards (`.phase-card`):** and **Timeline (`.tl`):** and `**not bold**`"
        let ns = md as NSString

        // Tokenize: both outer bold spans exist, inner `**not bold**` inside inline code does NOT.
        let tokens = highlighter.tokenize(md)
        XCTAssertEqual(tokens.filter { $0.kind == .bold }.count, 2)
        XCTAssertEqual(tokens.filter { $0.kind == .inlineCode }.count, 3)

        let storage = NSTextStorage(string: md)
        for mode: MarkdownEditorHighlightMode in [.livePreview, .rawSource] {
            highlighter.applyHighlighting(to: storage, cursorLocation: ns.length, isDarkAppearance: true,
                                          roundedCodeBlocks: mode == .livePreview, mode: mode)
            for needle in ["Cards", "Timeline"] {
                let font = try XCTUnwrap(storage.attribute(.font, at: ns.range(of: needle).location, effectiveRange: nil) as? NSFont)
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold), "Expected bold on \(needle) in \(mode)")
            }
            for code in [".phase-card", ".tl"] {
                let idx = ns.range(of: code).location
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold), "Expected bold mono on \(code) in \(mode)")
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.monoSpace), "Expected mono on \(code) in \(mode)")
            }
            // Inner `**not bold**` must stay non-bold inline code.
            let notBoldFont = try XCTUnwrap(storage.attribute(.font, at: ns.range(of: "not bold").location, effectiveRange: nil) as? NSFont)
            XCTAssertFalse(notBoldFont.fontDescriptor.symbolicTraits.contains(.bold))
        }

        // In livePreview with cursor away, outer `**` and inner backticks collapse cleanly.
        highlighter.applyHighlighting(to: storage, cursorLocation: ns.range(of: " and ").location + 1,
                                      isDarkAppearance: true, roundedCodeBlocks: true, mode: .livePreview)
        XCTAssertEqual((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 1)
        XCTAssertEqual((storage.attribute(.font, at: ns.range(of: "`.phase-card`").location, effectiveRange: nil) as? NSFont)?.pointSize, 1)

        // Rendered table cell keeps BOTH bold AND monospace background on `.phase-card`.
        let cell = MarkdownTableCellFormatter.attributedCell("**Cards (`.phase-card`):**", isHeader: false, alignment: .left, isDark: true)
        let cellNS = cell.string as NSString
        XCTAssertEqual(cell.string, "Cards (.phase-card):")
        let cardsFont = try XCTUnwrap(cell.attribute(.font, at: cellNS.range(of: "Cards").location, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(cardsFont.fontDescriptor.symbolicTraits.contains(.bold))
        let codeIdx = cellNS.range(of: ".phase-card").location
        let codeFont = try XCTUnwrap(cell.attribute(.font, at: codeIdx, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(codeFont.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(codeFont.fontDescriptor.symbolicTraits.contains(.monoSpace))
        XCTAssertNotNil(cell.attribute(.backgroundColor, at: codeIdx, effectiveRange: nil))
    }

    @MainActor
    func testDeadKeyMarkedTextIsNotClobberedBeforeCommitAndHighlightsAfterCommit() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let textView = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        window.contentView = textView
        let model = "`code"
        let view = MarkdownEditorView(text: .constant(model), controller: MarkdownEditorController())
        let coord = view.makeCoordinator()
        coord.textView = textView
        textView.delegate = coord
        textView.string = model
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        coord.applyHighlighting(to: textView, cursor: 5)

        // Simulate dead-key backtick (e.g. German keyboard) closing inline code.
        textView.setMarkedText("`", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let storage = try XCTUnwrap(textView.textStorage)
        XCTAssertTrue(textView.hasMarkedText())
        XCTAssertEqual(textView.markedRange(), NSRange(location: 5, length: 1))
        XCTAssertNil(storage.attribute(.markdownInlineBackground, at: 1, effectiveRange: nil))

        // Commit the dead key; highlighting should now apply cleanly and keep backticks visible.
        textView.insertText("`", replacementRange: textView.markedRange())
        XCTAssertFalse(textView.hasMarkedText())
        XCTAssertEqual(textView.string, "`code`")
        XCTAssertNotNil(storage.attribute(.markdownInlineBackground, at: 1, effectiveRange: nil))
        let closeFont = try XCTUnwrap(storage.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
        XCTAssertGreaterThan(closeFont.pointSize, 10)
    }

    @MainActor
    func testPartialRepaintDrawsFullFencedCodeBlockWithoutMidBlockCorners() throws {
        _ = NSApplication.shared
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 260))
        view.appearance = NSAppearance(named: .darkAqua)
        view.backgroundColor = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1.0)
        view.drawsBackground = true
        view.textContainerInset = NSSize(width: 28, height: 24)
        view.string = "Intro\n```swift\nlet a = 1\nlet b = 2\nlet c = 3\n```\nOutro"
        let storage = try XCTUnwrap(view.textStorage)
        highlighter.applyHighlighting(to: storage, isDarkAppearance: true, roundedCodeBlocks: true)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)

        // Repaint ONLY the middle line ("let b = 2"). Without longestEffectiveRange, the block
        // would draw a rounded corner at the top-left of "let b = 2" instead of a flat side edge.
        let midRange = (view.string as NSString).range(of: "let b = 2")
        let midGlyph = layout.glyphRange(forCharacterRange: midRange, actualCharacterRange: nil)
        let midRect = layout.lineFragmentRect(forGlyphAt: midGlyph.location, effectiveRange: nil)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        let dirtyRect = NSRect(x: 0, y: midRect.minY, width: view.bounds.width, height: midRect.height)

        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: dirtyRect))
        view.cacheDisplay(in: dirtyRect, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / dirtyRect.width
        let leftX = view.textContainerOrigin.x + 1
        let sampleColor = try XCTUnwrap(bitmap.colorAt(x: Int(leftX * scale), y: Int(1 * scale)))
        let red = try XCTUnwrap(sampleColor.usingColorSpace(.sRGB)).redComponent
        XCTAssertGreaterThan(red, 0.14, "Expected filled flat side edge in partial repaint, got \(red)")
    }

    @MainActor
    func testUnifiedSplitEditorUsesSingleScrollViewAndSharedContentHeight() throws {
        _ = NSApplication.shared
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
        scrollView.hasVerticalScroller = true
        let textView = MarkdownNSTextView()
        let webView = NonScrollingMarkdownWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let contentView = MarkdownSplitContentView(textView: textView, showsPreview: true)
        contentView.attachWebView(webView)
        scrollView.documentView = contentView

        textView.string = "Line 1\nLine 2\nLine 3"
        contentView.updateLayout()
        let expectedWidth = scrollView.contentView.bounds.width
        let expectedHeight = scrollView.contentView.bounds.height
        XCTAssertTrue(textView.enclosingScrollView === scrollView)
        XCTAssertTrue(webView.enclosingScrollView === scrollView)
        XCTAssertEqual(contentView.frame.width, expectedWidth, accuracy: 0.5)
        XCTAssertEqual(contentView.frame.height, expectedHeight, accuracy: 0.5)
        XCTAssertEqual(textView.frame.maxX + 1, webView.frame.minX, accuracy: 0.5)

        // Growing preview height expands the single shared document view.
        contentView.updatePreviewHeight(1400)
        XCTAssertEqual(contentView.frame.height, 1400, accuracy: 0.5)
        XCTAssertEqual(textView.frame.height, 1400, accuracy: 0.5)
        XCTAssertEqual(webView.frame.height, 1400, accuracy: 0.5)

        // Shrinking preview height shrinks back cleanly to viewport/editor height.
        contentView.updatePreviewHeight(200)
        XCTAssertEqual(contentView.frame.height, expectedHeight, accuracy: 0.5)
    }

    @MainActor
    func testChangingTheColumnWidthKeepsANoteAtItsTop() {
        _ = NSApplication.shared
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        let textView = MarkdownNSTextView()
        let contentView = MarkdownSplitContentView(textView: textView, showsPreview: false)
        scrollView.documentView = contentView
        textView.string = String(repeating: "A line long enough to wrap when the column narrows down.\n", count: 60)
        contentView.updateLayout()
        scrollView.contentView.scroll(to: .zero)

        // AppKit scrolls a text view on its own during some width changes, such as a note opening
        // in a narrow pane. Do it here every time so the test does not depend on window state.
        contentView.onColumnChange = { scrollView.contentView.scroll(to: NSPoint(x: 0, y: 54)) }
        scrollView.setFrameSize(NSSize(width: 380, height: 300))
        contentView.updateLayout()
        XCTAssertEqual(scrollView.contentView.bounds.minY, 0)
    }

    @MainActor
    func testIncrementalCodeEnhanceWrapsNewBlocksWithoutDoubleWrappingExisting() async throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        MarkdownCodeCopy().install(in: configuration.userContentController)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader

        try await loader.load(html: renderer.renderDocument("```swift\nlet a = 1\n```"), baseURL: nil, in: view)
        let firstCount = try await view.evaluateJavaScript("document.querySelectorAll('.code-block').length") as? Int
        XCTAssertEqual(firstCount, 1)

        // Tag the existing block so we prove it stays mounted (zero flicker) when a second block is inserted.
        _ = try await view.evaluateJavaScript("document.querySelector('.code-block').dataset.kept = 'yes';")
        _ = try await view.evaluateJavaScript("""
        const pre = document.createElement('pre');
        const code = document.createElement('code');
        code.className = 'language-python';
        code.textContent = 'print(2)';
        pre.append(code);
        document.querySelector('main').append(pre);
        """)
        _ = try await view.evaluateJavaScript("globalThis.__pppEnhanceCodeBlocks(); void 0;", in: nil, contentWorld: MarkdownCodeCopy.world)

        let kept = try await view.evaluateJavaScript("document.querySelector('.code-block').dataset.kept") as? String
        let blockCount = try await view.evaluateJavaScript("document.querySelectorAll('.code-block').length") as? Int
        let langs = try await view.evaluateJavaScript("[...document.querySelectorAll('.code-language')].map(el => el.textContent)") as? [String]
        XCTAssertEqual(kept, "yes")
        XCTAssertEqual(blockCount, 2)
        XCTAssertEqual(langs, ["swift", "python"])
    }

    @MainActor
    func testSwitchingBetweenEditAndSplitPreservesSharedTextStorage() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        let controller = MarkdownEditorController()
        let sample = "# Hello World\n\nSome paragraph text here.\n\n```swift\nlet x = 42\n```\n"

        // Mount Edit mode.
        let editor = MarkdownEditorView(text: .constant(sample), inlineTitle: "Demo", controller: controller)
        let editCoord = editor.makeCoordinator()
        let editScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        editScroll.hasVerticalScroller = true
        editScroll.drawsBackground = true
        editScroll.backgroundColor = .textBackgroundColor
        let editTV = editor.makeConfiguredTextView(coordinator: editCoord)
        editScroll.documentView = editTV
        editCoord.textView = editTV
        editCoord.observeScrollView(editScroll)
        editCoord.applyHighlighting(to: editTV, cursor: 0)
        window.contentView = editScroll
        editScroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(editTV.string, sample)

        // Mount Split mode, THEN dismantle Edit (matching SwiftUI transition order).
        let splitEditCoord = editor.makeCoordinator()
        let splitScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        splitScroll.hasVerticalScroller = true
        splitScroll.drawsBackground = true
        splitScroll.backgroundColor = .textBackgroundColor
        let splitTV = editor.makeConfiguredTextView(coordinator: splitEditCoord)
        let splitWV = NonScrollingMarkdownWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let splitContent = MarkdownSplitContentView(textView: splitTV, showsPreview: true)
        splitContent.attachWebView(splitWV)
        splitScroll.documentView = splitContent
        splitEditCoord.textView = splitTV
        splitEditCoord.observeScrollView(splitScroll)
        splitEditCoord.applyHighlighting(to: splitTV, cursor: 0)
        MarkdownEditorView.dismantleNSView(editScroll, coordinator: editCoord)

        window.contentView = splitScroll
        splitScroll.layoutSubtreeIfNeeded()
        splitContent.updateLayout()
        XCTAssertEqual(splitTV.string, sample)
        XCTAssertTrue(splitTV.textStorage === controller.documentStorage)

        // Toggle back to Edit on the SAME content view — preserves textView identity, selection, and scroll.
        splitTV.setSelectedRange(NSRange(location: 4, length: 5))
        splitContent.setShowsPreview(false)
        splitScroll.layoutSubtreeIfNeeded()
        XCTAssertTrue(splitContent.textView === splitTV)
        XCTAssertEqual(splitTV.string, sample)
        XCTAssertEqual(splitTV.selectedRange(), NSRange(location: 4, length: 5))
        XCTAssertTrue(splitWV.isHidden)
        XCTAssertEqual(splitTV.frame.midX, splitScroll.contentView.bounds.midX, accuracy: 1.0)

        // Mount Edit again, THEN dismantle Split.
        let edit2Coord = editor.makeCoordinator()
        let edit2Scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let edit2TV = editor.makeConfiguredTextView(coordinator: edit2Coord)
        edit2Scroll.documentView = edit2TV
        edit2Coord.textView = edit2TV
        edit2Coord.observeScrollView(edit2Scroll)
        edit2Coord.applyHighlighting(to: edit2TV, cursor: 0)
        splitTV.delegate = nil
        controller.detachEditor(splitTV)

        XCTAssertEqual(edit2TV.string, sample)
        XCTAssertTrue(edit2TV.textStorage === controller.documentStorage)
    }
}
