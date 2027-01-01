import Foundation
import PreviewCore
@testable import PreviewMarkdown
import XCTest

final class ReadingViewDetailsTests: XCTestCase {
    private func check(_ markdown: String, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(MarkdownHTMLRenderer().renderBodyHTML(markdown), expected, line: line)
    }

    private func inline(_ tex: String) -> String { #"<span class="math-inline" data-preview-tex>\(\displaystyle "# + tex + #"\)</span>"# }
    private func display(_ tex: String) -> String { #"<div class="math-display" data-preview-tex>\["# + tex + #"\]</div>"# }

    func testTextWithAColonAfterBracketsStays() {
        check("[[Concept]]: what it is", #"<p><a class="wikilink" href="previewpp-note:Concept">Concept</a>: what it is</p>"#)
        check("[Note]: this is important", "<p>[Note]: this is important</p>")
        check("[see](u.md) and [a]: b", #"<p><a href="u.md">see</a> and [a]: b</p>"#)
        check("[a]: <b c.md> \"Title\"\n\n[x][a] [A] `[a]`", #"<p><a href="b c.md">x</a> <a href="b c.md">A</a> <code>[a]</code></p>"#)
    }

    func testTextAfterAFormulaStays() {
        check("$$E=mc^2$$.\n\nRest", display(#"E=mc^2\text{.}"#) + "\n<p>Rest</p>")
        check("$$\na\n$$ where\n\nRest", display("a") + "\n<p>where</p>\n<p>Rest</p>")
        check("$$a$$ and $$b$$", "<p>\(inline("a")) and \(inline("b"))</p>")
        check("so $$a$$ holds", "<p>so \(inline("a")) holds</p>")
        check("$$\na\n$$", display("a"))
        check("$$$$", "<pre>$$$$</pre>")
        check("$5-$10", "<p>$5-$10</p>")
    }

    func testListItemsKeepWhatBelongsToThem() {
        check("- a\n  b\n- c", "<ul><li>a<br>\nb</li><li>c</li></ul>")
        check("- a\n\n    - b\n\n- c", "<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul>")
        check("1. a\n\n   para\n\n2. b", "<ol><li>a<p>para</p></li><li>b</li></ol>")
        check("1. a\n\n   ```\n   x\n     y\n\n   z\n   ```\n2. b", "<ol><li>a<pre><code>x\n  y\n\nz</code></pre></li><li>b</li></ol>")
        check("- a\n  > b\n- ```\n  c\n  ```\n- d", "<ul><li>a<blockquote><p>b</p></blockquote></li><li><pre><code>c</code></pre></li><li>d</li></ul>")
        check("- a\n\ntext\n\n- b", "<ul><li>a</li></ul>\n<p>text</p>\n<ul><li>b</li></ul>")
        check("- a\n\n      code", "<ul><li>a<pre><code>code</code></pre></li></ul>")
        check("- a\n- - -\n- b", "<ul><li>a</li></ul>\n<hr>\n<ul><li>b</li></ul>")
        check("- [ ] a\n  b", #"<ul><li class="task-item"><input type="checkbox" disabled>a<br>"# + "\nb</li></ul>")
    }

    func testFormattingGoesOnInTheNextLine() throws {
        check("**a\nb** `c\nd`", "<p><strong>a<br>\nb</strong> <code>c\nd</code></p>")
        check("_a_\nb  \nc\\\nd", "<p><em>a</em><br>\nb<br>\nc<br>\nd</p>")
        let suite = "ReadingViewDetailsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "markdown.strictBreaks")
        var context = MarkdownHTMLRenderContext()
        context.style = MarkdownStyle(defaults: defaults)
        let strict = MarkdownHTMLRenderer(context: context)
        XCTAssertEqual(strict.renderBodyHTML("_a_\n**b\nc**  \nd\\\ne"), "<p><em>a</em> <strong>b c</strong><br>\nd<br>\ne</p>")
    }

    func testLinks() {
        check(#"[a](https://x.org "Title") [b](<my file.md>)"#, #"<p><a href="https://x.org">a</a> <a href="my file.md">b</a></p>"#)
        check("(https://x.org/a_b_c?d=1&e=2).", #"<p>(<a href="https://x.org/a_b_c?d=1&amp;e=2">https://x.org/a_b_c?d=1&amp;e=2</a>).</p>"#)
        check("**https://x.org/A_(b)**", #"<p><strong><a href="https://x.org/A_(b)">https://x.org/A_(b)</a></strong></p>"#)
        check("`https://x.org` [https://x.org](https://x.org) https://", #"<p><code>https://x.org</code> <a href="https://x.org">https://x.org</a> https://</p>"#)
        check(#"<a href="https://x.org">https://x.org</a>"#, #"<p><a href="https://x.org">https://x.org</a></p>"#)
    }

    func testHighlightsHeadingsAndFootnotes() {
        check("==x = 5== a == b && c == d", "<p><mark>x = 5</mark> a == b &amp;&amp; c == d</p>")
        check("## Title ##\n# C#", "<h2 id=\"title\">Title</h2>\n<h1 id=\"c\">C#</h1>")
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: "## Title ##\n# C#").headings.map(\.title), ["Title", "C#"])
        let html = MarkdownHTMLRenderer().renderBodyHTML("a[^1]\n\n[^1]: One\n    two\n\n    three\n\nb")
        XCTAssertTrue(html.contains("One<br>\ntwo<br>\nthree <a"), html)
        XCTAssertTrue(html.contains("<p>b</p>"), html)
        XCTAssertFalse(html.contains("<pre>"), html)
    }

    func testReturnGoesOnWithLists() {
        func press(_ text: String, at location: Int? = nil, selecting length: Int = 0, inCode: Bool = false) -> String? {
            let at = location ?? text.utf16.count
            return MarkdownAutocompleteEngine().continuationForNewline(in: text, cursorUTF16Offset: at, selectionLength: length, inCode: inCode)
                .map { (text as NSString).replacingCharacters(in: $0.replaceRange, with: $0.insertText) }
        }
        XCTAssertEqual(press("+ [ ] a"), "+ [ ] a\n+ [ ] ")
        XCTAssertEqual(press("  * [X] a"), "  * [X] a\n  * [ ] ")
        XCTAssertEqual(press("1. [x] a"), "1. [x] a\n2. [ ] ")
        XCTAssertEqual(press("9) a"), "9) a\n10) ")
        XCTAssertEqual(press("- a\n- "), "- a\n")
        XCTAssertEqual(press("> "), "")
        XCTAssertEqual(press("- hello", at: 2), "- \n- hello", "text after the cursor stays in the list")
        XCTAssertEqual(press("- hello you", at: 3, selecting: 4), "- h\n-  you", "the selection goes")
        XCTAssertEqual(press("- a\n- b", at: 2, selecting: 5), "- \n- ")
        XCTAssertEqual(press("  - a", inCode: true), "  - a\n  ")
        XCTAssertNil(press("- a", inCode: true))
        XCTAssertNil(press("a"))
    }

    func testCharacterCodesShowTheirCharacter() {
        let renderer = MarkdownHTMLRenderer()
        XCTAssertEqual(renderer.renderBodyHTML("&copy; 2026 a &amp; b"), "<p>&copy; 2026 a &amp; b</p>")
        XCTAssertEqual(renderer.renderBodyHTML("AT&T"), "<p>AT&amp;T</p>")
    }

    func testATableMayComeRightUnderText() {
        let table = "| a | b |\n|---|---|\n| 1 | 2 |"
        for text in ["text\n" + table, "- item\n" + table.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n")] {
            let html = MarkdownHTMLRenderer().renderBodyHTML(text)
            XCTAssertTrue(html.contains("<th>a</th>") && html.contains("<td>2</td>"), html)
        }
        XCTAssertFalse(MarkdownHTMLRenderer().renderBodyHTML("a\nb | c\nd | e").contains("<table"))
        XCTAssertTrue(MarkdownHTMLRenderer().renderBodyHTML("a | b\n---").contains("<h2"))
    }
}
