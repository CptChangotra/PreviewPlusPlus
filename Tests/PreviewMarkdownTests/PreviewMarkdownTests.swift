import AppKit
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
            XCTAssertNotNil(attribute(.backgroundColor, "focus"))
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
        let top = view.textContainerOrigin.y + layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        let left = view.textContainerOrigin.x - 3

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
        XCTAssertEqual(inlineBG.alphaComponent, 0.065, accuracy: 0.001)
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
    func testBlockquotesAreFilledAndSaturatedInEditorAndHTMLPreview() throws {
        let md = "> Important note"
        let storage = NSTextStorage(string: md)
        highlighter.applyHighlighting(to: storage, isDarkAppearance: true, roundedCodeBlocks: true)
        XCTAssertNotNil(storage.attribute(.markdownBlockquote, at: 2, effectiveRange: nil))
        let darkFG = try XCTUnwrap(storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)
        XCTAssertEqual(darkFG, .labelColor)

        let darkBar = try XCTUnwrap(MarkdownSyntaxHighlighter.blockquoteAccentBar(isDarkAppearance: true).usingColorSpace(.sRGB))
        let lightBar = try XCTUnwrap(MarkdownSyntaxHighlighter.blockquoteAccentBar(isDarkAppearance: false).usingColorSpace(.sRGB))
        XCTAssertGreaterThan(darkBar.saturationComponent, 0.5)
        XCTAssertGreaterThan(lightBar.saturationComponent, 0.5)
        XCTAssertGreaterThan(MarkdownSyntaxHighlighter.blockquoteBackground(isDarkAppearance: true).alphaComponent, 0.12)
        XCTAssertGreaterThan(MarkdownSyntaxHighlighter.blockquoteBackground(isDarkAppearance: false).alphaComponent, 0.08)

        let html = MarkdownHTMLRenderer().renderDocument(md)
        XCTAssertTrue(html.contains("--quote-bg:"))
        XCTAssertTrue(html.contains("background: var(--quote-bg);"))
        XCTAssertTrue(html.contains("color: var(--text);"))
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
    func testInlineCodeDelimitersStayVisibleAndMutedWhenCursorMovesAway() throws {
        for source in ["Use `code` here", "Use ``code`` here"] {
            let ns = source as NSString
            let markerLen = source.contains("``") ? 2 : 1
            let storage = NSTextStorage(string: source)
            highlighter.applyHighlighting(to: storage, cursorLocation: ns.length, isDarkAppearance: true, roundedCodeBlocks: true)

            let openRange = ns.range(of: String(repeating: "`", count: markerLen))
            let closeRange = ns.range(of: String(repeating: "`", count: markerLen), options: .backwards)
            for idx in [openRange.location, openRange.upperBound - 1, closeRange.location, closeRange.upperBound - 1] {
                let font = try XCTUnwrap(storage.attribute(.font, at: idx, effectiveRange: nil) as? NSFont)
                let color = try XCTUnwrap(storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? NSColor)
                XCTAssertGreaterThan(font.pointSize, 10, "Backtick delimiter must not collapse for \(source)")
                XCTAssertGreaterThan(color.alphaComponent, 0.4, "Backtick delimiter must stay visible for \(source)")
                XCTAssertLessThan(color.alphaComponent, 0.8, "Backtick delimiter should be softly muted for \(source)")
            }
            XCTAssertNotNil(storage.attribute(.markdownInlineBackground, at: ns.range(of: "code").location, effectiveRange: nil))
        }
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
        let leftX = view.textContainerOrigin.x - 2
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
        let contentView = MarkdownSplitContentView(textView: textView, webView: webView)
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
        let splitContent = MarkdownSplitContentView(textView: splitTV, webView: splitWV)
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
