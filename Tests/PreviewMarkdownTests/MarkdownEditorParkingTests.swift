import AppKit
@testable import PreviewMarkdown
import SwiftUI
import XCTest

/// Switching tabs removes the editor from SwiftUI and adds it back later.
@MainActor
final class MarkdownEditorParkingTests: XCTestCase {
    @MainActor
    private final class Note {
        var text: String
        let controller = MarkdownEditorController()
        init(_ text: String) { self.text = text }
    }

    private struct Shown: View {
        let note: Note?
        var body: some View {
            if let note {
                MarkdownWorkspaceView(
                    text: Binding(get: { note.text }, set: { note.text = $0 }),
                    title: "Note", viewMode: .constant(.edit), controller: note.controller
                )
                .id(ObjectIdentifier(note))
            } else {
                Color.clear
            }
        }
    }

    private let window: NSWindow = {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()
    private lazy var host: NSHostingView<Shown> = {
        let host = NSHostingView(rootView: Shown(note: nil))
        host.sizingOptions = []
        window.contentView = host
        return host
    }()

    private func show(_ note: Note?) async throws {
        host.rootView = Shown(note: note)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        host.layoutSubtreeIfNeeded()
    }

    private let long = (0..<120).map { "Paragraph \($0) with **bold** text.\n" }.joined(separator: "\n")

    func testReturningToANoteKeepsItsEditorScrollAndCaret() async throws {
        let first = Note(long), second = Note("# Second")
        try await show(first)
        let view = try XCTUnwrap(first.controller.textView)
        let clip = try XCTUnwrap(view.enclosingScrollView?.contentView)
        view.setSelectedRange(NSRange(location: 900, length: 4))
        clip.scroll(to: CGPoint(x: 0, y: 600))

        try await show(second)
        XCTAssertNil(first.controller.textView)
        XCTAssertNil(view.window)
        XCTAssertNil(view.delegate)

        try await show(first)
        XCTAssertTrue(first.controller.textView === view, "The laid-out editor is reused")
        XCTAssertTrue(view.window === window)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 900, length: 4))
        XCTAssertEqual(clip.bounds.minY, 600, accuracy: 1)

        view.insertText("typed", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(first.text.hasPrefix("typed"), "Edits reach the document again")
        first.controller.undo()
        XCTAssertEqual(first.text, long)
        try await show(nil)
    }

    func testChangesMadeWhileAwayAreShownAndStyled() async throws {
        let note = Note(long)
        try await show(note)
        try await show(nil)
        let changed = "# Reloaded\n\nFrom **disk**"
        note.controller.recordDetachedEdit(from: note.text, to: changed)
        note.text = changed
        try await show(note)
        let view = try XCTUnwrap(note.controller.textView)
        XCTAssertEqual(view.string, changed)
        let heading = try XCTUnwrap(view.textStorage?.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)
        XCTAssertGreaterThan(heading.pointSize, 20)
        XCTAssertTrue(note.controller.canUndo)
        try await show(nil)
    }

    func testClosedNotesAndOldNotesAreReleased() async throws {
        weak var closedView: NSTextView?
        weak var closedController: MarkdownEditorController?
        try await {
            let note = Note(long)
            try await show(note)
            closedView = note.controller.textView
            closedController = note.controller
            try await show(nil)
            XCTAssertNotNil(note.controller.parkedEditor)
            note.controller.resetUndoHistory()
            XCTAssertNil(note.controller.parkedEditor)
        }()
        for _ in 0..<60 where closedView != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(closedView)
        XCTAssertNil(closedController)

        let notes = (0...MarkdownEditorController.parkingLimit).map { Note("Note \($0)") }
        for note in notes { try await show(note) }
        try await show(nil)
        XCTAssertNil(notes[0].controller.parkedEditor, "Only the most recent editors stay in memory")
        XCTAssertNotNil(notes.last?.controller.parkedEditor)
        for note in notes { note.controller.resetUndoHistory() }
    }
}
