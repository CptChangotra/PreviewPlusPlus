import AppKit
import XCTest
@testable import PreviewMarkdown

/// A note changed outside the editor, as by another Mac through iCloud, must not move what is being read.
@MainActor
final class ExternalReloadTests: XCTestCase {
    private let lines = (1...200).map { "Line \($0)" }
    private var source: String { lines.joined(separator: "\n") }

    private struct Editor {
        let scroll: NSScrollView
        let view: MarkdownNSTextView
        let coordinator: MarkdownEditorView.Coordinator
        let controller: MarkdownEditorController
        /// The editor's binding, kept alive with it.
        let host: MarkdownSplitContentView
    }

    private func makeEditor(_ text: String) -> Editor {
        _ = NSApplication.shared
        let controller = MarkdownEditorController()
        let editor = MarkdownEditorView(text: .constant(text), controller: controller)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        let host = MarkdownSplitContentView(textView: view)
        scroll.documentView = host
        coordinator.onContentHeightChanged = { [weak host] in host?.invalidateHeight() }
        coordinator.applyHighlighting(to: view, cursor: 0)
        host.updateLayout()
        return Editor(scroll: scroll, view: view, coordinator: coordinator, controller: controller, host: host)
    }

    private func reload(_ editor: Editor, with text: String) {
        MarkdownEditorView(text: .constant(text), controller: editor.controller)
            .applyUpdates(to: editor.view, coordinator: editor.coordinator)
    }

    private func scroll(_ editor: Editor, toLine line: String) throws {
        let range = (editor.view.string as NSString).range(of: line + "\n")
        let layout = try XCTUnwrap(editor.view.layoutManager)
        let rect = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
        editor.scroll.contentView.scroll(to: NSPoint(x: 0, y: rect.minY + editor.view.textContainerOrigin.y + 5))
        editor.scroll.reflectScrolledClipView(editor.scroll.contentView)
    }

    private func topLine(_ editor: Editor) throws -> String {
        let position = try XCTUnwrap(editor.view.scrollPosition)
        let text = editor.view.string as NSString
        return text.substring(with: text.lineRange(for: NSRange(location: position.character, length: 0)))
            .trimmingCharacters(in: .newlines)
    }

    func testTheLineBeingReadStaysWhenAnotherDeviceAddsTextAbove() throws {
        let editor = makeEditor(source)
        try scroll(editor, toLine: "Line 100")
        let before = editor.scroll.contentView.bounds.minY
        editor.view.setSelectedRange((editor.view.string as NSString).range(of: "Line 102"))

        reload(editor, with: "Added elsewhere\nand more\n" + source)

        XCTAssertEqual(try topLine(editor), "Line 100")
        XCTAssertGreaterThan(editor.scroll.contentView.bounds.minY, before, "two lines came in above")
        let cursor = editor.view.selectedRange().location
        XCTAssertEqual(cursor, (editor.view.string as NSString).range(of: "Line 102").location)
    }

    func testAChangeBelowOrAtTheReadersLineScrollsNothing() throws {
        let editor = makeEditor(source)
        try scroll(editor, toLine: "Line 100")
        let before = editor.scroll.contentView.bounds.minY

        reload(editor, with: source + "\nAppended elsewhere")
        XCTAssertEqual(editor.scroll.contentView.bounds.minY, before, accuracy: 1)

        reload(editor, with: source.replacingOccurrences(of: "Line 100\n", with: "Line 100 edited\n"))
        XCTAssertEqual(editor.scroll.contentView.bounds.minY, before, accuracy: 1)
    }

    func testANoteReadFromTheTopStaysAtTheTop() throws {
        let editor = makeEditor(source)
        let top = editor.scroll.contentView.bounds.minY

        reload(editor, with: "Added elsewhere\n" + source)

        XCTAssertEqual(editor.scroll.contentView.bounds.minY, top, accuracy: 1)
    }

    func testAReadOnlyNoteKeepsItsPlaceToo() throws {
        let editor = makeEditor(source)
        editor.view.isEditable = false
        try scroll(editor, toLine: "Line 100")

        MarkdownEditorView(text: .constant("Added elsewhere\n" + source), readOnly: true, controller: editor.controller)
            .applyUpdates(to: editor.view, coordinator: editor.coordinator)

        XCTAssertEqual(try topLine(editor), "Line 100")
    }

    func testAPlaceFollowsItsLineThroughChangesAroundIt() {
        let old = "a\nbb\nccc\ndddd"
        func moved(_ place: Int, to new: String) -> Int { NSTextView.location(place, movedFrom: old, to: new) }
        let inThird = 6
        XCTAssertEqual(moved(inThird, to: old), inThird)
        XCTAssertEqual(moved(inThird, to: "new\n" + old), inThird + 4)
        XCTAssertEqual(moved(inThird, to: "bb\nccc\ndddd"), inThird - 2)
        XCTAssertEqual(moved(inThird, to: "a\nbb\ncccXY\ndddd"), inThird)
        XCTAssertEqual(moved(inThird, to: "new\na\nbb\nccc\ndddd\nend"), inThird + 4)
        XCTAssertEqual(moved(inThird, to: "a"), 1)
        XCTAssertEqual(moved(inThird, to: ""), 0)
        XCTAssertEqual(NSTextView.location(99, movedFrom: old, to: old), (old as NSString).length)
    }
}
