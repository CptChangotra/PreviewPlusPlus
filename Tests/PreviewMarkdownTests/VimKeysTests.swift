import AppKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class VimKeysTests: XCTestCase {
    private var board: NSPasteboard!

    override func setUp() async throws { board = NSPasteboard(name: .init("VimKeysTests-\(UUID().uuidString)")) }
    override func tearDown() async throws { board.releaseGlobally() }

    private func editor(_ text: String, at location: Int = 0) -> (NSTextView, VimKeys) {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        view.isRichText = false
        view.allowsUndo = true
        view.string = text
        view.setSelectedRange(NSRange(location: location, length: 0))
        return (view, VimKeys(view: view, pasteboard: board))
    }

    /// Runs the keys and checks the text, and where the cursor ends up.
    private func check(_ text: String, _ keys: String, _ expected: String, at location: Int = 0, cursor: Int? = nil, line: UInt = #line) {
        let (view, vim) = editor(text, at: location)
        vim.press(keys)
        XCTAssertEqual(view.string, expected, keys, line: line)
        if let cursor { XCTAssertEqual(view.selectedRange().location, cursor, keys, line: line) }
    }

    func testMotions() {
        let text = "one two, three\n\nfour five\nsix"
        for (keys, cursor) in [("w", 4), ("2w", 7), ("W", 4), ("e", 2), ("2e", 6), ("$", 13), ("$0", 0), ("j", 15), ("jj", 16),
                               ("2j", 16), ("G", 26), ("Ggg", 0), ("3G", 16), ("ft", 4), ("tt", 3), ("ft;", 9), ("ft;,", 4),
                               ("wb", 0), ("}", 15), ("l", 1), ("99l", 13), ("h", 0), ("llj", 15), ("5lGk", 16), ("$jj", 24)] {
            check(text, keys, text, cursor: cursor)
        }
    }

    /// Each of these was compared with the Vim that comes with macOS.
    func testEdgesOfLinesAndTheText() {
        check("", "ceX\u{1B}", "X")
        check("a\n\nb", "ciwX\u{1B}", "a\nX\nb", at: 2)
        check("one two\n\nthree", "d}", "one\n\nthree", at: 3)
        check("one\ntwo\n\nthree", "d}", "\nthree")
        check("a\n\nb", "dw", "a\nb", at: 2)
        check("a\nb\nc", "ce2\u{1B}", "2\nc")
        check("a\nb", "yyjVp", "a\na")
        check("a\nb\nc", "yyjVp", "a\na\nc")
        check("word", "9rx", "word")
        check("word", "2rx", "xxrd")
        check("a\nb\nc", "d2_", "c")
        check("a\n\nb", "dap", "a", at: 3)
        check("a\n  \nb", "dip", "  \nb")
        check("f {\n  a\n  b\n}", "di{", "f {\n}", at: 6)
        check("f {\n  a\n}", "ci{x\u{1B}", "f {\n  x\n}", at: 6)
        check("a \"b\" c", "da\"", "a c", at: 3)
        check("one two", "Viwd", " two")
        check("ab  ", "g_x", "a  ")
    }

    func testOperatorsTakeMotionsCountsAndTextObjects() {
        check("one two three", "dw", "two three", cursor: 0)
        check("one two three", "2dw", "three")
        check("one two three", "d2w", "three")
        check("one two", "dw", "one ", at: 4)
        check("one two\nnext", "dw", "one \nnext", at: 4)
        check("one two three", "de", " two three")
        check("one two three", "d$", "one ", at: 4)
        check("one two three", "D", "one ", at: 4)
        check("a\nb\nc", "dd", "b\nc")
        check("a\nb\nc", "dd", "a\nb", at: 4, cursor: 2)
        check("a\nb\nc", "2dd", "c")
        check("a\nb\nc", "dj", "c")
        check("a\nb\nc", "dG", "a", at: 2)
        check("f(a, b)", "di(", "f()", at: 3)
        check("f(a, b)", "da(", "f", at: 3)
        check("say **bold** now", "di*", "say **** now", at: 7)
        check("say **bold** now", "da*", "say  now", at: 7)
        check("say \"it\" now", "ci\"x\u{1B}", "say \"x\" now", at: 5)
        check("one two three", "daw", "one three", at: 5)
        check("one two three", "diw", "one  three", at: 5)
        check("a\nb\n\nc", "dap", "c")
        check("a, b", "dt,", ", b")
        check("a, b", "df,", " b")
        check("(a b) c", "d%", " c")
    }

    func testChangesInsertAndRepeat() {
        check("one two", "cwnew\u{1B}", "new two", cursor: 2)
        check("one two", "ccnew\u{1B}", "new")
        check("ab", "ix\u{1B}", "xab", cursor: 0)
        check("ab", "ax\u{1B}", "axb")
        check("ab", "Ax\u{1B}", "abx")
        check("  ab", "Ix\u{1B}", "  xab", at: 3)
        check("ab", "ox\u{1B}", "ab\nx")
        check("ab", "Ox\u{1B}", "x\nab")
        check("abc", "x", "bc")
        check("abc", "3x", "")
        check("abc", "X", "ac", at: 2)
        check("abc", "rz", "zbc", cursor: 0)
        check("abc", "~~", "ABc", cursor: 2)
        check("a\nb", "J", "a b")
        check("one two three", "cwx\u{1B}w.", "x x three")
        check("one two three", "dw.", "three")
        check("a", ">>", "  a")
        check("a\nb\nc", "ddp", "b\na\nc")
        check("a\nb", "yyp", "a\na\nb")
        check("a\nb", "yyP", "a\na\nb")
        check("ab", "xp", "ba")
    }

    func testVisualModes() {
        check("one two", "ved", " two")
        check("one two", "viwd", " two")
        check("a\nb\nc", "Vjd", "c")
        check("abc", "vlU", "ABc")
        check("one two", "wviwcnew\u{1B}", "one new")
        let (view, vim) = editor("one two")
        vim.press("vl")
        XCTAssertEqual(vim.mode, .visual)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 2))
        vim.escape()
        XCTAssertEqual(vim.mode, .normal)
        XCTAssertEqual(view.selectedRange().length, 0)
    }

    func testEdgesOfTheTextAndComposedCharacters() {
        for keys in ["dd", "x", "dw", "D", "p", "J", "~", "G", "gg", "w", "b", "e", "$", "}", "{", "%", "diw", "dip", "vd", "Vd", "j", "k", ">>", ".", "u", ";"] {
            let (_, vim) = editor("")
            vim.press(keys)
            let (_, other) = editor("a\n")
            other.press("G" + keys)
        }
        check("👩‍💻b", "x", "b")
        check("e\u{301}b", "lx", "e\u{301}")
        check("👩‍💻b", "l", "👩‍💻b", cursor: ("👩‍💻" as NSString).length)
    }

    func testModeChangesKeysAndUndo() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .titled, backing: .buffered, defer: true)
        let (view, vim) = editor("one two")
        window.contentView = view
        var modes: [VimMode] = [], finds = 0, steps: [Int] = []
        vim.onModeChange = { modes.append($0) }
        vim.onFind = { _ in finds += 1 }
        vim.onFindStep = { steps.append($0.forward ? 1 : -1) }
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags = [], code: UInt16 = 0) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(vim.handle(try key("w")))
        XCTAssertFalse(vim.handle(try key("s", .command)), "shortcuts stay with the app")
        XCTAssertFalse(vim.handle(try key("\u{F700}", .function, code: 126)), "arrows stay with the text view")
        XCTAssertTrue(vim.handle(try key("i")))
        XCTAssertFalse(vim.handle(try key("x")), "typing stays with the text view")
        XCTAssertFalse(vim.handle(try key("\u{1B}", code: 53)))
        XCTAssertEqual(modes, [.insert, .normal])
        XCTAssertNotNil(vim.blockCursor)
        vim.press("/nN")
        XCTAssertEqual(finds, 1)
        XCTAssertEqual(steps, [1, -1])
        vim.press("ggdw")
        XCTAssertEqual(view.string, "two")
        vim.press("u")
        XCTAssertEqual(view.string, "one two")
        XCTAssertTrue(vim.handle(try key("r", .control)))
        XCTAssertEqual(view.string, "two")
    }

    func testSearchStartsAtTheCursorAndRemembersItsDirection() {
        let (_, vim) = editor("one two three", at: 4)
        var searches: [VimSearch] = [], steps: [VimSearch] = []
        vim.onFind = { searches.append($0) }
        vim.onFindStep = { steps.append($0) }
        vim.press("/nN")
        vim.press("?nN")
        XCTAssertEqual(searches, [VimSearch(from: 4, forward: true), VimSearch(from: 4, forward: false)])
        // After `?`, `n` keeps going up and `N` goes down, as in Vim.
        XCTAssertEqual(steps.map(\.forward), [true, false, false, true])
    }

    func testSearchMatchesCountFromTheCursorAndWrap() {
        let matches = [NSRange(location: 2, length: 1), NSRange(location: 6, length: 1), NSRange(location: 9, length: 1)]
        XCTAssertEqual(VimSearch(from: 2, forward: true).matchIndex(in: matches), 1, "a match under the cursor is skipped")
        XCTAssertEqual(VimSearch(from: 0, forward: true).matchIndex(in: matches), 0)
        XCTAssertEqual(VimSearch(from: 9, forward: true).matchIndex(in: matches), 0, "wraps to the top")
        XCTAssertEqual(VimSearch(from: 6, forward: false).matchIndex(in: matches), 0)
        XCTAssertEqual(VimSearch(from: 2, forward: false).matchIndex(in: matches), 2, "wraps to the bottom")
        XCTAssertNil(VimSearch(from: 0, forward: true).matchIndex(in: []))
    }

    func testSearchInVisualModeStretchesTheSelectionToTheMatch() {
        let (view, vim) = editor("one two three")
        var modes: [VimMode] = []
        vim.onModeChange = { modes.append($0) }
        vim.press("v/")
        vim.reveal(NSRange(location: 8, length: 5))
        // Like Vim: the selection ends on the first letter of the match.
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 9))
        XCTAssertEqual(vim.mode, .visual)
        XCTAssertEqual(modes, [.visual], "the search never leaves Visual mode")
        vim.finishSearch()
        vim.press("d")
        XCTAssertEqual(view.string, "hree")

        let (back, upward) = editor("one two three", at: 8)
        upward.press("v?")
        upward.reveal(NSRange(location: 4, length: 3))
        XCTAssertEqual(back.selectedRange(), NSRange(location: 4, length: 5))
        upward.press("o")
        XCTAssertEqual(back.selectedRange(), NSRange(location: 4, length: 5), "the anchor stayed where `v` was typed")
    }

    func testSearchInNormalModeMovesTheCursorWithoutSelecting() {
        let (view, vim) = editor("one two three")
        vim.press("/")
        vim.reveal(NSRange(location: 4, length: 3))
        XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 0))
        XCTAssertEqual(vim.mode, .normal)
        vim.press("x")
        XCTAssertEqual(view.string, "one wo three")
    }

    func testCancelledSearchGoesBackAndAConfirmedOneStays() {
        let (view, vim) = editor("one two three")
        vim.press("vl/")
        vim.reveal(NSRange(location: 8, length: 5))
        vim.cancelSearch()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 2))
        XCTAssertEqual(vim.mode, .visual)

        vim.press("\u{1B}/")
        vim.reveal(NSRange(location: 8, length: 5))
        vim.finishSearch()
        vim.cancelSearch()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 8, length: 0))

        // Keys typed in the text end the search, so a late cancel changes nothing.
        vim.press("/")
        vim.reveal(NSRange(location: 4, length: 3))
        vim.press("l")
        vim.cancelSearch()
        XCTAssertEqual(view.selectedRange(), NSRange(location: 5, length: 0))
    }

    func testVisualGStopsAtTheFirstLetterOfTheLastLineAsInVim() {
        let (view, vim) = editor("one\n  two three")
        vim.press("vG")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 7))
        vim.press("$")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 15))
    }

    func testYankUsesTheClipboard() {
        let (view, vim) = editor("one two")
        vim.press("yw")
        XCTAssertEqual(board.string(forType: .string), "one ")
        board.clearContents()
        board.setString("X", forType: .string)
        vim.press("P")
        XCTAssertEqual(view.string, "Xone two")
    }

    func testBlockCursorBlinksAndShowsAgainWhenItMoves() async throws {
        var redraws = 0
        let blink = CursorBlink { redraws += 1 }
        blink.restart()
        let period = try XCTUnwrap(CursorBlink.period(shown: true))
        for _ in 0..<40 where blink.isShown { try await Task.sleep(for: .seconds(period / 10)) }
        XCTAssertFalse(blink.isShown)
        blink.restart()
        XCTAssertTrue(blink.isShown, "moving shows it at once")
        XCTAssertTrue(blink.isRunning)
        blink.stop()
        XCTAssertFalse(blink.isRunning)
        XCTAssertGreaterThanOrEqual(redraws, 2)
    }

    func testEditorBlinksOnlyWhileTheBlockCursorHasFocus() throws {
        final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }
        let suite = "VimBlink-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "markdown.vim")
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = KeyWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.string = "one two"
        view.applyEditorOptions(MarkdownStyle(defaults: defaults))
        window.makeFirstResponder(view)
        view.vim?.press("w")
        XCTAssertEqual(view.cursorBlink?.isRunning, true)
        view.vim?.press("i")
        XCTAssertEqual(view.cursorBlink?.isRunning, false, "the normal caret blinks by itself")
        view.vim?.escape()
        XCTAssertEqual(view.cursorBlink?.isRunning, true)
        window.makeFirstResponder(nil)
        XCTAssertEqual(view.cursorBlink?.isRunning, false)
    }

    func testBlockCursorIsASolidSquareInTheWorkspaceColor() throws {
        final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        for view in [MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100)),
                     PlainTextNSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))] as [VimTextView] {
            let window = KeyWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            view.backgroundColor = .white
            view.setVim(true)
            window.makeFirstResponder(view)

            /// Pixels of the color, and the size of the box around them. An empty note has no letter over the block.
            func block(_ color: NSColor) throws -> (pixels: Int, box: Int) {
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                // The bitmap holds the display's color space, but colorAt labels its pixels as generic RGB.
                // So convert the expected color to the bitmap's space and compare the stored values.
                let wanted = try XCTUnwrap(color.usingColorSpace(bitmap.colorSpace))
                var columns = Set<Int>(), rows = Set<Int>(), pixels = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let found = bitmap.colorAt(x: x, y: y),
                              abs(found.redComponent - wanted.redComponent) < 0.1,
                              abs(found.greenComponent - wanted.greenComponent) < 0.1,
                              abs(found.blueComponent - wanted.blueComponent) < 0.1 else { continue }
                        columns.insert(x); rows.insert(y); pixels += 1
                    }
                }
                return (pixels, columns.count * rows.count)
            }
            view.vimCursorColor = green
            let first = try block(green)
            XCTAssertGreaterThan(first.pixels, 40)
            XCTAssertEqual(first.pixels, first.box, "every corner is filled")
            view.vimCursorColor = red
            XCTAssertEqual(try block(green).pixels, 0, "a new workspace color shows at once")
            XCTAssertEqual(try block(red).pixels, first.pixels)
        }
    }

    func testOnlyTheLetterInsideTheBlockCursorTurnsBlack() throws {
        final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true } }
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let window = KeyWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.string = "one two"
        view.setVim(true)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 4, length: 0))
        func run(at index: Int) -> (range: NSRange, isBlack: Bool) {
            var range = NSRange(location: 0, length: 7)
            let attributes = view.blockCursorAttributes([:], at: index, effectiveRange: &range)
            return (range, attributes[.foregroundColor] as? NSColor == .black)
        }
        XCTAssertEqual(run(at: 0).range, NSRange(location: 0, length: 4))
        XCTAssertFalse(run(at: 0).isBlack)
        XCTAssertEqual(run(at: 4).range, NSRange(location: 4, length: 1))
        XCTAssertTrue(run(at: 4).isBlack)
        XCTAssertEqual(run(at: 5).range, NSRange(location: 5, length: 2))
        view.vim?.press("i")
        XCTAssertFalse(run(at: 4).isBlack, "the thin caret covers no letter")
    }

    func testTextJSONAndRTFEditorHasModes() throws {
        let view = PlainTextNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.string = "one two"
        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(view.vimModeName)
        view.setVim(true)
        XCTAssertEqual(view.vimModeName, "NORMAL")
        XCTAssertEqual(view.insertionPointColor, .clear, "the block cursor replaces the thin one")
        view.vim?.press("cwX")
        XCTAssertEqual(view.string, "X two")
        XCTAssertEqual(view.vimModeName, "INSERT")
        XCTAssertEqual(view.insertionPointColor, view.vimCursorColor)
        view.vim?.escape()
        view.isEditable = false
        XCTAssertEqual(view.vimModeName, "NORMAL", "the cursor still moves through text that can't be edited")
        let note = MarkdownNSTextView(frame: view.frame)
        note.setVim(true)
        note.isEditable = false
        XCTAssertNil(note.vimModeName)
    }

    func testEditingKeysInReadOnlyTextAskForTheEditableOne() {
        let (view, vim) = editor("one two")
        view.isEditable = false
        var asked = 0
        vim.onEditReadOnly = { asked += 1 }
        vim.press("wyw")
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(board.string(forType: .string), "two")
        vim.press("i")
        XCTAssertEqual(vim.mode, .normal)
        XCTAssertEqual(asked, 1)
    }

    func testMovingLinesKeepsRTFFormatting() throws {
        let (view, vim) = editor("")
        view.isRichText = true
        let bold = NSFont.boldSystemFont(ofSize: 22), plain = NSFont.systemFont(ofSize: 14)
        let text = NSMutableAttributedString(string: "Title\nbody\nlast", attributes: [.font: plain])
        text.addAttribute(.font, value: bold, range: NSRange(location: 0, length: 6))
        view.textStorage?.setAttributedString(text)
        func font(of word: String) -> NSFont? {
            view.textStorage?.attribute(.font, at: (view.string as NSString).range(of: word).location, effectiveRange: nil) as? NSFont
        }
        view.setSelectedRange(NSRange(location: 0, length: 0))
        vim.press("ddp")
        XCTAssertEqual(view.string, "body\nTitle\nlast")
        XCTAssertEqual(font(of: "Title")?.pointSize, 22)
        XCTAssertEqual(font(of: "body")?.pointSize, 14)
        XCTAssertNotNil(board.data(forType: .rtf))
        vim.press("ddGp")
        XCTAssertEqual(view.string, "body\nlast\nTitle")
        XCTAssertEqual(font(of: "Title")?.pointSize, 22)
    }

    func testReadOnlyTextIsNeverChanged() {
        let (view, vim) = editor("one two")
        view.isEditable = false
        vim.press("dwxddp")
        XCTAssertEqual(view.string, "one two")
    }

    /// The `- ` behind a bullet is hidden, and the cursor used to land in it, drawn at the end of the line above.
    func testLineStartCommandsStayOnTheirLineAtHiddenMarks() throws {
        for (line, textStart) in [("- item here", 2), ("  - nested here", 4), ("- [ ] task here", 6), ("  1. nested number", 2),
                                  ("1. number here", 0), ("# Heading here", 0), ("> quote here", 0), ("plain here", 0), ("**bold** here", 0)] {
            let source = "The line above\n" + line + "\nlast", start = 15
            let editor = MarkdownEditorView(text: .constant(source), controller: MarkdownEditorController())
            let coordinator = editor.makeCoordinator()
            let view = editor.makeConfiguredTextView(coordinator: coordinator)
            coordinator.textView = view
            view.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
            let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            let vim = VimKeys(view: view, pasteboard: board)
            func top(_ location: Int) -> CGFloat { view.firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil).midY }

            for keys in ["I", "0i", "^i"] {
                view.setSelectedRange(NSRange(location: start + line.utf16.count - 2, length: 0))
                coordinator.applyHighlighting(to: view, cursor: view.selectedRange().location)
                vim.press(keys)
                let expected = keys == "0i" && line.hasPrefix("  1") ? 0 : textStart
                XCTAssertEqual(view.selectedRange().location - start, expected, "\(keys) on \(line)")
                XCTAssertLessThan(top(view.selectedRange().location), top(3) - 8, "\(keys) on \(line) shows on the line above")
                vim.escape()
            }
            vim.press("IX")
            XCTAssertEqual((view.string as NSString).substring(with: NSRange(location: start + textStart, length: 1)), "X", line)
        }
    }
}

@MainActor
final class LineNumberTests: XCTestCase {
    func testOffAbsoluteAndHybridLabels() throws {
        let suite = "LineNumberTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MarkdownLineNumbers(defaults: defaults), .off)
        defaults.set("hybrid", forKey: MarkdownLineNumbers.key)
        XCTAssertEqual(MarkdownLineNumbers(defaults: defaults), .hybrid)
        XCTAssertEqual(MarkdownLineNumbers.allCases.map(\.title), ["Off", "Absolute", "Hybrid"])
        XCTAssertEqual((3...6).map { MarkdownLineNumbers.absolute.label(for: $0, current: 5) }, ["3", "4", "5", "6"])
        XCTAssertEqual((3...6).map { MarkdownLineNumbers.hybrid.label(for: $0, current: 5) }, ["2", "1", "5", "1"])
    }

    func testLineIndexFollowsEveryEdit() {
        let storage = NSTextStorage(string: "a\nbb\r\n\nc\n")
        let index = LineIndex()
        index.follow(storage)
        XCTAssertEqual(index.starts(in: storage.string as NSString), [0, 2, 6, 7, 9])
        XCTAssertEqual([0, 1, 2, 5, 6, 9].map { LineIndex.line(of: $0, in: [0, 2, 6, 7, 9]) }, [0, 0, 1, 1, 2, 4])
        storage.replaceCharacters(in: NSRange(location: 0, length: 2), with: "")
        XCTAssertEqual(index.starts(in: storage.string as NSString), [0, 4, 5, 7])
    }
}
