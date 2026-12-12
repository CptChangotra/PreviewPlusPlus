import AppKit
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

final class PDFTextBoxClickTests: XCTestCase {
    @MainActor
    func testOutsideClickFinishesEditBeforeNextClickPlacesTextBox() async throws {
        let document = PDFDocument()
        let page = PDFPage()
        let pageBounds = CGRect(x: 0, y: 0, width: 400, height: 500)
        page.setBounds(pageBounds, for: .mediaBox)
        document.insert(page, at: 0)

        let textBoxes = TextBoxController()
        XCTAssertTrue(textBoxes.begin(
            tabID: UUID(), document: document, pageIndex: 0, displayBox: .cropBox,
            bounds: CGRect(x: 10, y: 10, width: 140, height: 28)
        ))
        textBoxes.update(text: "First box")

        var didFinishEditing = 0
        var placements: [(bounds: CGRect, pageIndex: Int)] = []
        let canvas = PDFCanvasView(
            document: document, currentPageIndex: .constant(0), zoomScale: .constant(1),
            interactionMode: .freeText, textBoxEditing: textBoxes.editing,
            onFreeTextRequested: { bounds, pageIndex, _ in placements.append((bounds, pageIndex)) },
            onFreeTextEditingEnded: {
                didFinishEditing += 1
                textBoxes.commit(document: document, undoManager: UndoManager()) {}
            }
        )
        let coordinator = canvas.makeCoordinator()
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 600, height: 600))
        view.coordinator = coordinator
        view.document = document
        view.interactionMode = .freeText
        view.layoutDocumentView()

        let outside = NSPoint(x: 240, y: 250)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: view, on: page))
        view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: NSPoint(x: 270, y: 280), in: view, on: page))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: view, on: page))
        XCTAssertEqual(didFinishEditing, 1)
        XCTAssertEqual(page.annotations.map(\.contents), ["First box"])
        XCTAssertNil(coordinator.parent.textBoxEditing)
        XCTAssertTrue(placements.isEmpty)
        XCTAssertEqual(view.interactionMode, .freeText)

        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: view, on: page))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: view, on: page))
        XCTAssertEqual(didFinishEditing, 1)
        XCTAssertEqual(placements.count, 1)
        XCTAssertEqual(placements.first?.pageIndex, 0)
    }

    @MainActor
    func testClickAwayClearsAllSelectedTextBoxesAndHidesResizeGrips() async throws {
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 400, height: 500), for: .mediaBox)
        document.insert(page, at: 0)
        let first = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 140, height: 28), forType: .freeText, withProperties: nil)
        let second = PDFAnnotation(bounds: CGRect(x: 10, y: 60, width: 140, height: 28), forType: .freeText, withProperties: nil)
        page.addAnnotation(first)
        page.addAnnotation(second)

        var selectionClears = 0
        var placements = 0
        let canvas = PDFCanvasView(
            document: document, currentPageIndex: .constant(0), zoomScale: .constant(1),
            interactionMode: .freeText, selectedTextBoxes: [first, second],
            onFreeTextRequested: { _, _, _ in placements += 1 },
            onTextBoxSelectionChanged: { annotation, extending in
                XCTAssertNil(annotation)
                XCTAssertFalse(extending)
                selectionClears += 1
            }
        )
        let coordinator = canvas.makeCoordinator()
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 600, height: 600))
        view.coordinator = coordinator
        view.document = document
        view.interactionMode = .freeText
        view.layoutDocumentView()
        let overlay = try XCTUnwrap(coordinator.pdfView(view, overlayViewFor: page) as? PDFPageOverlayView)
        view.addSubview(overlay)
        view.positionTextBoxGrips()

        let gripPoint = PDFTextBoxResizeHandle.allCases[0].position(in: second.bounds)
        let grip = try mouseEvent(.leftMouseDown, at: gripPoint, in: view, on: page)
        XCTAssertTrue(overlay.containsVisibleResizeGrip(at: overlay.convert(grip.locationInWindow, from: nil)))
        XCTAssertFalse(view.dismissTextBoxSelectionOnClick(grip))
        let insideFirst = NSPoint(x: first.bounds.midX, y: first.bounds.midY)
        XCTAssertFalse(view.dismissTextBoxSelectionOnClick(try mouseEvent(.leftMouseDown, at: insideFirst, in: view, on: page)))
        XCTAssertEqual(selectionClears, 0)

        let outside = NSPoint(x: 240, y: 250)
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: view, on: page, modifiers: .shift))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: view, on: page, modifiers: .shift))
        XCTAssertEqual(selectionClears, 1)
        XCTAssertTrue(coordinator.parent.selectedTextBoxes.isEmpty)
        XCTAssertFalse(view.handlesTextBoxKeyboardEvents)
        XCTAssertFalse(overlay.containsVisibleResizeGrip(at: overlay.convert(grip.locationInWindow, from: nil)))
        XCTAssertEqual(placements, 0)

        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: view, on: page))
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: view, on: page))
        XCTAssertEqual(placements, 1)
    }

    @MainActor
    private func mouseEvent(
        _ type: NSEvent.EventType, at pagePoint: NSPoint, in view: InteractivePDFView,
        on page: PDFPage, modifiers: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        let viewPoint = view.convert(pagePoint, from: page)
        return try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: view.convert(viewPoint, to: nil), modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }
}
