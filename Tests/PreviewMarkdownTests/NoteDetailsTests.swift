import AppKit
import PreviewCore
@testable import PreviewMarkdown
import XCTest

final class NoteDetailsTests: XCTestCase {
    private func format(_ text: String) -> String { MarkdownAutocompleteEngine().formatDocument(text) }

    func testAutoFormatLeavesFormulasAlone() {
        for formula in ["$$\na\n+ b\n\n\n#c\n$$", "So $$\na\n+ b\n$$ holds", "$$ a\n+ b $$"] {
            XCTAssertEqual(format(formula + "\n\n+ item\n"), formula + "\n\n- item\n")
        }
        XCTAssertEqual(format("`echo $$`\n\n+ item\n\n`$$`\n"), "`echo $$`\n\n- item\n\n`$$`\n")
        XCTAssertEqual(format("Costs $$ more\n+ item\n"), "Costs $$ more\n- item\n")
        XCTAssertEqual(format(#"\$$ a"# + "\n+ item\n" + #"\$$"#), #"\$$ a"# + "\n- item\n" + #"\$$"# + "\n")
    }

    func testAutoFormatLeavesCodeAlone() {
        for code in ["````\n```\n+ x\n\n\n#y\n```\n````", "~~~\n```\n+ x\n~~~", "```x``` is code\n\n    + code\n    #y"] {
            XCTAssertEqual(format(code + "\n\n+ item\n"), code + "\n\n- item\n")
        }
        XCTAssertEqual(format("+ a\n    + nested\n"), "- a\n    - nested\n")
        XCTAssertEqual(format("a\n    \n\nb\n"), "a\n\nb\n")
        XCTAssertEqual(format("é😀\r\n```\r\n+ x\r\n```\r\n+ item"), "é😀\n```\n+ x\n```\n- item\n")
    }

    func testAutoFormatKnowsTagsFromHeadings() {
        for tags in ["#thesis", "#thesis due on Monday", "#Thesis #Draft", "#uni/algo #todo"] {
            XCTAssertEqual(format(tags), tags + "\n")
        }
        XCTAssertEqual(format("#Title"), "# Title\n")
        XCTAssertEqual(format("#DP Summary"), "# DP Summary\n")
        XCTAssertEqual(format("##part two"), "## part two\n")
    }

    func testLinkToAHeadingInsideAnother() throws {
        let note = "# One\n\n## Exercises\n\nfirst\n\n# Two\n\n## Notes\n\n### Exercises\n\nsecond\n\n# C#\n\nsharp\n"
        func text(_ anchor: String) -> String? {
            MarkdownExcerpt.range(of: anchor, in: note).map { (note as NSString).substring(with: $0) }
        }
        XCTAssertEqual(text("Two#Exercises")?.contains("second"), true)
        XCTAssertEqual(text("two#notes#exercises")?.contains("second"), true)
        XCTAssertEqual(text("One#Exercises")?.contains("first"), true)
        XCTAssertEqual(text("Exercises")?.contains("first"), true)
        XCTAssertEqual(text("exercises-1")?.contains("second"), true)
        XCTAssertEqual(text("Gone#Exercises")?.contains("first"), true, "the closest there is")
        XCTAssertEqual(text("C#")?.contains("sharp"), true)
        XCTAssertNil(text("Two#Gone"))
    }

    func testDayWithItsEnding() throws {
        let english = Locale(identifier: "en_US")
        func day(_ number: Int, _ format: String, _ locale: Locale? = nil) throws -> String {
            let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: number, hour: 12)))
            return MarkdownTemplate.string(from: date, format: format, locale: locale ?? english)
        }
        XCTAssertEqual(try [1, 2, 3, 11, 22].map { try day($0, "Do") }, ["1st", "2nd", "3rd", "11th", "22nd"])
        XCTAssertEqual(try day(1, "MMMM Do, YYYY"), "January 1st, 2027")
        XCTAssertEqual(try day(1, "Do MMMM", Locale(identifier: "de_DE")), "1. Januar")
        XCTAssertEqual(try day(1, "D DD [Do]"), "1 01 Do")
    }

    func testCodeWithinALineDoesNotJoinSlides() {
        XCTAssertEqual(MarkdownSlides.split("```x``` first\n\n---\n\nsecond\n\n---\n\nthird").count, 3)
        XCTAssertEqual(MarkdownSlides.split("```swift\na\n\n---\n\nb\n```\n\n---\n\nsecond").count, 2)
        XCTAssertEqual(MarkdownSlides.split("~~~ `x`\na\n\n---\n\nb\n~~~\n\n---\n\nsecond").count, 2)
    }

    @MainActor
    private func editing(_ text: String, _ selection: NSRange, _ change: (MarkdownEditorController) -> Void) -> (text: String, selected: String) {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.isRichText = false
        view.allowsUndo = true
        view.string = text
        view.setSelectedRange(selection)
        let controller = MarkdownEditorController()
        controller.textView = view
        change(controller)
        return (view.string, (view.string as NSString).substring(with: view.selectedRange()))
    }

    @MainActor
    func testBoldAndItalicGoTogetherAndComeOff() {
        let word = NSRange(location: 2, length: 4)
        XCTAssertEqual(editing("a word b", word) { $0.toggleBold() }.text, "a **word** b")
        XCTAssertEqual(editing("a word b", word) { $0.toggleBold(); $0.toggleBold() }.text, "a word b")
        XCTAssertEqual(editing("**word**", word) { $0.toggleBold() }.text, "word")
        XCTAssertEqual(editing("**word**", word) { $0.toggleBold() }.selected, "word")
        XCTAssertEqual(editing("**word**", word) { $0.applyArmedFormat(.italic) }.text, "***word***")
        XCTAssertEqual(editing("**word**", NSRange(location: 0, length: 8)) { $0.applyArmedFormat(.italic) }.text, "***word***")
        XCTAssertEqual(editing("***word***", NSRange(location: 3, length: 4)) { $0.applyArmedFormat(.italic) }.text, "**word**")
        XCTAssertEqual(editing("*word*", NSRange(location: 1, length: 4)) { $0.toggleBold() }.text, "***word***")
        XCTAssertEqual(editing("a word b", NSRange(location: 1, length: 6)) { $0.toggleBold() }.text, "a **word** b")
        XCTAssertEqual(editing("a", NSRange(location: 1, length: 0)) { $0.toggleBold() }.text, "a****")
        XCTAssertEqual(editing("a", NSRange(location: 1, length: 0)) { $0.toggleBold(); $0.toggleBold() }.text, "a")
        XCTAssertEqual(editing("`x`", NSRange(location: 1, length: 1)) { $0.applyArmedFormat(.inlineCode) }.text, "x")
    }

    @MainActor
    func testMakingALineATask() {
        for (text, expected) in [("a", "- [ ] a"), ("  a", "  - [ ] a"), ("- a", "- [ ] a"), ("  * a", "  * [ ] a"), ("- [x] a", "- [x] a"), ("", "- [ ] ")] {
            XCTAssertEqual(editing(text, NSRange(location: text.utf16.count, length: 0)) { $0.makeCurrentLineTask() }.text, expected)
        }
    }

    func testEmphasisIsFoundHoweverALineIsIndented() {
        for text in [
            "- a\n\tb **c** d", "- a\n b **c** d", "- a\n      b **c** d", "1. a\n   b\n  c **c** d", "a\n   b **c** d",
            "> a\n>b **c** d", "> - a\n> b **c** d", "> > a\n> b **c** d", "- [ ] é\n\t😀 **c** d", "- a\n  b **c** d", "[^1]: **c**"
        ] {
            let bold = MarkdownSyntaxHighlighter().tokenize(text).filter { $0.kind == .bold }.map { (text as NSString).substring(with: $0.range) }
            XCTAssertEqual(bold, ["**c**"], text)
        }
    }

    func testAShortFootnoteKeepsItsFormattingWhenTranslated() throws {
        let translation = MarkdownTranslation("[^1]: **Ibid.**")
        XCTAssertEqual(translation.replacement(for: 0, runs: try XCTUnwrap(translation.segments.first).runs), "**Ibid.**")
    }

    func testHeadingsHaveTheSameNameInTheOutlineAndTheReadingView() {
        for text in ["Title\n===\n\n# Title", "a\nb\n---", "## Results ^abc", "## Plan %%x%%", "## 🎉\n\n## 🎉", "# C++ `code` ##", "x\n\n---\ny"] {
            let shown = MarkdownHTMLRenderer().renderBodyHTML(text).matches(of: /<h[1-6] id="([^"]*)"/).map { String($0.1) }
            XCTAssertEqual(shown, WorkspaceLinkParser.parse(markdown: text).headings.map(\.slug), text)
        }
    }

    func testFormattingIsFoundAfterALineThatEndsWithABackslash() {
        for text in ["a\\\nb\n**c**", "a\\\nb\\\nd\n**c** *e*", "- a\\\n  b\n  **c**", "> a\\\n> b\n> **c**", "a\\\\\nb\n**c**", "a\\\r\nb\r\n**c**"] {
            let bold = MarkdownSyntaxHighlighter().tokenize(text).filter { $0.kind == .bold }.map { (text as NSString).substring(with: $0.range) }
            XCTAssertEqual(bold, ["**c**"], text)
        }
    }

    func testOnlyCommentsAndStringsLookLikeThemInCode() {
        func marked(_ code: String, _ language: String) -> [String] {
            CodeSyntaxHighlighter.tokenize(code, language: language).filter { [.comment, .string].contains($0.kind) }
                .map { (code as NSString).substring(with: $0.range) }
        }
        for (code, language) in [
            ("i--; --x;", "c"), ("a // b", "python"), ("git log --oneline", "bash"), ("echo ${#x} $#", "bash"), ("cp /a/* /b/*/c", "bash"),
            (":root { --main: #fff; background: url(http://a.b/c) }", "css"), ("url: http://x.org/#a", "yaml"),
            ("fn f<'a>(x: &'a str) -> &'a str {}", "rust"), ("<p>don't and it's</p>", "html"), ("don't and it's", "")
        ] { XCTAssertEqual(marked(code, language), [], code) }
        XCTAssertEqual(marked("x = 'a' # c", "python"), ["'a'", "# c"])
        XCTAssertEqual(marked("a { } /* c */", "css"), ["/* c */"])
        XCTAssertEqual(marked("u = \"http://x\" // c", "ts"), ["\"http://x\"", "// c"])
        XCTAssertEqual(marked("x = 1 -- c", "lua"), ["-- c"])
        XCTAssertEqual(marked("<p class=\"a\"><!-- c -->", "html"), ["\"a\"", "<!-- c -->"])
    }

    func testSlidesStartAtUnderlinedHeadingsAndKeepWholeFootnotes() {
        XCTAssertEqual(MarkdownSlides.split("One\n===\na\n\nTwo\n---\nb\n\n# Three\nc").count, 3)
        XCTAssertEqual(MarkdownSlides.split("a[^1]\n\n---\n\nb\n\n[^1]: first\n    second"), ["a[^1]\n\n[^1]: first\n    second", "b"])
    }
}
