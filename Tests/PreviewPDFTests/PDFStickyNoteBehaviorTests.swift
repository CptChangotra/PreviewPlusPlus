import AppKit
import PDFKit
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class PDFStickyNoteBehaviorTests: XCTestCase {
    private func makePDFAndView(mode: PDFInteractionMode = .stickyNote) throws -> (
        doc: PDFDocument,
        page: PDFPage,
        coordinator: PDFCanvasView.Coordinator,
        view: InteractivePDFView,
        note: PDFAnnotation,
        deleted: () -> [PDFAnnotation],
        requested: () -> [(CGPoint, Int, String)]
    ) {
        let doc = PDFDocument()
        let engine = PDFDocumentEngine()
        try engine.addPage(style: .blank, in: doc)
        let page = try XCTUnwrap(doc.page(at: 0))
        let note = try engine.addStickyNote(text: "Existing note", at: CGPoint(x: 120, y: 200), onPageAt: 0, in: doc)

        var deletedNotes: [PDFAnnotation] = []
        var requestedNotes: [(CGPoint, Int, String)] = []

        let canvas = PDFCanvasView(
            document: doc,
            currentPageIndex: .constant(0),
            zoomScale: .constant(1.0),
            interactionMode: mode,
            onStickyNoteRequested: { pt, idx, text in requestedNotes.append((pt, idx, text)) },
            onStickyNoteDeleted: { ann in deletedNotes.append(ann) }
        )
        let coordinator = canvas.makeCoordinator()
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
        view.coordinator = coordinator
        view.autoScales = false
        view.scaleFactor = 1.0
        view.displayMode = .singlePage
        view.document = doc
        view.interactionMode = mode
        view.layoutDocumentView()
        return (doc, page, coordinator, view, note, { deletedNotes }, { requestedNotes })
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at pagePoint: CGPoint,
        in view: InteractivePDFView,
        on page: PDFPage,
        clickCount: Int = 1,
        eventNumber: Int = 1
    ) throws -> NSEvent {
        let viewPoint = view.convert(pagePoint, from: page)
        return try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: view.convert(viewPoint, to: nil),
            modifierFlags: [],
            timestamp: 1.0,
            windowNumber: 0,
            context: nil,
            eventNumber: eventNumber,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }

    private func keyEvent(keyCode: UInt16, characters: String = "") throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 1.0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    func testClickAwayWhenStickyNoteSelectedDeselectsWithoutCreatingNewStickyNote() throws {
        let (_, page, coordinator, view, note, _, _) = try makePDFAndView(mode: .stickyNote)
        defer { view.document = nil }
        _ = coordinator

        // 1. Click on existing sticky note -> selects it, does not open editor popover
        let notePt = CGPoint(x: note.bounds.midX, y: note.bounds.midY)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: notePt, in: view, on: page, eventNumber: 1))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: notePt, in: view, on: page, eventNumber: 2))
        XCTAssertTrue(view.selectedStickyNote === note)
        XCTAssertNil(view.stickyNotePopover)

        // 2. Click anywhere else on page -> deselects sticky note, does NOT open creation popover
        let outsidePt = CGPoint(x: 320, y: 400)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outsidePt, in: view, on: page, eventNumber: 3))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outsidePt, in: view, on: page, eventNumber: 4))
        XCTAssertNil(view.selectedStickyNote)
        XCTAssertNil(view.stickyNotePopover)
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" }.count, 1)
    }

    func testClickAwayImmediatelyAfterPopoverDismissalConsumesClickAndDoesNotCreateNote() throws {
        let (_, page, coordinator, view, _, _, requested) = try makePDFAndView(mode: .stickyNote)
        defer { view.document = nil }
        _ = coordinator

        // Simulate transient popover dismissal recording recent close event & uptime
        view.lastStickyNotePopoverCloseEventNumber = 42
        view.lastStickyNotePopoverCloseUptime = ProcessInfo.processInfo.systemUptime

        let outsidePt = CGPoint(x: 300, y: 350)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outsidePt, in: view, on: page, eventNumber: 42))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outsidePt, in: view, on: page, eventNumber: 42))
        XCTAssertNil(view.stickyNotePopover)
        XCTAssertTrue(requested().isEmpty)
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" }.count, 1)
    }

    func testDeleteKeyAndEscapeOnSelectedStickyNote() throws {
        let (_, _, coordinator, view, note, deleted, _) = try makePDFAndView(mode: .browse)
        defer { view.document = nil }
        _ = coordinator

        view.selectStickyNote(note)
        XCTAssertTrue(view.selectedStickyNote === note)

        // Escape deselects without deleting
        view.cancelOperation(nil)
        XCTAssertNil(view.selectedStickyNote)
        XCTAssertTrue(deleted().isEmpty)

        // Re-select and press Backspace (51) -> deletes and clears selection
        view.selectStickyNote(note)
        view.keyDown(with: try keyEvent(keyCode: 51))
        XCTAssertNil(view.selectedStickyNote)
        XCTAssertEqual(deleted().count, 1)
        XCTAssertTrue(deleted().first === note)

        // Forward Delete (117) also deletes
        view.selectStickyNote(note)
        view.keyDown(with: try keyEvent(keyCode: 117))
        XCTAssertNil(view.selectedStickyNote)
        XCTAssertEqual(deleted().count, 2)
    }

    func testArrowKeyNudgesSelectedStickyNote() throws {
        let (_, _, coordinator, view, note, _, _) = try makePDFAndView(mode: .browse)
        defer { view.document = nil }
        _ = coordinator

        view.selectStickyNote(note)
        let originalX = note.bounds.minX
        view.keyDown(with: try keyEvent(keyCode: 124))
        XCTAssertEqual(note.bounds.minX, originalX + 1, accuracy: 0.01)
    }

    func testRightClickStickyNoteMenuReturnsEditAndDeleteWithoutCrashing() throws {
        let (_, page, coordinator, view, note, deleted, _) = try makePDFAndView(mode: .browse)
        defer { view.document = nil }
        _ = coordinator

        let notePt = CGPoint(x: note.bounds.midX, y: note.bounds.midY)
        let rightClick = try mouseEvent(.rightMouseDown, at: notePt, in: view, on: page)
        let menu = try XCTUnwrap(view.menu(for: rightClick))

        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("Edit Sticky Note"))
        XCTAssertTrue(titles.contains("Delete Sticky Note"))
        XCTAssertTrue(view.selectedStickyNote === note)

        let deleteItem = try XCTUnwrap(menu.items.first(where: { $0.title == "Delete Sticky Note" }))
        XCTAssertTrue(view.validateMenuItem(deleteItem))
        view.deleteContextMenuStickyNote(deleteItem)
        XCTAssertNil(view.selectedStickyNote)
        XCTAssertEqual(deleted().count, 1)
        XCTAssertTrue(deleted().first === note)
    }
}
