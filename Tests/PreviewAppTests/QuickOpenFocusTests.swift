import AppKit
@testable import PreviewApp
import SwiftUI
import XCTest

@MainActor
final class QuickOpenFocusTests: XCTestCase {
    func testOpeningAndRequestingAgainMoveFocusFromDocumentToSearchField() async throws {
        let window = makeWindow()
        let content = try XCTUnwrap(window.contentView)
        let document = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 140))
        content.addSubview(document)
        XCTAssertTrue(window.makeFirstResponder(document))

        let search = QuickOpenSearchField.SearchTextField(frame: NSRect(x: 0, y: 150, width: 300, height: 24))
        search.isEditable = true
        search.stringValue = "notes"
        search.isPresented = { true }
        search.requestFocus(1)
        await nextMainQueueTurn()
        XCTAssertTrue(window.firstResponder === document)

        content.addSubview(search)
        await nextMainQueueTurn()
        let editor = try XCTUnwrap(search.currentEditor())
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 5, length: 0))

        XCTAssertTrue(window.makeFirstResponder(document))
        search.requestFocus(2)
        await nextMainQueueTurn()
        XCTAssertTrue(window.firstResponder === search.currentEditor())
        XCTAssertEqual(search.stringValue, "notes")
    }

    func testDeferredFocusCannotStealCursorAfterDialogIsDismissed() async throws {
        let window = makeWindow()
        let content = try XCTUnwrap(window.contentView)
        let document = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 140))
        content.addSubview(document)
        XCTAssertTrue(window.makeFirstResponder(document))

        let search = QuickOpenSearchField.SearchTextField(frame: NSRect(x: 0, y: 150, width: 300, height: 24))
        search.isPresented = { true }
        content.addSubview(search)
        search.requestFocus(1)
        search.isPresented = { false }
        await nextMainQueueTurn()
        XCTAssertTrue(window.firstResponder === document)
    }

    func testNativeFieldKeepsQuickOpenKeyboardActions() {
        var actions: [String] = []
        let search = QuickOpenSearchField(
            text: .constant(""),
            placeholder: "Search files",
            focusRequest: 1,
            isPresented: { true },
            onStep: { actions.append("step \($0)") },
            onSubmit: { _ in actions.append("submit") },
            onCancel: { actions.append("cancel") },
            onBackspaceOnEmpty: { actions.append("scope") }
        )
        let coordinator = search.makeCoordinator()
        let field = NSTextField()
        let editor = NSTextView()
        let delete = #selector(NSResponder.deleteBackward(_:))

        editor.string = "notes"
        XCTAssertFalse(coordinator.control(field, textView: editor, doCommandBy: delete))
        editor.string = ""
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: delete))
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(coordinator.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(actions, ["scope", "step 1", "step -1", "submit", "cancel"])
    }

    private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        return NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
    }

    private func nextMainQueueTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }
    }
}
