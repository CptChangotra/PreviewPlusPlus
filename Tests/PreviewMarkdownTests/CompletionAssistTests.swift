import AppKit
@testable import PreviewMarkdown
import XCTest

/// Links, `/` commands and checkboxes. `|` marks the caret.
@MainActor
final class CompletionAssistTests: XCTestCase {
    private let files = ["Analysis.md", "Linear Algebra.md", "Lecture 1.pdf", "My Lecture.md", "Collection.md", "Übung.md", "Analysis.md"]

    private func editor(_ marked: String) -> MathAssistTests.Editor { MathAssistTests.Editor(marked, files: files) }

    private func check(_ start: String, _ keys: String, _ expected: String, line: UInt = #line) {
        let editor = editor(start)
        editor.type(keys)
        XCTAssertEqual(editor.marked, expected, keys, line: line)
        XCTAssertNil(editor.suggested, keys, line: line)
        editor.coordinator.closeSuggestions()
    }

    func testLinksAreSuggestedWhileTyping() {
        let editor = editor("See |")
        editor.type("[")
        XCTAssertNil(editor.suggested)
        editor.type("[")
        XCTAssertEqual(editor.suggested, ["Analysis", "Linear Algebra", "Lecture 1.pdf", "My Lecture", "Collection", "Übung"])
        editor.type("lec")
        XCTAssertEqual(editor.suggested, ["Lecture 1.pdf", "My Lecture", "Collection"], "names that start with it come first")
        editor.type("↓")
        XCTAssertEqual(editor.marked, "See [[lec|]]", "the arrows stay in the list")
        editor.type("\n")
        XCTAssertEqual(editor.marked, "See [[My Lecture]]|")
        XCTAssertNil(editor.suggested)
        editor.type(" and [[ub")
        XCTAssertEqual(editor.suggested, ["Übung"])
        editor.type("⎋")
        XCTAssertNil(editor.suggested)
        editor.type("u")
        XCTAssertEqual(editor.suggested, ["Übung"])
        editor.type("x")
        XCTAssertNil(editor.suggested)
    }

    func testAcceptingLeavesNoBracketsBehind() {
        check("|", "[[ana\n", "[[Analysis]]|")
        check("|", "[[ana\t then", "[[Analysis]] then|")
        check("![[ana|]] x", "l\n", "![[Analysis]]| x")
        check("[[An|]", "a\n", "[[Analysis]]|")
        check("[[An|", "a\n", "[[Analysis]]|")
        check("[[A|xyz]] b", "n\n", "[[Analysis]]| b")
        check("[[A|#Limits]] b", "n\n", "[[Analysis|#Limits]] b")
        check("[[A| and [[My Lecture]]", "n\n", "[[Analysis]]| and [[My Lecture]]")
        check("|", "- [\n", "- [ ] |")
        check("|", "/todo\n", "- [ ] |")
        check("|", "/head\n", "# |")
        let editor = editor("[[A|")
        editor.view.insertText("|Name]]", replacementRange: NSRange(location: 3, length: 0))
        editor.view.setSelectedRange(NSRange(location: 3, length: 0))
        editor.type("n\n")
        XCTAssertEqual(editor.view.string, "[[Analysis|Name]]")
        XCTAssertEqual(editor.view.selectedRange().location, 10)
        XCTAssertNil(editor.suggested)
    }

    func testClickAndUndo() throws {
        let editor = editor("|")
        editor.type("[[ana")
        RunLoop.current.run(until: Date())
        editor.coordinator.completion.panel.onPick?(0)
        XCTAssertEqual(editor.marked, "[[Analysis]]|")
        try XCTUnwrap(editor.view.undoManager).undo()
        XCTAssertEqual(editor.view.string, "[[ana]]")
        XCTAssertNil(editor.suggested)
    }

    func testStaysOutOfTheWay() {
        for (start, keys) in [("```\n|\n```", "if [[ a"), ("```\n|", "[["), ("`|`", "[["), ("a|", "/b"), ("a|", " / b"), ("$x$ |", "x")] {
            let editor = editor(start)
            editor.type(keys)
            XCTAssertNil(editor.suggested, start + keys)
            editor.coordinator.closeSuggestions()
        }
        check("```\na\n```\n|", "[[ana\n", "```\na\n```\n[[Analysis]]|")
        let editor = editor("one\n|")
        editor.type("↑")
        XCTAssertEqual(editor.marked, "|one\n", "keys do what they always do without a list")
    }

    func testClosesOnlyWhenTheCaretReallyMoves() {
        let editor = editor("|")
        editor.type("[[ana")
        // What a refresh after autosave does.
        editor.coordinator.applyHighlighting(to: editor.view, cursor: 5)
        editor.view.setSelectedRange(NSRange(location: 5, length: 0))
        XCTAssertEqual(editor.suggested, ["Analysis"])
        editor.view.setSelectedRange(NSRange(location: 1, length: 0))
        XCTAssertNil(editor.suggested)
        editor.view.setSelectedRange(NSRange(location: 5, length: 0))
        editor.type("l")
        XCTAssertNotNil(editor.suggested)
        editor.window.makeFirstResponder(nil)
        XCTAssertNil(editor.suggested)
    }

    func testAfterAPauseLettersStillStayApartFromTheCommand() {
        let editor = editor("$|$")
        editor.type("\\alp\n")
        editor.view.setSelectedRange(editor.view.selectedRange())
        editor.type("x")
        XCTAssertEqual(editor.marked, #"$\alpha x|$"#)
        editor.coordinator.closeSuggestions()
    }

    func testAnOutdatedListChangesNothing() {
        let editor = editor("|")
        editor.type("[[ana")
        editor.view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 7), with: "other te")
        editor.view.setSelectedRange(NSRange(location: 5, length: 0))
        editor.coordinator.completion.panel.onPick?(0)
        XCTAssertEqual(editor.view.string, "other te")
    }

    func testVim() throws {
        let editor = editor("|")
        editor.view.setVim(true)
        let vim = try XCTUnwrap(editor.view.vim)
        vim.press("i")
        editor.type("[[ana")
        XCTAssertEqual(editor.suggested, ["Analysis"])
        vim.escape()
        XCTAssertNil(editor.suggested)
        vim.press("x")
        XCTAssertNil(editor.suggested, "commands don't open it")
    }

    func testFindingNamesInALargeWorkspace() {
        let names = (0..<20_000).map { "Note number \($0).md" }
        let start = Date()
        let match = MarkdownAutocompleteEngine().completions(in: "[[1999", cursorUTF16Offset: 6, workspaceFileNames: names)
        print("timing: names", Date().timeIntervalSince(start))
        XCTAssertEqual(match?.items.first?.title, "Note number 1999")
    }
}
