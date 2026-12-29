import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class PDFFormTests: XCTestCase {
    private var root: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var window: NSWindow!

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PDFForm-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        session = coordinator.session(for: coordinator.createTemporaryWindowID())
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        session = nil
        coordinator = nil
        try? FileManager.default.removeItem(at: root)
    }

    func testAFilledInFormIsSavedWhenItsTabCloses() async throws {
        let (url, view) = try openForm()
        let page = try XCTUnwrap(view.document?.page(at: 0))
        let tabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertFalse(session.isDocumentDirty(tabID))

        try click(page.annotations[0], in: view)
        try await waitUntil { self.session.isDocumentDirty(tabID) }
        try type("Ada", into: page.annotations[1], in: view)

        session.closeTab(tabID)
        let saved = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0)).annotations
        XCTAssertEqual(saved.first { $0.fieldName == "agree" }?.buttonWidgetState, .onState)
        XCTAssertEqual(saved.first { $0.fieldName == "name" }?.widgetStringValue, "Ada")
    }

    func testTypingIsSavedWithoutLeavingTheField() async throws {
        let (url, view) = try openForm()
        let field = try XCTUnwrap(view.document?.page(at: 0)?.annotations[1])
        try type("Ada", into: field, in: view)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertTrue(session.isDocumentDirty(tabID))
        XCTAssertTrue(session.saveDocument(tabID))
        XCTAssertTrue(window.firstResponder === editor, "saving must not take the cursor away")
        XCTAssertEqual(PDFDocument(url: url)?.page(at: 0)?.annotations.first { $0.fieldName == "name" }?.widgetStringValue, "Ada")
    }

    func testAFormEntryKeepsTheTabDirtyWhenSomethingElseIsUndone() throws {
        let (_, view) = try openForm()
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let page = try XCTUnwrap(view.document?.page(at: 0))
        page.annotations[0].buttonWidgetState = .onState
        session.refreshPDFDirtyBySnapshot(tabID)
        XCTAssertTrue(session.isDocumentDirty(tabID))
        page.annotations[0].buttonWidgetState = .offState
        session.pdfFormDidChange(in: tabID)
        XCTAssertFalse(session.isDocumentDirty(tabID), "back to what is on disk")
    }

    func testTypingOutsideTheFormChangesNothing() throws {
        _ = try openForm()
        let other = NSTextView(frame: .init(x: 0, y: 0, width: 50, height: 20))
        window.contentView?.addSubview(other)
        other.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: other)
        XCTAssertFalse(session.isDocumentDirty(try XCTUnwrap(session.activeTab?.id)))
    }

    // MARK: - Password-protected PDFs

    func testAnUnlockedPDFCanBeMarkedUpAndKeepsItsPasswords() throws {
        let url = try writeForm(options: [.userPasswordOption: "reader", .ownerPasswordOption: "owner"])
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertTrue(session.isActivePDFReadOnly, "locked")
        XCTAssertTrue(try XCTUnwrap(session.pdfDocuments[tabID]).unlock(withPassword: "owner"))
        session.didUnlockPDF(tabID)
        XCTAssertFalse(session.isActivePDFReadOnly)

        session.addStickyNote(text: "Remember", at: CGPoint(x: 50, y: 50), onPageAt: 0)
        session.addStyledPage(.blank)
        XCTAssertTrue(session.saveDocument(tabID))

        let saved = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue(saved.isLocked, "the file must still ask for its password")
        XCTAssertFalse(saved.unlock(withPassword: "wrong"))
        XCTAssertTrue(saved.unlock(withPassword: "reader"))
        XCTAssertEqual(saved.pageCount, 2)
        XCTAssertTrue(saved.page(at: 0)?.annotations.contains { $0.contents == "Remember" } == true)
    }

    func testAPDFThatForbidsPageChangesKeepsItsPagesWhenSigned() throws {
        let url = try writeForm(options: [
            .userPasswordOption: "", .ownerPasswordOption: "owner",
            .accessPermissionsOption: PDFAccessPermissions.allowsCommenting.rawValue
        ])
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        let document = try XCTUnwrap(session.activePDFDocument()?.doc)
        XCTAssertFalse(document.allowsDocumentAssembly)
        XCTAssertFalse(session.isActivePDFReadOnly)
        session.embedImage(NSImage(size: .init(width: 10, height: 10), flipped: false) { _ in true }, onPageAt: 0,
                           rect: .init(x: 0, y: 0, width: 10, height: 10))
        session.addStyledPage(.blank)
        session.deletePDFPages([try XCTUnwrap(document.page(at: 0))], in: try XCTUnwrap(session.activeTab?.id))
        XCTAssertEqual(document.pageCount, 1)
        session.addStickyNote(text: "Allowed", at: CGPoint(x: 50, y: 50), onPageAt: 0)
        XCTAssertTrue(session.isDocumentDirty(try XCTUnwrap(session.activeTab?.id)))
    }

    func testAPDFThatForbidsNotesStaysReadOnly() throws {
        let url = try writeForm(options: [
            .userPasswordOption: "", .ownerPasswordOption: "owner",
            .accessPermissionsOption: PDFAccessPermissions.allowsHighQualityPrinting.rawValue
        ])
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        XCTAssertTrue(session.isActivePDFReadOnly)
    }

    func testAProtectedPDFCannotBeMarkedForRedaction() throws {
        let url = try writeForm(options: [.userPasswordOption: "", .ownerPasswordOption: "owner"])
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        session.togglePDFInteractionMode(.redact)
        XCTAssertEqual(session.pdfInteractionMode, .browse)
    }

    // MARK: - Helpers

    private func writeForm(options: [PDFDocumentWriteOption: Any] = [:]) throws -> URL {
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 400, height: 400), for: .mediaBox)
        let box = PDFAnnotation(bounds: CGRect(x: 40, y: 300, width: 30, height: 30), forType: .widget, withProperties: nil)
        box.widgetFieldType = .button
        box.widgetControlType = .checkBoxControl
        box.fieldName = "agree"
        box.buttonWidgetStateString = "Yes"
        let field = PDFAnnotation(bounds: CGRect(x: 40, y: 200, width: 200, height: 30), forType: .widget, withProperties: nil)
        field.widgetFieldType = .text
        field.fieldName = "name"
        page.addAnnotation(box)
        page.addAnnotation(field)
        document.insert(page, at: 0)
        let url = root.appendingPathComponent("Form.pdf")
        XCTAssertTrue(document.write(to: url, withOptions: options))
        return url
    }

    private func openForm() throws -> (URL, InteractivePDFView) {
        let url = try writeForm()
        session.openFile(url, inNewTab: false, allowOutsideWorkspacePrompt: false)
        let session = try XCTUnwrap(session)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let canvas = PDFCanvasView(
            document: session.pdfDocuments[tabID], currentPageIndex: .constant(0), zoomScale: .constant(1),
            onFormChanged: { session.pdfFormDidChange(in: tabID) }
        )
        let coordinator = canvas.makeCoordinator()
        let view = coordinator.makePDFView()
        objc_setAssociatedObject(view, "coordinator", coordinator, .OBJC_ASSOCIATION_RETAIN)
        view.frame = CGRect(x: 0, y: 0, width: 500, height: 500)
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: view.frame)
        window.contentView?.addSubview(view)
        coordinator.update(view, from: canvas)
        view.layoutDocumentView()
        // PDFKit takes clicks only once its pages are laid out.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (url, view)
    }

    private func click(_ annotation: PDFAnnotation, in view: InteractivePDFView) throws {
        let page = try XCTUnwrap(annotation.page)
        let middle = CGPoint(x: annotation.bounds.midX, y: annotation.bounds.midY)
        let point = view.convert(view.convert(middle, from: page), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        view.mouseDown(with: try event(.leftMouseDown))
        view.mouseUp(with: try event(.leftMouseUp))
    }

    private func type(_ text: String, into annotation: PDFAnnotation, in view: InteractivePDFView) throws {
        try click(annotation, in: view)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field takes the keyboard")
        for character in text { editor.insertText(String(character), replacementRange: editor.selectedRange()) }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}
