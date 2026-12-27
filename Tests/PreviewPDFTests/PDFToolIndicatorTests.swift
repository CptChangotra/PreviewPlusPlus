import AppKit
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

/// A tool armed from the keyboard shows its indicator where the pointer rests, without a mouse event.
/// The window is never ordered front, and the pointer is stubbed, so nothing here touches the screen.
@MainActor
final class PDFToolIndicatorTests: XCTestCase {
    private var window: NSWindow!
    private var view: InteractivePDFView!
    private var coordinator: PDFCanvasView.Coordinator!
    private var document: PDFDocument!
    private var pointer: CGPoint? = CGPoint(x: 200, y: 300)

    override func setUp() async throws {
        document = PDFDocument()
        try PDFDocumentEngine().addPage(style: .blank, in: document)
        coordinator = PDFCanvasView.Coordinator(parent: canvas(.browse))
        view = InteractivePDFView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        view.coordinator = coordinator
        view.pointerLocationInWindow = { [unowned self] _ in pointer }
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        arm(.browse)
    }

    override func tearDown() async throws {
        window.close()
    }

    private func canvas(_ mode: PDFInteractionMode, color: NSColor = .systemYellow, image: NSImage? = nil) -> PDFCanvasView {
        PDFCanvasView(
            document: document, currentPageIndex: .constant(0), zoomScale: .constant(1),
            interactionMode: mode, cursorColor: color, eraserMode: .partial, pendingPlacementImage: image
        )
    }

    /// What SwiftUI does after a shortcut picks a tool.
    private func arm(_ mode: PDFInteractionMode, color: NSColor = .systemYellow, image: NSImage? = nil) {
        coordinator.update(view, from: canvas(mode, color: color, image: image))
    }

    func testArmingAToolShowsItsColourWithoutMovingThePointer() throws {
        arm(.highlight, color: .systemGreen)

        let badge = try XCTUnwrap(view.cursorBadgeLayer)
        XCTAssertFalse(badge.isHidden)
        XCTAssertEqual(badge.position, CGPoint(x: 214, y: 286))
        XCTAssertEqual(badge.fillColor, NSColor.systemGreen.cgColor)
    }

    func testArmingAgainAfterEscapeShowsItWhereThePointerIsNow() throws {
        arm(.highlight)
        arm(.browse)
        XCTAssertEqual(view.cursorBadgeLayer?.isHidden, true)

        pointer = CGPoint(x: 100, y: 120)
        arm(.ink)

        let badge = try XCTUnwrap(view.cursorBadgeLayer)
        XCTAssertFalse(badge.isHidden)
        XCTAssertEqual(badge.position, CGPoint(x: 114, y: 106))
    }

    func testNothingShowsWhileThePointerIsElsewhere() {
        pointer = CGPoint(x: 900, y: 300)
        arm(.highlight)
        XCTAssertNil(view.cursorBadgeLayer, "outside the page view")

        arm(.browse)
        pointer = nil
        arm(.highlight)
        XCTAssertNil(view.cursorBadgeLayer, "the window isn't the key one")
    }

    func testAnUpdateThatKeepsTheToolLeavesTheBadgeWhereItIs() {
        arm(.highlight)
        pointer = CGPoint(x: 50, y: 60)
        arm(.highlight, color: .systemPink)

        XCTAssertEqual(view.cursorBadgeLayer?.position, CGPoint(x: 214, y: 286))
        XCTAssertEqual(view.cursorBadgeLayer?.fillColor, NSColor.systemPink.cgColor)
    }

    func testArmingTheEraserShowsItsRing() throws {
        arm(.eraseInk)

        XCTAssertFalse(try XCTUnwrap(view.eraserCursorLayer).isHidden)
        XCTAssertNil(view.cursorBadgeLayer, "the eraser has no colour")
    }

    func testPlacingASignatureShowsItUnderThePointer() throws {
        let image = NSImage(size: NSSize(width: 120, height: 40), flipped: false) { $0.fill(); return true }
        arm(.placeSignature, image: image)

        let preview = try XCTUnwrap(view.livePreviewImageLayer)
        XCTAssertFalse(preview.isHidden)
        XCTAssertEqual(preview.position, CGPoint(x: 200, y: 300))
    }
}
