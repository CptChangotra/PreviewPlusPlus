import AppKit
import XCTest
@testable import PreviewTerminal

final class TerminalEmulatorTests: XCTestCase {
    private func terminal(_ columns: Int = 20, _ rows: Int = 5, _ output: String = "") -> TerminalEmulator {
        var terminal = TerminalEmulator(columns: columns, rows: rows)
        terminal.feed(Array(output.utf8))
        return terminal
    }

    private func lines(_ terminal: TerminalEmulator) -> [String] { terminal.screenText.components(separatedBy: "\n") }

    func testTextWrapsAndKeepsWrappedLinesTogether() {
        let t = terminal(5, 3, "abcdefgh\r\nx")
        XCTAssertEqual(t.screenText, "abcdefgh\nx")
        XCTAssertTrue(t.line(t.screenStart).wraps)
        XCTAssertEqual(t.cursorRow, 2)
    }

    func testCursorWaitsAtTheRightEdge() {
        let t = terminal(5, 3, "abcde\rX")
        XCTAssertEqual(lines(t)[0], "Xbcde")
        XCTAssertEqual(t.cursorRow, 0)
    }

    func testMovingErasingInsertingAndDeleting() {
        XCTAssertEqual(lines(terminal(10, 3, "abcdef\u{1B}[3G\u{1B}[K"))[0], "ab")
        XCTAssertEqual(lines(terminal(10, 3, "abcdef\u{1B}[3G\u{1B}[2P"))[0], "abef")
        XCTAssertEqual(lines(terminal(10, 3, "abcdef\u{1B}[3G\u{1B}[2@"))[0], "ab  cdef")
        XCTAssertEqual(lines(terminal(10, 3, "a\r\nb\r\nc\u{1B}[2;1H\u{1B}[L")), ["a", "", "b"])
        XCTAssertEqual(lines(terminal(10, 3, "a\r\nb\r\nc\u{1B}[1;1H\u{1B}[M")), ["b", "c", ""])
        XCTAssertEqual(lines(terminal(10, 3, "a\u{1B}[3;5Hz\u{1B}[1J")), ["", "", ""])
    }

    func testScrollRegionLeavesTheRestAlone() {
        let t = terminal(10, 4, "head\r\n\u{1B}[2;3r\u{1B}[2;1Hone\r\ntwo\r\nthree\u{1B}[4;1Hfoot")
        XCTAssertEqual(lines(t), ["head", "two", "three", "foot"])
        XCTAssertEqual(t.scrollback.count, 0)
    }

    func testScrollbackIsBoundedAndPositionsStayPut() {
        var t = terminal(10, 2)
        for number in 0..<7000 { t.feed(Array("\(number)\r\n".utf8)) }
        XCTAssertLessThanOrEqual(t.scrollback.count, TerminalEmulator.scrollbackLimit + 512)
        XCTAssertEqual(t.text(from: .init(line: 6500, column: 0), to: .init(line: 6500, column: 10)), "6500")
    }

    func testAlternateScreenRestoresTheShell() {
        var t = terminal(10, 3, "shell\u{1B}[?1049h\u{1B}[2J\u{1B}[Heditor")
        XCTAssertTrue(t.isAlternate)
        XCTAssertEqual(lines(t)[0], "editor")
        t.feed(Array("\u{1B}[?1049l!".utf8))
        XCTAssertEqual(lines(t)[0], "shell!")
    }

    func testResizeFlowsWrappedTextAndKeepsTheCursor() {
        var t = terminal(10, 4, "0123456789abcde\r\n$ ls")
        t.resize(columns: 5, rows: 4)
        XCTAssertEqual(t.text(from: .init(line: t.firstLine, column: 0), to: .init(line: t.firstLine + t.lineCount - 1, column: 5)), "0123456789abcde\n$ ls")
        t.resize(columns: 20, rows: 4)
        XCTAssertEqual(lines(t)[0], "0123456789abcde")
        t.feed(Array("!".utf8))
        XCTAssertEqual(lines(t)[1], "$ ls!")
        t.resize(columns: 20, rows: 1)
        XCTAssertEqual(lines(t), ["$ ls!"])
        t.resize(columns: 20, rows: 6)
        XCTAssertEqual(lines(t)[0], "0123456789abcde")
    }

    func testResizeWhileAnEditorIsOpen() {
        var t = terminal(10, 4, "0123456789ab\u{1B}[?1049hedit")
        t.resize(columns: 6, rows: 3)
        t.feed(Array("\u{1B}[?1049l".utf8))
        XCTAssertEqual(lines(t).joined(), "0123456789ab")
    }

    func testColoursInEveryNotation() {
        let t = terminal(20, 2, "\u{1B}[31ma\u{1B}[38;5;200mb\u{1B}[38;2;1;2;3mc\u{1B}[38:2::4:5:6md\u{1B}[97;1;4:3me\u{1B}[0mf\u{1B}[48;5;9;2mg")
        let cells = t.line(t.screenStart).cells
        XCTAssertEqual(cells[0].style.foreground, .palette(1))
        XCTAssertEqual(cells[1].style.foreground, .palette(200))
        XCTAssertEqual(cells[2].style.foreground, .rgb(1, 2, 3))
        XCTAssertEqual(cells[3].style.foreground, .rgb(4, 5, 6))
        XCTAssertEqual(cells[4].style.foreground, .palette(15))
        XCTAssertEqual(cells[4].style.flags, [.bold, .underline])
        XCTAssertEqual(cells[5].style, TerminalStyle())
        XCTAssertEqual(cells[6].style.background, .palette(9))
        XCTAssertEqual(cells[6].style.flags, .faint)
    }

    func testWideCharactersAndClusters() {
        let t = terminal(6, 2, "漢e\u{301}👩\u{200D}💻x")
        let cells = t.line(t.screenStart).cells
        XCTAssertEqual(cells.map(\.width), [2, 0, 1, 2, 0, 1])
        XCTAssertEqual(t.text(of: cells[2]), "e\u{301}")
        XCTAssertEqual(t.text(of: cells[3]), "👩\u{200D}💻")
        XCTAssertEqual(lines(terminal(6, 2, "漢\u{1B}[2GX"))[0], " X")
    }

    func testBytesCutAnywhereGiveTheSameScreen() {
        let output = Array("h\u{1B}[1;32mé漢\u{1B}]0;title\u{1B}\\\u{1B}[2;2Hok\u{1B}]2;second\u{7}".utf8)
        var t = terminal()
        for byte in output { t.feed([byte]) }
        XCTAssertEqual(t.screenText, terminal(20, 5, String(decoding: output, as: UTF8.self)).screenText)
        XCTAssertEqual(t.title, "second")
    }

    func testInvalidBytesAndUnknownSequencesDoNotDisturbText() {
        var t = terminal()
        t.feed([0x61, 0xFF, 0xC3, 0x62] + Array("\u{1B}[>1u\u{1B}[<u\u{1B}[?5000h\u{1B}P+q544e\u{1B}\\\u{1B}_x\u{1B}\\c".utf8))
        XCTAssertEqual(lines(t)[0], "a\u{FFFD}\u{FFFD}bc")
    }

    func testQuestionsAreAnswered() {
        func reply(_ question: String) -> String { String(decoding: terminal(20, 5, question).replies, as: UTF8.self) }
        XCTAssertEqual(reply("ab\u{1B}[6n"), "\u{1B}[1;3R")
        XCTAssertEqual(reply("\u{1B}[5n"), "\u{1B}[0n")
        XCTAssertEqual(reply("\u{1B}[c"), "\u{1B}[?62;22c")
        XCTAssertEqual(reply("\u{1B}[?2026$p"), "\u{1B}[?2026;2$y")
        XCTAssertEqual(reply("\u{1B}]11;?\u{7}"), "\u{1B}]11;rgb:1e1e/1e1e/1e1e\u{1B}\\")
    }

    func testScreenReturnsRepliesAndBellOnlyOnce() {
        let screen = TerminalScreen(columns: 20, rows: 1)
        let first = Array("ab\u{7}\u{1B}[6n".utf8).withUnsafeBytes { screen.feed($0) }
        XCTAssertEqual(first.replies, Array("\u{1B}[1;3R".utf8))
        XCTAssertTrue(first.bell)

        let next = Array("c".utf8).withUnsafeBytes { screen.feed($0) }
        XCTAssertTrue(next.replies.isEmpty)
        XCTAssertFalse(next.bell)
        XCTAssertEqual(screen.read { $0.screenText }, "abc")
    }

    func testLineDrawingSetAndRepeat() {
        XCTAssertEqual(lines(terminal(10, 2, "\u{1B}(0lqk\u{1B}(Bq"))[0], "┌─┐q")
        XCTAssertEqual(lines(terminal(10, 2, "a\u{1B}[3b"))[0], "aaaa")
    }

    func testClearKeepsThePrompt() {
        var t = terminal(10, 3, "a\r\nb\r\nc\r\n$ x")
        t.clearAll()
        XCTAssertEqual(lines(t), ["$ x", "", ""])
        XCTAssertEqual(t.scrollback.count, 0)
        XCTAssertEqual(t.cursorRow, 0)
    }

    /// Random bytes must never move the cursor off the grid or crash.
    func testGarbageIsSafe() {
        var generator = SystemRandomNumberGenerator()
        let interesting = Array("\u{1B}[;0123456789?HJKLMPX@rhlmST\r\n\t\u{8}a漢".utf8)
        var t = terminal(12, 6)
        for round in 0..<300 {
            t.feed((0..<400).map { _ in Bool.random(using: &generator) ? interesting.randomElement()! : UInt8.random(in: 0...255) })
            if round % 10 == 0 { t.resize(columns: Int.random(in: 2...40), rows: Int.random(in: 1...20)) }
            XCTAssertTrue((0..<t.rows).contains(t.cursorRow) && (0..<t.columns).contains(t.cursorColumn))
            XCTAssertEqual(t.screen.count, t.rows)
            XCTAssertTrue(t.screen.allSatisfy { $0.cells.count <= t.columns })
            _ = t.screenText
        }
    }

    func testKeys() {
        func key(_ code: UInt16, _ characters: String? = nil, _ modifiers: NSEvent.ModifierFlags = [], application: Bool = false) -> String? {
            var modes = TerminalEmulator.Modes()
            modes.applicationCursor = application
            return TerminalKeys.bytes(keyCode: code, characters: characters, modifiers: modifiers, modes: modes).map { String(decoding: $0, as: UTF8.self) }
        }
        XCTAssertEqual(key(126), "\u{1B}[A")
        XCTAssertEqual(key(126, application: true), "\u{1B}OA")
        XCTAssertEqual(key(123, nil, .option), "\u{1B}b")
        XCTAssertEqual(key(124, nil, [.shift, .control]), "\u{1B}[1;6C")
        XCTAssertEqual(key(36), "\r")
        XCTAssertEqual(key(36, nil, .shift), "\u{1B}\r")
        XCTAssertEqual(key(8, "c", .control), "\u{3}")
        XCTAssertNil(key(0, "a"))
        XCTAssertNil(key(0, "å", .option))
    }

    func testPasteIsWrappedAndCannotCloseItself() {
        XCTAssertEqual(TerminalKeys.paste("a\nb", bracketed: false), Array("a\rb".utf8))
        XCTAssertEqual(String(decoding: TerminalKeys.paste("x\u{1B}[201~rm", bracketed: true), as: UTF8.self), "\u{1B}[200~x[201~rm\u{1B}[201~")
        XCTAssertEqual(TerminalKeys.quoted("/a b/it's"), "'/a b/it'\\''s'")
    }

    @MainActor func testLinksUnderThePointer() {
        let cells = "see (src/App.swift:12), https://a.b/c?d=1.".map(String.init)
        XCTAssertEqual(TerminalView.link(in: cells, at: 6), "src/App.swift:12")
        XCTAssertEqual(TerminalView.link(in: cells, at: 30), "https://a.b/c?d=1")
        XCTAssertNil(TerminalView.link(in: cells, at: 3))
    }

    func testWideTextStaysWholeWhenItWrapsAndIsResized() {
        func text(_ t: TerminalEmulator) -> String {
            t.text(from: .init(line: t.firstLine, column: 0), to: .init(line: t.firstLine + t.lineCount - 1, column: t.columns))
                .trimmingCharacters(in: .newlines)
        }
        let words = "a漢字漢字漢字😀😀b"
        var t = terminal(6, 6, words)
        XCTAssertEqual(text(t), words)
        for columns in [9, 4, 7, 20, 5] {
            t.resize(columns: columns, rows: 6)
            XCTAssertEqual(text(t), words, "\(columns) columns")
        }
        // Writing over the empty last column leaves the character before it alone.
        XCTAssertEqual(lines(terminal(4, 3, "abc漢\u{1B}[1;4Hd"))[0], "abcd漢")
    }
}
