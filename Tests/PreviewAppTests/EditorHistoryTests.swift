import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewMarkdown
import SwiftUI
import XCTest

@MainActor
final class EditorHistoryTests: XCTestCase {
    func testLiteralBackticksAndStableHeightInLongNote() throws {
        let controller = MarkdownEditorController()
        var text = String(repeating: "# Title\nA paragraph with **bold** and `code`.\n\n", count: 160)
        let host = NSHostingView(rootView: MarkdownEditorView(
            text: Binding(get: { text }, set: { text = $0 }), controller: controller
        ))
        let window = makeWindow()
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(controller.textView)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        XCTAssertFalse(layout.allowsNonContiguousLayout)
        layout.ensureLayout(for: container)
        let scroller = try XCTUnwrap(editor.enclosingScrollView?.verticalScroller)
        let proportion = scroller.knobProportion
        let height = layout.usedRect(for: container).height
        XCTAssertGreaterThan(height, window.frame.height)
        let position = "# Title\nA ".utf16.count
        editor.setSelectedRange(NSRange(location: position, length: 0))
        for count in 1...3 {
            editor.insertText("`", replacementRange: editor.selectedRange())
            XCTAssertTrue(text.hasPrefix("# Title\nA " + String(repeating: "`", count: count) + "paragraph"))
            XCTAssertEqual(editor.selectedRange().location, position + count)
            layout.ensureLayout(for: container)
            XCTAssertEqual(scroller.knobProportion, proportion, accuracy: 0.00001)
            XCTAssertEqual(layout.usedRect(for: container).height, height, accuracy: 1)
        }
        editor.insertText("[", replacementRange: editor.selectedRange())
        XCTAssertTrue(text.hasPrefix("# Title\nA ```[]paragraph"))
        XCTAssertEqual(editor.selectedRange().location, position + 4)
    }

    func testFencedCodeInsertionAndSelectionAreUndoable() {
        let controller = MarkdownEditorController()
        let editor = MarkdownNSTextView()
        editor.allowsUndo = true
        controller.textView = editor
        editor.string = "😀before after"
        let start = "😀before ".utf16.count
        editor.setSelectedRange(NSRange(location: start, length: 0))
        controller.insertCodeBlock()
        XCTAssertEqual(editor.string, "😀before \n```\n\n```\nafter")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: start + 5, length: 0))
        controller.undo()
        XCTAssertEqual(editor.string, "😀before after")
        controller.redo()
        XCTAssertEqual(editor.string, "😀before \n```\n\n```\nafter")

        let example = "😀\r\n```\r\n"
        editor.string = "before\r\n" + example + "after"
        editor.setSelectedRange((editor.string as NSString).range(of: example))
        controller.insertCodeBlock()
        XCTAssertEqual(editor.string, "before\r\n````\r\n" + example + "````\r\nafter")
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), example)
    }

    func testSavedMarkdownHistorySurvivesPreviewAndEditorRecreationUntilClose() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        try Data("start".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator)
        session.openFile(url, inNewTab: true)
        let id = try XCTUnwrap(session.activeTab?.id)
        let controller = session.markdownController(for: id)
        let binding = Binding(get: { session.markdownTexts[id] ?? "" },
                              set: { session.updateMarkdownText($0, for: id) })
        let editor = MarkdownEditorView(text: binding, controller: controller)
        let host = NSHostingView(rootView: AnyView(editor))
        let window = makeWindow()
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(controller.textView)
        first.insertText("!", replacementRange: NSRange(location: 5, length: 0))
        XCTAssertTrue(session.saveDocument(id))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "start!")
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(controller.textView)
        XCTAssertTrue(controller.canUndo)
        controller.undo()
        XCTAssertEqual(session.markdownTexts[id], "start")
        XCTAssertTrue(controller.canRedo)
        host.rootView = AnyView(editor)
        host.layoutSubtreeIfNeeded()
        let second = try XCTUnwrap(controller.textView)
        XCTAssertFalse(first === second)
        controller.redo()
        XCTAssertEqual(second.string, "start!")
        XCTAssertEqual(session.markdownTexts[id], "start!")
        controller.undo()
        XCTAssertEqual(session.markdownTexts[id], "start")
        session.closeTab(id)
        XCTAssertFalse(controller.canRedo)
        XCTAssertNil(session.markdownControllers[id])
        session.openFile(url, inNewTab: true)
        let reopened = try XCTUnwrap(session.activeTab?.id)
        XCTAssertFalse(session.markdownController(for: reopened).canUndo)
        XCTAssertFalse(session.markdownController(for: reopened).canRedo)
    }

    func testDocumentUndoGoesPastFortyAndStaysPerTab() throws {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator)
        let id = UUID()
        let manager = session.undoManager(for: id)
        var undone: [Int] = []
        for i in 1...100 {
            session.registerUndoStep(in: id, actionName: "Edit") { manager in
                manager.registerUndo(withTarget: self) { _ in undone.append(i) }
            }
        }
        XCTAssertFalse(session.undoManager(for: UUID()).canUndo)
        while manager.canUndo { manager.undo() }
        XCTAssertEqual(undone, Array((1...100).reversed()))
    }

    func testPreviewEditsUndoBackToNewFileAcrossSaveAndExternalReload() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        defer { try? FileManager.default.removeItem(at: url) }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator)
        let id = session.openUntitledMarkdownTab().id
        let controller = session.markdownController(for: id)
        controller.documentUndoManager.groupsByEvent = false
        func step(_ action: () -> Void) {
            controller.documentUndoManager.beginUndoGrouping()
            action()
            controller.documentUndoManager.endUndoGrouping()
        }
        step { session.updateMarkdownText("first", for: id) }
        XCTAssertTrue(session.saveUntitledMarkdownTab(id, to: url))
        step { session.updateMarkdownText("second", for: id) }
        XCTAssertTrue(session.saveDocument(id))
        try Data("external".utf8).write(to: url, options: .atomic)
        step { session.checkForExternalDocumentChange(id) }
        XCTAssertEqual(session.markdownTexts[id], "external")
        for expected in ["second", "first", ""] {
            controller.undo()
            XCTAssertEqual(session.markdownTexts[id], expected)
        }
        XCTAssertFalse(controller.canUndo)
        controller.redo()
        XCTAssertEqual(session.markdownTexts[id], "first")
        _ = session.saveDocument(id)
    }

    func testPDFReloadPreservesEarlierAnnotationUndo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = PDFDocument()
        file.insert(PDFPage(), at: 0)
        XCTAssertTrue(file.write(to: url))
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator)
        session.openFile(url, inNewTab: true)
        let id = try XCTUnwrap(session.activeTab?.id)
        let original = try XCTUnwrap(session.pdfDocuments[id])
        session.addStickyNote(text: "Edit", at: CGPoint(x: 80, y: 80), onPageAt: 0)
        XCTAssertTrue(session.saveDocument(id))
        let note = try XCTUnwrap(original.page(at: 0)?.annotations.first { $0.contents == "Edit" })
        file.insert(PDFPage(), at: 1)
        XCTAssertTrue(file.write(to: url))
        session.reloadDocument(id)
        XCTAssertEqual(session.pdfDocuments[id]?.pageCount, 2)
        session.undoActiveDocument()
        XCTAssertTrue(session.pdfDocuments[id] === original)
        XCTAssertTrue(note.page === original.page(at: 0))
        session.undoActiveDocument()
        XCTAssertEqual(original.page(at: 0)?.annotations.count, 0)
        session.redoActiveDocument()
        session.redoActiveDocument()
        XCTAssertEqual(session.pdfDocuments[id]?.pageCount, 2)
        session.closeTab(id)
        XCTAssertNil(session.pdfUndoManagers[id])
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}
