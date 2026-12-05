@testable import PreviewMarkdown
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
        XCTAssertTrue(html.contains("<h1>Lecture Notes</h1>"))
        XCTAssertTrue(html.contains("<li class=\"task-item\"><input type=\"checkbox\" disabled>Read chapter 4</li>"))
        XCTAssertTrue(html.contains("<strong>exercise</strong>"))
        XCTAssertTrue(html.contains("<code>code</code>"))
        XCTAssertTrue(html.contains("<span class=\"wikilink\">Syllabus</span>"))
        XCTAssertTrue(html.contains("<table><thead><tr><th>Topic</th><th>Status</th></tr></thead>"))
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift\">let x = 42</code></pre>"))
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
}
