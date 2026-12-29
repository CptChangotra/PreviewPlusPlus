import AppKit
import PreviewCore
import SwiftUI
@testable import PreviewMarkdown
import XCTest

/// Ticking checkboxes in the live editor, and the hidden `- [ ]` in front of them.
@MainActor
final class CheckboxTests: XCTestCase {
    private func editor(_ source: String, size: CGFloat = 16) throws -> (MarkdownNSTextView, NSWindow, MarkdownEditorController) {
        _ = NSApplication.shared
        let controller = MarkdownEditorController()
        var editor = MarkdownEditorView(text: .constant(source), controller: controller)
        let suite = "CheckboxTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Double(size), forKey: MarkdownStyle.sizeKey)
        editor.style = MarkdownStyle(defaults: defaults)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 700)
        let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.applyHighlighting(to: view, cursor: 0)
        try XCTUnwrap(view.layoutManager).ensureLayout(for: try XCTUnwrap(view.textContainer))
        // The delegate and the layout manager's delegate are weak.
        addTeardownBlock { @MainActor in
            window.close()
            _ = coordinator
        }
        return (view, window, controller)
    }

    /// A point on the box drawn before `words`, `left` points before the text.
    private func box(before words: String, left: CGFloat, in view: MarkdownNSTextView) throws -> NSPoint {
        let layout = try XCTUnwrap(view.layoutManager)
        layout.ensureLayout(for: try XCTUnwrap(view.textContainer))
        let glyph = layout.glyphIndexForCharacter(at: (view.string as NSString).range(of: words).location)
        let line = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        return NSPoint(x: line.minX + view.textContainerOrigin.x - left, y: line.midY + view.textContainerOrigin.y)
    }

    func testAClickAnywhereOnTheBoxTicksItAtAnyTextSize() throws {
        for size: CGFloat in [16, 18, 24] {
            let (view, _, _) = try editor("Todo\n\n- [ ] Read\n- [] Write\nend", size: size)
            view.setSelectedRange((view.string as NSString).range(of: "end"))
            // The box is a little wider than the text is tall and ends 7 points before the text.
            for left in [8, 7 + size] {
                for (words, ticked, cleared) in [("Read", "- [x] Read", "- [ ] Read"), ("Write", "- [x] Write", "- [ ] Write")] {
                    XCTAssertTrue(view.toggleTask(at: try box(before: words, left: left, in: view)), "\(words) at \(size), \(left) left")
                    XCTAssertTrue(view.string.contains(ticked), view.string)
                    XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "end", "the cursor stays put")
                    XCTAssertTrue(view.toggleTask(at: try box(before: words, left: left, in: view)))
                    XCTAssertTrue(view.string.contains(cleared), view.string)
                }
            }
            XCTAssertFalse(view.toggleTask(at: try box(before: "Read", left: -4, in: view)), "the words are for editing")
        }
    }

    /// Many type `- []`. It is a box here too once a space follows, while the brackets still being typed are not.
    func testBracketsWithNothingBetweenThemAreABox() throws {
        for (line, check) in [("- [] Read", 3), ("  * [] ", 5), ("- [ ] Read", 3), ("- [X] Read", 3)] {
            XCTAssertEqual(MarkdownList(line)?.check, check, line)
        }
        for line in ["- []", "- []\n", "- []string", "- [](Other.md)", "- [Read]"] { XCTAssertNil(MarkdownList(line)?.check, line) }

        let html = MarkdownHTMLRenderer().renderDocument("- [] Read")
        XCTAssertTrue(html.contains("<li class=\"task-item\"><input type=\"checkbox\" disabled>Read</li>"), html)
        XCTAssertEqual(MarkdownAutocompleteEngine().continuationForNewline(in: "- [] Read", cursorUTF16Offset: 9)?.insertText, "\n- [ ] ")

        let (view, _, controller) = try editor("- [] Read")
        let task = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: view.string).tasks.first)
        XCTAssertEqual(task.title, "Read")
        controller.toggleTask(task)
        XCTAssertEqual(view.string, "- [x] Read")
    }

    /// Hidden marks were laid out at the end of the line above. A cursor among them showed there, so Vim's `A`
    /// seemed to jump to the next line.
    func testACursorAmongHiddenListMarksShowsOnItsOwnLine() throws {
        let source = "Todo\n- [ ] Read\n- [ ] Write\n  - [x] nested\n- plain\n- [] \n- [ ] "
        let (view, _, _) = try editor(source)
        let ns = source as NSString
        func row(_ location: Int) -> CGFloat {
            view.firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil).midY
        }
        for words in ["Read", "Write", "nested", "plain"] {
            let line = ns.lineRange(for: ns.range(of: words))
            for location in line.location..<ns.range(of: words).location {
                XCTAssertEqual(row(location), row(ns.range(of: words).location), accuracy: 1, "\(words), column \(location - line.location)")
            }
        }
        // An empty box that ends the note keeps to its own line as well.
        XCTAssertLessThan(row(ns.length - 1), row(ns.length - 8) - 8)
    }

    /// Up and Down, which Vim leaves to macOS, landed at the very start of a list line. Its cursor showed on the line
    /// above, and `A` then seemed to jump to the next one.
    func testUpAndDownLandOnTheTextOfAListItemForVimsA() throws {
        let source = "Todo\n- [ ] Read\n- [ ] Write\n- [ ] Walk"
        let (view, _, _) = try editor(source)
        let ns = source as NSString
        view.vim = VimKeys(view: view, pasteboard: NSPasteboard(name: .init("CheckboxTests")))
        for (from, move, words) in [("Write", #selector(NSResponder.moveUp(_:)), "Read"),
                                    ("Write", #selector(NSResponder.moveDown(_:)), "Walk"),
                                    ("Write", #selector(NSResponder.moveToBeginningOfParagraph(_:)), "Write")] {
            view.vim?.reset()
            view.setSelectedRange(NSRange(location: ns.range(of: from).location, length: 0))
            view.perform(move, with: nil)
            XCTAssertEqual(view.selectedRange().location, ns.range(of: words).location, words)
            view.vim?.press("A")
            XCTAssertEqual(view.selectedRange().location, ns.range(of: words).upperBound, words)
            view.vim?.escape()
        }
    }

    /// The marks stay skipped: one press of Left or Right still crosses them.
    func testLeftAndRightStepOverHiddenListMarksInOnePress() throws {
        let source = "Todo\n- [ ] Read\n- [ ] Write\n- plain\n  1. nested"
        let (view, _, _) = try editor(source)
        let ns = source as NSString
        for (end, words) in [("Todo", "Read"), ("Read", "Write"), ("Write", "plain"), ("plain", "1. nested")] {
            view.setSelectedRange(NSRange(location: ns.range(of: words).location, length: 0))
            view.moveLeft(nil)
            XCTAssertEqual(view.selectedRange().location, ns.range(of: end).upperBound, "left of \(words)")
            view.setSelectedRange(NSRange(location: ns.range(of: end).upperBound, length: 0))
            view.moveRight(nil)
            XCTAssertEqual(view.selectedRange().location, ns.range(of: words).location, "right of \(end)")
        }
    }

    /// The text view shows its text pointer on every movement. Showing the hand after it made the two flicker.
    func testThePointerStaysAHandOverABox() throws {
        let (view, window, _) = try editor("Todo\n\n- [ ] Read\nend")
        view.setSelectedRange((view.string as NSString).range(of: "end"))
        func event(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
            let location = view.convert(point, to: nil), time = ProcessInfo.processInfo.systemUptime
            if type == .cursorUpdate {
                return try XCTUnwrap(NSEvent.enterExitEvent(
                    with: type, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
            }
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        }
        for left: CGFloat in [8, 12, 16, 20] {
            let point = try box(before: "Read", left: left, in: view)
            let shown = try PointerLog.record {
                view.mouseMoved(with: try event(.mouseMoved, at: point))
                view.cursorUpdate(with: try event(.cursorUpdate, at: point))
            }
            XCTAssertFalse(shown.isEmpty)
            XCTAssertTrue(shown.allSatisfy { $0 === NSCursor.pointingHand }, "\(left) left: \(shown)")
        }
        let words = try box(before: "Read", left: -8, in: view)
        let shown = try PointerLog.record { view.mouseMoved(with: try event(.mouseMoved, at: words)) }
        XCTAssertFalse(shown.contains { $0 === NSCursor.pointingHand }, "the words keep the text pointer")
    }
}

/// Every pointer shown while a block runs, not only the last one.
@MainActor
private enum PointerLog {
    static var shown: [NSCursor] = []

    static func record(_ body: () throws -> Void) throws -> [NSCursor] {
        let original = try XCTUnwrap(class_getInstanceMethod(NSCursor.self, #selector(NSCursor.set as (NSCursor) -> () -> Void)))
        let logged = try XCTUnwrap(class_getInstanceMethod(NSCursor.self, #selector(NSCursor.loggedSet)))
        shown = []
        method_exchangeImplementations(original, logged)
        defer { method_exchangeImplementations(original, logged) }
        try body()
        return shown
    }
}

private extension NSCursor {
    @MainActor @objc func loggedSet() {
        PointerLog.shown.append(self)
        loggedSet()
    }
}
