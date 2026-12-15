import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import XCTest

@MainActor
final class AnnotationToolToggleTests: XCTestCase {
    private func makeSessionWithPDF() throws -> (WorkspaceSessionController, AppCoordinator, UUID, PDFDocument, PDFPage, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-tooltoggle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let root = dir.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdfURL = root.appendingPathComponent("ToggleTest.pdf")

        let doc = PDFDocument()
        try PDFDocumentEngine().addPage(style: .blank, in: doc)
        XCTAssertTrue(doc.write(to: pdfURL))

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "ToggleWS", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        session.openFile(pdfURL)

        let tabID = try XCTUnwrap(session.activeTab?.id)
        let liveDoc = try XCTUnwrap(session.pdfDocuments[tabID])
        let page = try XCTUnwrap(liveDoc.page(at: 0))
        return (session, coordinator, tabID, liveDoc, page, dir)
    }

    // MARK: - SPEC-reclick Acceptance Criteria

    func testClickActiveToolDeactivatesAndClickDifferentToolSwitchesDirectly() throws {
        let (session, coordinator, _, _, _, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // 1. Click highlight -> active; click again -> inactive (.browse)
        session.triggerPDFMarkup(.highlight)
        XCTAssertEqual(session.pdfInteractionMode, .highlight)
        session.triggerPDFMarkup(.highlight)
        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // 2. Click highlight, then brush -> brush active directly
        session.triggerPDFMarkup(.highlight)
        XCTAssertEqual(session.pdfInteractionMode, .highlight)
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .ink)

        // 3. Toggle ink off -> .browse
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // 4. Rapid double click -> returns to original state
        session.togglePDFInteractionMode(.stickyNote)
        session.togglePDFInteractionMode(.stickyNote)
        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // 5. Redact toggles on and off
        session.togglePDFInteractionMode(.redact)
        XCTAssertEqual(session.pdfInteractionMode, .redact)
        session.togglePDFInteractionMode(.redact)
        XCTAssertEqual(session.pdfInteractionMode, .browse)
    }

    func testToolOptionsPreservedAcrossToggle() throws {
        let (session, coordinator, _, _, _, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        session.togglePDFInteractionMode(.ink)
        session.pdfHighlightColor = .pink
        session.pdfBrushSize = 9.5

        // Deactivate and reactivate
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .browse)
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .ink)
        XCTAssertEqual(session.pdfHighlightColor, .pink)
        XCTAssertEqual(session.pdfBrushSize, 9.5)
    }

    func testTextBoxFocusedEditorCommitsOnFirstClickAndKeepsTool() throws {
        let (session, coordinator, _, _, page, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        session.togglePDFInteractionMode(.freeText)
        XCTAssertEqual(session.pdfInteractionMode, .freeText)

        // Start editing a text box
        session.startFreeTextBox(at: CGPoint(x: 120, y: 200), onPageAt: 0)
        session.updateActiveFreeText(text: "Keep me")
        XCTAssertNotNil(session.activeFreeTextSession)

        // First click on Text Box button: commits text and KEEPS .freeText active
        session.togglePDFInteractionMode(.freeText)
        XCTAssertNil(session.activeFreeTextSession)
        XCTAssertEqual(session.pdfInteractionMode, .freeText)
        XCTAssertEqual(page.annotations.filter { $0.type == "FreeText" }.count, 1)
        XCTAssertEqual(page.annotations.first(where: { $0.type == "FreeText" })?.contents, "Keep me")

        // Second click on Text Box button (no focused text editor): deactivates to .browse
        session.togglePDFInteractionMode(.freeText)
        XCTAssertEqual(session.pdfInteractionMode, .browse)
        XCTAssertEqual(page.annotations.filter { $0.type == "FreeText" }.count, 1)
    }

    func testReclickingEraserOrAnyToolAlwaysDeactivatesToBrowse() throws {
        let (session, coordinator, _, _, page, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        // Add an existing ink stroke and freeText annotation to confirm deselect never modifies annotations.
        session.addInkStroke([CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20)], onPageAt: 0)
        XCTAssertEqual(page.annotations.count, 1)

        // AC 1 & 3: Text Box -> Eraser -> Eraser: never restores Text Box; returns to .browse.
        session.togglePDFInteractionMode(.freeText)
        XCTAssertEqual(session.pdfInteractionMode, .freeText)
        XCTAssertTrue(session.isTextBoxPanelVisible)

        session.togglePDFInteractionMode(.eraseInk)
        XCTAssertEqual(session.pdfInteractionMode, .eraseInk)
        XCTAssertFalse(session.isTextBoxPanelVisible)

        session.togglePDFInteractionMode(.eraseInk)
        XCTAssertEqual(session.pdfInteractionMode, .browse)
        XCTAssertFalse(session.isTextBoxPanelVisible)
        XCTAssertEqual(session.activeAnnotationCursorColor, .clear)
        XCTAssertEqual(page.annotations.count, 1)

        // AC 2: Highlight -> Brush -> Brush -> .browse
        session.triggerPDFMarkup(.highlight)
        XCTAssertEqual(session.pdfInteractionMode, .highlight)
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .ink)
        session.togglePDFInteractionMode(.ink)
        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // Sticky Note -> Redact -> Redact -> .browse
        session.togglePDFInteractionMode(.stickyNote)
        XCTAssertEqual(session.pdfInteractionMode, .stickyNote)
        session.togglePDFInteractionMode(.redact)
        XCTAssertEqual(session.pdfInteractionMode, .redact)
        session.togglePDFInteractionMode(.redact)
        XCTAssertEqual(session.pdfInteractionMode, .browse)

        // AC 4: Text Box -> Eraser -> Esc returns straight to .browse in one press.
        session.togglePDFInteractionMode(.freeText)
        session.togglePDFInteractionMode(.eraseInk)
        XCTAssertEqual(session.pdfInteractionMode, .eraseInk)
        session.handlePDFEscape()
        XCTAssertEqual(session.pdfInteractionMode, .browse)
        XCTAssertEqual(page.annotations.count, 1)
    }

    func testMultiWindowToolStateIndependence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-multiwin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let rootA = dir.appendingPathComponent("A")
        let rootB = dir.appendingPathComponent("B")
        try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)

        let pdfA = rootA.appendingPathComponent("A.pdf")
        let pdfB = rootB.appendingPathComponent("B.pdf")
        let doc = PDFDocument()
        try PDFDocumentEngine().addPage(style: .blank, in: doc)
        XCTAssertTrue(doc.write(to: pdfA))
        XCTAssertTrue(doc.write(to: pdfB))

        let store = try WorkspaceStore(inMemory: true)
        let wsA = Workspace(name: "A", rootPath: rootA.path)
        let wsB = Workspace(name: "B", rootPath: rootB.path)
        try store.saveWorkspace(wsA)
        try store.saveWorkspace(wsB)
        let coordinator = AppCoordinator(store: store)
        let sessionA = coordinator.session(for: wsA.id)
        let sessionB = coordinator.session(for: wsB.id)
        sessionA.openFile(pdfA)
        sessionB.openFile(pdfB)

        sessionA.togglePDFInteractionMode(.eraseInk)
        XCTAssertEqual(sessionA.pdfInteractionMode, .eraseInk)
        XCTAssertEqual(sessionB.pdfInteractionMode, .browse)

        sessionB.togglePDFInteractionMode(.ink)
        XCTAssertEqual(sessionA.pdfInteractionMode, .eraseInk)
        XCTAssertEqual(sessionB.pdfInteractionMode, .ink)
    }

    func testSingleDragEraseFiveStrokesUndoesAndRedoesInOneStep() throws {
        let (session, coordinator, tabID, _, page, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        for i in 0..<5 {
            let y = CGFloat(100 + i * 30)
            session.addInkStroke([CGPoint(x: 40, y: y), CGPoint(x: 240, y: y)], onPageAt: 0)
        }
        XCTAssertEqual(page.annotations.count, 5)
        let before = page.annotations

        // Simulate one continuous erase drag deleting all 5 strokes
        for ann in before {
            page.removeAnnotation(ann)
        }
        let after = page.annotations
        XCTAssertEqual(after.count, 0)

        session.recordInkEraseSession(
            onPageAt: 0,
            initialAnnotations: before,
            finalAnnotations: after,
            tabID: tabID
        )

        // One Cmd+Z restores all 5 strokes in exact z-order
        session.undoActiveDocument()
        XCTAssertEqual(page.annotations.count, 5)
        for idx in 0..<5 {
            XCTAssertTrue(page.annotations[idx] === before[idx])
        }

        // One Redo removes all 5 again
        session.redoActiveDocument()
        XCTAssertEqual(page.annotations.count, 0)
    }

    func testDeleteStickyNoteDeletesAndUndoesRedoesCleanly() throws {
        let (session, coordinator, tabID, _, page, dir) = try makeSessionWithPDF()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = coordinator

        session.addStickyNote(text: "Note to delete", at: CGPoint(x: 150, y: 250), onPageAt: 0)
        let notesBefore = page.annotations.filter { $0.type == "Text" }
        XCTAssertEqual(notesBefore.count, 1)
        let note = try XCTUnwrap(notesBefore.first)

        session.deleteStickyNote(note, tabID: tabID)
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" }.count, 0)

        session.undoActiveDocument()
        let notesAfterUndo = page.annotations.filter { $0.type == "Text" }
        XCTAssertEqual(notesAfterUndo.count, 1)
        XCTAssertEqual(notesAfterUndo.first?.contents, "Note to delete")

        session.redoActiveDocument()
        XCTAssertEqual(page.annotations.filter { $0.type == "Text" }.count, 0)
    }
}
