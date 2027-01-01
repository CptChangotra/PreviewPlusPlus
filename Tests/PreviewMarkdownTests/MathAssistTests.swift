import AppKit
import SwiftUI
@testable import PreviewMarkdown
import XCTest

/// Types into a real editor. `|` marks the caret.
@MainActor
final class MathAssistTests: XCTestCase {
    @MainActor
    final class Editor {
        let view: MarkdownNSTextView, window: NSWindow, coordinator: MarkdownEditorView.Coordinator
        var math: MathAssist { coordinator.math }

        init(_ marked: String, mode: MarkdownEditorHighlightMode = .livePreview, size: NSSize = NSSize(width: 700, height: 500), files: [String] = []) {
            _ = NSApplication.shared
            let caret = (marked as NSString).range(of: "|").location
            let text = marked.replacingOccurrences(of: "|", with: "")
            let editor = MarkdownEditorView(text: .constant(text), workspaceFileNames: files, controller: MarkdownEditorController(), highlightMode: mode)
            coordinator = editor.makeCoordinator()
            view = editor.makeConfiguredTextView(coordinator: coordinator)
            coordinator.textView = view
            view.frame = NSRect(origin: .zero, size: size)
            window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.makeFirstResponder(view)
            view.setVim(false) // Other tests leave this setting behind.
            coordinator.math.isFocused = { _ in true }
            coordinator.completion.panel.alphaValue = 0
            coordinator.math.panel.alphaValue = 0 // Tests don't flash windows at whoever is using the Mac.
            view.setSelectedRange(NSRange(location: caret, length: 0))
            coordinator.applyHighlighting(to: view, cursor: caret)
        }

        func type(_ text: String) {
            for character in text {
                switch character {
                case "\t": view.doCommand(by: #selector(NSResponder.insertTab(_:)))
                case "\n": view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                case "⇤": view.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
                case "↓": view.doCommand(by: #selector(NSResponder.moveDown(_:)))
                case "↑": view.doCommand(by: #selector(NSResponder.moveUp(_:)))
                case "⎋": view.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                case "⌫": view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
                default: view.insertText(String(character), replacementRange: view.selectedRange())
                }
            }
        }

        var marked: String {
            (view.string as NSString).replacingCharacters(in: NSRange(location: view.selectedRange().location, length: 0), with: "|")
        }
        /// The list for links, `/` commands and checkboxes.
        var suggested: [String]? { coordinator.completion.isListOpen ? coordinator.completion.panel.rows.map(\.title) : nil }
        var listed: [String] { math.isListOpen ? math.matches.map(\.command.title) : [] }

        func waitUntil(_ seconds: Double = 8, _ condition: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !condition() {
                if Date() > end { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }
    }

    private func check(_ start: String, _ keys: String, _ expected: String, line: UInt = #line) {
        let editor = Editor(start)
        editor.type(keys)
        XCTAssertEqual(editor.marked, expected, keys, line: line)
        editor.math.close()
    }

    func testTheExampleFromTheSpec() async {
        let editor = Editor("|")
        editor.type("$\\fr")
        XCTAssertEqual(editor.marked, #"$\fr|$"#)
        XCTAssertEqual(editor.listed.first, #"\frac{▢}{▢}"#)
        editor.type("\n")
        XCTAssertEqual(editor.marked, #"$\frac{|}{}$"#)
        XCTAssertFalse(editor.math.isListOpen)
        editor.type("\\sq\n")
        XCTAssertEqual(editor.marked, #"$\frac{\sqrt{|}}{}$"#)
        editor.type("x\t")
        XCTAssertEqual(editor.marked, #"$\frac{\sqrt{x}}{|}$"#)
        XCTAssertFalse(editor.math.panel.isShowingMessage)
        editor.type("2")
        let isReady = await editor.waitUntil { editor.math.panel.isShowingMessage }
        XCTAssertTrue(isReady, "ready without another key")
        XCTAssertNotNil(editor.math.panel.shownImage)
        XCTAssertEqual(editor.marked, #"$\frac{\sqrt{x}}{2|}$"#, "nothing moves")
        let first = editor.math.wanted
        editor.type("y")
        let isUpdated = await editor.waitUntil { editor.math.wanted != first && editor.math.wanted.map { editor.coordinator.liveRenderer.value(for: $0) != nil } == true }
        XCTAssertTrue(isUpdated, "the picture follows")
        // Once the caret has left, the note shows the same picture.
        editor.type("\t")
        XCTAssertEqual(editor.marked, #"$\frac{\sqrt{x}}{2y}|$"#)
        editor.type("\t then")
        XCTAssertEqual(editor.marked, #"$\frac{\sqrt{x}}{2y}$ then|"#)
        XCTAssertFalse(editor.math.panel.isVisible)
        XCTAssertNotNil(editor.view.textStorage?.attribute(.markdownRendered, at: 0, effectiveRange: nil))
    }

    func testLivePreviewDrawsMermaidDiagrams() async {
        let good = "```mermaid\nstateDiagram-v2\n    direction LR\n    [*] --> p\n    p --> r : 0\n    r --> [*]\n```"
        let bad = "```mermaid\nnot a diagram\n```"
        let editor = Editor("|\n\n" + good + "\n\n" + bad + "\n\n```swift\nlet a = 1\n```")
        let text = editor.view.string as NSString
        let start = text.range(of: good).location
        let isDrawn = await editor.waitUntil {
            editor.view.textStorage?.attribute(.markdownRendered, at: start, effectiveRange: nil) is NSImage
        }
        XCTAssertTrue(isDrawn)
        let broken = text.range(of: bad).location
        let isMarked = await editor.waitUntil {
            editor.view.textStorage?.attribute(.toolTip, at: broken, effectiveRange: nil) as? String == "Invalid Mermaid diagram"
        }
        XCTAssertTrue(isMarked, "a broken diagram keeps its source and says why")
        XCTAssertNil(editor.view.textStorage?.attribute(.markdownRendered, at: text.range(of: "```swift").location, effectiveRange: nil))
        XCTAssertEqual(editor.view.string, text as String)
    }

    func testPlainWordsAndEnglish() {
        check("$x |$", "/belongs to\n", #"$x \in|$"#)
        check("$x |$", "\\belongs to\n", #"$x \in|$"#)
        check("$|$", "frac\n", #"$\frac{|}{}$"#)
        check("$2|$", "pi\n", #"$2\pi|$"#)
        check("$a |$", "/multiply\n b", #"$a \times b|$"#)
        check("$a |$", "/multiply↓\n b", #"$a \cdot b|$"#)
        check("$|$", "\\abs\nx", #"$\left\lvert x| \right\rvert$"#)
        check("$$|$$", "\\begin{pm\na\tb\tc\td", #"$$\begin{pmatrix} a & b \\ c & d| \end{pmatrix}$$"#)
        let editor = Editor("$a |$")
        editor.type("/multiply")
        XCTAssertEqual(Array(editor.listed.prefix(3)), [#"\times"#, #"\cdot"#, #"\ast"#])
        XCTAssertNil(editor.suggested, "the slash commands for notes stay out of math")
        editor.math.close()
    }

    func testListStaysOutOfTheWay() {
        for (start, keys) in [("|", "/frac"), ("|", "frac"), ("`$x|$`", "\\fr"), ("```\n$|$\n```", "\\fr"), ("$5 and | $10", "in"), ("$|$", "x"), ("$|$", "dx"),
                              ("$|$", "x+1"), ("$a|$", "/b"), ("$\\alpha|$", " x"), ("$x \\in|$", " S"), ("$\\text{|}$", "pi"), ("[a](x$|$)", "\\fr")] {
            let editor = Editor(start)
            editor.type(keys)
            XCTAssertEqual(editor.listed, [], start + keys)
            editor.math.close()
        }
        let note = Editor("|")
        note.type("/to")
        XCTAssertEqual(note.suggested?.first, "Checklist")
        note.type("⌫⌫⌫[[")
        XCTAssertFalse(note.math.isListOpen)
    }

    func testKeysWithTheListOpen() {
        let editor = Editor("$|$")
        editor.type("\\al")
        XCTAssertGreaterThan(editor.listed.count, 1)
        editor.type("↓↓↑")
        XCTAssertEqual(editor.math.panel.selection, 1)
        XCTAssertEqual(editor.marked, #"$\al|$"#, "the arrows don't move the caret")
        editor.type("⎋")
        XCTAssertEqual(editor.listed, [])
        XCTAssertEqual(editor.marked, #"$\al|$"#)
        editor.type("p")
        XCTAssertEqual(editor.listed.first, #"\alpha"#)
        editor.type("⌫⌫⌫")
        XCTAssertGreaterThan(editor.listed.count, 600, "a lone backslash lists everything")
        editor.type("⌫")
        XCTAssertEqual(editor.listed, [])
        editor.type("\\alph")
        editor.view.setSelectedRange(NSRange(location: 1, length: 0))
        XCTAssertEqual(editor.listed, [], "moving away closes it")
        editor.view.setSelectedRange(NSRange(location: 6, length: 0))
        editor.type("a")
        XCTAssertEqual(editor.listed, [], "nothing left to complete")
        editor.type("⌫")
        editor.math.panel.onPick?(0)
        XCTAssertEqual(editor.marked, #"$\alpha|$"#, "a click accepts")
        editor.type("\\be")
        editor.window.makeFirstResponder(nil)
        XCTAssertEqual(editor.listed, [], "so does leaving the note")
    }

    func testTabInsideAPlaceholder() {
        check(#"$\frac{|}{}$"#, "ab\t", #"$\frac{ab}{|}$"#)
        check(#"$\frac{|}{}$"#, "pi\t", #"$\frac{pi}{|}$"#)
        check(#"$\frac{|}{}$"#, "pi\n\t", #"$\frac{\pi}{|}$"#)
        check(#"$\frac{|}{}$"#, "pi↓↑\t", #"$\frac{\pi|}{}$"#)
        check(#"$\frac{|}{}$"#, "\\pi\t", #"$\frac{\pi}{|}$"#)
        check(#"$\frac{|}{}$"#, "\\sq\t", #"$\frac{\sqrt{|}}{}$"#)
        check(#"$|$"#, "pi\t", #"$\pi|$"#)
        check(#"$\frac{\sqrt{x}}{|}$"#, "⇤", #"$\frac{\sqrt{x|}}{}$"#)
        check(#"$\frac{a}{b|}$"#, "\t + c", #"$\frac{a}{b} + c|$"#)
        // Lists still indent, also when an equation without placeholders is on the line.
        check("- item|", "\t", "  - item|")
        check("- $x|$", "\t", "  - $x|$")
        check(#"- $\frac{|}{}$"#, "a\t", #"- $\frac{a}{|}$"#)
        check("- item|", "\n", "- item\n- |")
    }

    func testSpacesAndBraces() {
        check("$|$", "\\alp\nx", #"$\alpha x|$"#)
        check("$|$", "\\alp\n2", #"$\alpha2|$"#)
        check("$|$", "\\alp\n+x", #"$\alpha+x|$"#)
        check("$|x$", "\\alp\n", #"$\alpha |x$"#)
        check("$|$", "\\alpha", #"$\alpha|$"#)
        check(#"$\frac{a|}{}$"#, "}", #"$\frac{a}|{}$"#)
        check(#"$\sqrt{x_{1|}$"#, "}", #"$\sqrt{x_{1}|}$"#)
        check("a {b|} c", "}", "a {b}|} c")
    }

    func testTypingTheClosingDollar() throws {
        check("|", "$x$ then", "$x$ then|")
        check("|", "$x+1$ and $y$", "$x+1$ and $y$|")
        check("|", "$$x$$ then", "$$x$$ then|")
        check("$$\nx\n|$$", "$$", "$$\nx\n$$|")
        check("|", "\\$5", "\\$5|")
        check("$x|$", "\\$", #"$x\$|$"#)
        check("$x|$", "\\$$", #"$x\$$|"#)
        check(#"$\frac{a}{b|}$"#, "\t$.", #"$\frac{a}{b}$.|"#)
        check("$\\alp|$", "$", #"$\alp$|"#)
        // Still opens a pair everywhere else.
        check("|", "$", "$|$")
        check("|", "$$", "$$|$$")
        check("a |$x$", "$", "a $|$$x$")
        check("$x$ |$y$", "$", "$x$ $|$$y$")
        check("$5 and |$10", "$", "$5 and $|$$10")
        check(#"a\\|"#, "$", #"a\\$|$"#)

        let editor = Editor("|")
        editor.type("$\\al")
        XCTAssertTrue(editor.math.isListOpen)
        editor.type("$")
        XCTAssertFalse(editor.math.isListOpen, "the equation is over")

        // Vim repeats the equation as it was typed.
        let vimEditor = Editor("|\ntwo")
        vimEditor.view.setVim(true)
        let vim = try XCTUnwrap(vimEditor.view.vim)
        vim.press("i")
        vimEditor.type("$x$")
        vim.escape()
        vimEditor.view.setSelectedRange(NSRange(location: 4, length: 0))
        vim.press(".")
        XCTAssertEqual(vimEditor.view.string, "$x$\n$x$two")
    }

    func testTypingClosingBracketsAndStars() throws {
        for typed in ["(a) b", "[a] b", "[a](b) c", "((a)) b", "f(g(x)) + 1", "- [ ] task", "- [x] task", "[[ab]] c", "\\[x\\]", "(a [b] c)",
                      "*a* b", "**b** c", "***c*** d", "*a **b** c* d", "**a *b* c** d", "* item", "* *a* b", "2 * 3 * 4", "\\*a", "a*b*c",
                      "$f(x)$ then", "$x^*$ then", "(see $f(x)$)", "$$2 * 3$$", "a) b", "a ] b"] {
            check("|", typed, typed + "|")
        }
        check("```\n|\n```", "int *p = f(a * b)", "```\nint *p = f(a * b)|\n```")
        check("`|`", "a*b", "`a*b|`")
        check("(one\ntwo|)", ")", "(one\ntwo)|")
        check(":( |", "(a) b", ":( (a) b|")
        check("$(0,1] + |$", "f(x)$", "$(0,1] + f(x)$|")
        // The second one is new.
        check("((a|)", "))", "((a))|")
        // Still opens a pair everywhere else.
        check("|", "(", "(|)")
        check("|", "[[", "[[|]]")
        check("|", "*", "*|*")
        check("|", "**", "**|**")
        check("*a* |*b*", "*", "*a* *|**b*")
        check("a |)", ")", "a )|)")
        check("**a |**", "*", "**a *|***")
        check("**|bold**", " ", "** |bold**")
    }

    func testSteppingOverClosesTheSuggestions() {
        let editor = Editor("|", files: ["Note.md"])
        editor.type("[[Note")
        XCTAssertEqual(editor.suggested, ["Note"])
        editor.type("]]")
        XCTAssertEqual(editor.marked, "[[Note]]|")
        XCTAssertNil(editor.suggested)
    }

    func testUndoAfterSteppingOver() throws {
        let editor = Editor("|")
        editor.type("(a) b")
        try XCTUnwrap(editor.view.undoManager).undo()
        XCTAssertEqual(editor.view.string, "")
        editor.type("* b")
        try XCTUnwrap(editor.view.undoManager).undo()
        XCTAssertEqual(editor.view.string, "")
    }

    /// Only typing steps over or adds something.
    func testPastingACharacterPutsItIn() throws {
        for (start, pasted, expected) in [("(a|)", ")", "(a)|)"), ("$x|$", "$", "$x$|$"), (#"$\frac{a|}{}$"#, "}", #"$\frac{a}|}{}$"#), ("*a|*", "*", "*a*|*"), ("|", "(", "(|")] {
            let editor = Editor(start)
            let range = editor.view.selectedRange()
            XCTAssertTrue(editor.view.shouldChangeText(in: range, replacementString: pasted), start)
            editor.view.replaceCharacters(in: range, with: pasted)
            editor.view.didChangeText()
            XCTAssertEqual(editor.marked, expected)
            editor.math.close()
        }
        let editor = Editor("(|a))")
        editor.view.setVim(true)
        let vim = try XCTUnwrap(editor.view.vim)
        editor.view.setSelectedRange(NSRange(location: 2, length: 0))
        vim.press("x"); vim.press("p")
        XCTAssertEqual(editor.view.string, "(a))", "cut and put back")
    }

    func testVimRepeatsWhatWasTypedInBrackets() throws {
        let editor = Editor("|\ntwo")
        editor.view.setVim(true)
        let vim = try XCTUnwrap(editor.view.vim)
        vim.press("i")
        editor.type("(a)")
        vim.escape()
        editor.view.setSelectedRange(NSRange(location: 4, length: 0))
        vim.press(".")
        XCTAssertEqual(editor.view.string, "(a)\n(a)two")
    }

    func testUndoBringsBackWhatWasTyped() throws {
        let editor = Editor("$|$")
        editor.type("\\fra")
        RunLoop.current.run(until: Date()) // Keys pressed one after the other are separate undo groups.
        editor.type("\n")
        XCTAssertEqual(editor.marked, #"$\frac{|}{}$"#)
        let undo = try XCTUnwrap(editor.view.undoManager)
        undo.undo()
        XCTAssertEqual(editor.view.string, #"$\fra$"#)
        XCTAssertEqual(editor.listed, [])
        undo.redo()
        XCTAssertEqual(editor.view.string, #"$\frac{}{}$"#)
        editor.view.setSelectedRange(NSRange(location: 7, length: 0))
        editor.type("a\t")
        XCTAssertEqual(editor.marked, #"$\frac{a}{|}$"#, "placeholders are read from the text, so they survive undo")
    }

    func testVim() throws {
        let editor = Editor("$|$")
        editor.view.setVim(true)
        let vim = try XCTUnwrap(editor.view.vim)
        editor.view.insertText("\\fr", replacementRange: NSRange(location: 1, length: 0))
        XCTAssertEqual(editor.listed, [], "normal mode has no suggestions")
        XCTAssertFalse(editor.math.handle(#selector(NSResponder.insertTab(_:))))
        vim.press("A")
        XCTAssertEqual(vim.mode, .insert)
        editor.view.setSelectedRange(NSRange(location: 4, length: 0))
        editor.type("a")
        XCTAssertFalse(editor.listed.isEmpty)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: editor.window.windowNumber,
                                                    context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        editor.view.keyDown(with: escape)
        XCTAssertEqual(editor.listed, [])
        XCTAssertEqual(vim.mode, .normal, "one key for both")
    }

    func testVimRepeatsACompleteCommand() throws {
        let editor = Editor("one |$x$\ntwo $y$")
        editor.view.setVim(true)
        let vim = try XCTUnwrap(editor.view.vim)
        editor.view.setSelectedRange(NSRange(location: 5, length: 0))
        vim.press("i")
        editor.type("\\fr\na\tb")
        XCTAssertEqual(editor.marked, "one $\\frac{a}{b|}x$\ntwo $y$")
        vim.escape()
        editor.view.setSelectedRange(NSRange(location: (editor.view.string as NSString).range(of: "y").location, length: 0))
        vim.press(".")
        XCTAssertEqual(editor.view.string, "one $\\frac{a}{b}x$\ntwo $\\frac{a}{b}y$")
    }

    func testMarkedTextAndReadOnly() {
        let editor = Editor(#"$\frac{|}{}$"#)
        editor.view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.view.selectedRange())
        XCTAssertFalse(editor.math.handle(#selector(NSResponder.insertTab(_:))))
        editor.view.unmarkText()
        editor.view.isEditable = false
        XCTAssertFalse(editor.math.handle(#selector(NSResponder.insertTab(_:))))
        XCTAssertNil(editor.math.equation())
    }

    func testReadyOnlyWhenItReallyIs() async {
        // Something missing, broken, or nothing to fill in.
        for (start, keys) in [(#"$\frac{|}{}$"#, "a"), (#"$\frac{a}{|}$"#, "\\frac{"), ("$x|$", "+1")] {
            let editor = Editor(start)
            editor.type(keys)
            try? await Task.sleep(for: .milliseconds(700))
            XCTAssertNil(editor.math.panel.shownImage, start + keys)
            editor.math.close()
        }
        let editor = Editor(#"$\frac{a}{|}$"#)
        editor.type("b")
        var isShown = await editor.waitUntil { editor.math.panel.isShowingMessage }
        XCTAssertTrue(isShown)
        editor.type("⌫")
        XCTAssertFalse(editor.math.panel.isVisible, "empty again")
        editor.type("c")
        isShown = await editor.waitUntil { editor.math.panel.isShowingMessage }
        XCTAssertTrue(isShown, "and ready again")
        let isGone = await editor.waitUntil { !editor.math.panel.isShowingMessage }
        XCTAssertTrue(isGone)
        XCTAssertTrue(editor.math.panel.isVisible, "the picture stays")
        editor.type("\\be")
        XCTAssertTrue(editor.math.isListOpen, "the list goes first")
        editor.type("⎋")
        XCTAssertTrue(editor.math.panel.isVisible)
        XCTAssertNotNil(editor.math.panel.shownImage)
        editor.view.setSelectedRange(NSRange(location: 0, length: 0))
        editor.coordinator.suspend()
        XCTAssertFalse(editor.math.panel.isVisible)
    }

    func testRawSourceModeGetsThePictureToo() async {
        let editor = Editor(#"$\frac{a}{|}$"#, mode: .rawSource)
        editor.type("b")
        let isShown = await editor.waitUntil { editor.math.panel.isShowingMessage }
        XCTAssertTrue(isShown)
    }

    func testGapsAreDrawnButNeverWritten() throws {
        let editor = Editor(#"$\frac{|}{}$ and $\sqrt{}$"#)
        let storage = try XCTUnwrap(editor.view.textStorage)
        func gaps() -> [Int] {
            (0..<storage.length).filter { storage.attribute(.markdownMathGap, at: $0, effectiveRange: nil) != nil }
        }
        XCTAssertEqual(gaps(), [6, 8], "only in the equation being written")
        editor.type("a")
        XCTAssertEqual(gaps(), [9])
        editor.view.setSelectedRange(NSRange(location: storage.length, length: 0))
        XCTAssertFalse(gaps().contains(9))
        XCTAssertEqual(editor.view.string, #"$\frac{a}{}$ and $\sqrt{}$"#)
    }

    /// The other tests send the commands that keys stand for. This one presses the keys.
    func testRealKeys() throws {
        let editor = Editor("$|$")
        func press(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            editor.view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: editor.window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code)))
        }
        try press("f", 3); try press("r", 15); try press("a", 0)
        XCTAssertEqual(editor.listed.first, #"\frac{▢}{▢}"#)
        try press("\u{F701}", 125, [.function, .numericPad])
        XCTAssertEqual(editor.math.panel.selection, 1)
        try press("\u{F700}", 126, [.function, .numericPad])
        try press("\r", 36)
        XCTAssertEqual(editor.marked, #"$\frac{|}{}$"#)
        try press("a", 0); try press("\t", 48); try press("b", 11)
        XCTAssertEqual(editor.marked, #"$\frac{a}{b|}$"#)
        try press("\u{19}", 48, .shift)
        XCTAssertEqual(editor.marked, #"$\frac{a|}{b}$"#)
        try press("+", 24); try press("p", 35); try press("i", 34)
        XCTAssertTrue(editor.math.isListOpen)
        try press("\u{1B}", 53)
        XCTAssertFalse(editor.math.isListOpen)
        XCTAssertEqual(editor.marked, #"$\frac{a+pi|}{b}$"#)
        editor.math.close()
    }

    func testListOpensAboveTheCaretAtTheBottomOfTheScreen() throws {
        let editor = Editor("$|$")
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        editor.window.setFrameOrigin(NSPoint(x: screen.midX - 350, y: screen.midY))
        editor.type("\\")
        let below = editor.math.panel.frame
        XCTAssertLessThan(below.maxY, editor.view.firstRect(forCharacterRange: editor.view.selectedRange(), actualRange: nil).minY)
        editor.type("⎋")
        // The caret is in the first line, so nearly the whole window hangs below the screen.
        editor.window.setFrameOrigin(NSPoint(x: screen.minX + 50, y: screen.minY + 60 - editor.window.frame.height))
        editor.type("a")
        XCTAssertTrue(editor.math.isListOpen)
        let caret = editor.view.firstRect(forCharacterRange: editor.view.selectedRange(), actualRange: nil)
        XCTAssertGreaterThanOrEqual(editor.math.panel.frame.minY, caret.maxY)
        editor.math.close()
    }

    /// The equation being written shares its renderer with the rest of the note.
    func testOtherFormulasStillAppearWhileWriting() async throws {
        let editor = Editor(#"$\frac{a}{|}$"# + "\n\nThen $y^2$ and\n\n| a | b |\n| - | - |\n| $z^3$ | c |\n")
        editor.type("b")
        let storage = try XCTUnwrap(editor.view.textStorage)
        let other = (editor.view.string as NSString).range(of: "$y").location
        let isRendered = await editor.waitUntil {
            storage.attribute(.markdownRendered, at: other, effectiveRange: nil) != nil && editor.math.panel.shownImage != nil
                && editor.coordinator.liveTables.allSatisfy { $0.layout.pendingMath.isEmpty }
        }
        XCTAssertTrue(isRendered)
        editor.math.close()
    }

    private final class Saves: ObservableObject { @Published var count = 0 }

    /// The view the app shows: SwiftUI around a scroll view, whose every edit goes through the binding and comes back.
    private struct Page: View {
        @State var text: String
        @ObservedObject var saves: Saves
        let style: MarkdownStyle
        let controller: MarkdownEditorController
        let showsPreview: Bool
        var body: some View {
            var editor = MarkdownEditorView(text: $text, controller: controller, assetRevision: saves.count)
            editor.style = style
            return MarkdownSplitEditorView(editor: editor,
                                    preview: MarkdownWebPreviewView(markdown: text, title: "Test"), showsPreview: showsPreview)
        }
    }

    func testInTheViewTheAppUses() async throws {
        _ = NSApplication.shared
        // Other tests leave Vim switched on in the shared settings.
        let suite = "MathAssistTests-\(UUID().uuidString)"
        let style = MarkdownStyle(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        for showsPreview in [false, true] {
            let controller = MarkdownEditorController(), saves = Saves()
            let text = "Start $$ end\n" + String(repeating: "\nA line of the note.\n", count: 80)
            let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Page(text: text, saves: saves, style: style, controller: controller, showsPreview: showsPreview))
            window.layoutIfNeeded()
            func settle() async { for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(20)); window.layoutIfNeeded() } }
            await settle()
            let view = try XCTUnwrap(controller.textView as? MarkdownNSTextView)
            let math = try XCTUnwrap(view.delegate as? MarkdownEditorView.Coordinator).math
            math.isFocused = { _ in true }
            math.panel.alphaValue = 0
            window.makeFirstResponder(view)
            view.setVim(false)
            view.setSelectedRange(NSRange(location: 7, length: 0))
            for key in ["\\", "f", "r"] {
                view.insertText(key, replacementRange: view.selectedRange())
                await settle()
                view.setVim(false)
            }
            XCTAssertTrue(math.isListOpen, "SwiftUI's update must not close it")
            // Autosave runs a second after the last key. The links are read again, and every note is styled anew.
            saves.count += 1
            await settle()
            XCTAssertTrue(math.isListOpen, "nor may saving the note")
            let before = math.panel.frame
            let scroll = try XCTUnwrap(view.enclosingScrollView)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + 8))
            XCTAssertEqual(math.panel.frame.minY, before.minY + 8, accuracy: 1, "it follows the line")
            view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            view.insertText("a", replacementRange: view.selectedRange())
            view.doCommand(by: #selector(NSResponder.insertTab(_:)))
            view.insertText("b", replacementRange: view.selectedRange())
            XCTAssertTrue(view.string.hasPrefix(#"Start $\frac{a}{b}$ end"#))
            var isShown = false
            for _ in 0..<400 where !isShown {
                try await Task.sleep(for: .milliseconds(20))
                isShown = math.panel.isShowingMessage
            }
            XCTAssertTrue(isShown)
            XCTAssertEqual(math.panel.shownImage == nil, showsPreview, "beside the preview only the words are shown")
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 1500))
            XCTAssertFalse(math.panel.isVisible, "scrolled away")
            window.close()
            math.close()
        }
    }
}
