import AppKit
@testable import PreviewMarkdown
import SwiftUI
import XCTest

@MainActor
final class ReplaceTextTests: XCTestCase {
    private func edits(_ word: String, with new: String, in text: String) -> [(range: NSRange, text: String)] {
        var found: [(NSRange, String)] = []
        var from = 0
        let source = text as NSString
        while true {
            let range = source.range(of: word, range: NSRange(location: from, length: source.length - from))
            guard range.location != NSNotFound else { return found }
            found.append((range, new))
            from = range.upperBound
        }
    }

    func testReplacingEverywhereInANoteIsOneStepToUndo() throws {
        _ = NSApplication.shared
        let source = "# cat\n\nA **cat** and\n- [ ] cat\n"
        var saved = source
        let controller = MarkdownEditorController()
        let editor = MarkdownEditorView(text: Binding(get: { saved }, set: { saved = $0 }), controller: controller)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view

        // Characters the editor pairs up while typing are put in as they are.
        XCTAssertTrue(controller.replaceText(edits("cat", with: "*", in: source)))
        XCTAssertEqual(view.string, "# *\n\nA ***** and\n- [ ] *\n")
        XCTAssertEqual(saved, view.string, "the note is saved too")
        controller.undo()
        XCTAssertEqual(view.string, source)
        XCTAssertEqual(saved, source)
        XCTAssertFalse(controller.canUndo)
        controller.redo()
        XCTAssertEqual(view.string, "# *\n\nA ***** and\n- [ ] *\n")
    }

    func testRichTextKeepsItsFormatting() throws {
        _ = NSApplication.shared
        let controller = MarkdownEditorController()
        let view = MarkdownNSTextView()
        view.isRichText = true
        view.allowsUndo = true
        view.isolatedUndoManager = controller.documentUndoManager
        let bold = NSFont.boldSystemFont(ofSize: 20), plain = NSFont.systemFont(ofSize: 11)
        let text = NSMutableAttributedString(string: "cat ", attributes: [.font: bold])
        text.append(NSAttributedString(string: "and a cat", attributes: [.font: plain]))
        view.textStorage?.setAttributedString(text)
        controller.textView = view

        XCTAssertTrue(controller.replaceText(edits("cat", with: "horse", in: view.string)))
        XCTAssertEqual(view.string, "horse and a horse")
        XCTAssertEqual(view.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont, bold)
        XCTAssertEqual(view.textStorage?.attribute(.font, at: 8, effectiveRange: nil) as? NSFont, plain)
        XCTAssertEqual(view.textStorage?.attribute(.font, at: 14, effectiveRange: nil) as? NSFont, plain)
        controller.undo()
        XCTAssertEqual(view.string, "cat and a cat")
    }

    func testAReadOnlyTextStaysAsItIs() {
        let controller = MarkdownEditorController()
        let view = NSTextView()
        view.string = "cat"
        view.isEditable = false
        controller.textView = view
        XCTAssertFalse(controller.canReplaceText)
        XCTAssertFalse(controller.replaceText([(NSRange(location: 0, length: 3), "dog")]))
        view.isEditable = true
        XCTAssertFalse(controller.replaceText([(NSRange(location: 1, length: 9), "dog")]), "outside the text")
        XCTAssertEqual(view.string, "cat")
    }
}
