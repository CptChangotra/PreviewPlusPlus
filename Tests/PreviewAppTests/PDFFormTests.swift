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

    // MARK: - Switches and covered fields

    func testASwitchShowsAndHidesItsLayerOnEveryPage() async throws {
        let (url, view) = try open(try writeCalendar())
        let tabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertFalse(session.isDocumentDirty(tabID), "opening changes nothing")
        XCTAssertEqual(shown(in: view.document), ["Feste.1", "Feste.2", "Schalter für Feste.Aus", "Tag"])

        try click(try field("Schalter für Feste.Aus", in: view.document), in: view)
        XCTAssertEqual(shown(in: view.document), ["Schalter für Feste.Ein", "Tag"])
        try await waitUntil { self.session.isDocumentDirty(tabID) }
        XCTAssertTrue(session.saveDocument(tabID))

        // The saved file still has working switches, and so has a copy of the copy.
        for _ in 0..<2 {
            let saved = try coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(shown(in: saved), ["Schalter für Feste.Ein", "Tag"])
            XCTAssertEqual(
                PDFFormActions.hideSteps(of: try field("Schalter für Feste.Ein", in: saved)).map { "\($0.names) \($0.hides)" },
                [#"["Feste"] false"#, #"["Schalter für Feste.Aus"] false"#, #"["Schalter für Feste.Ein"] true"#]
            )
            XCTAssertEqual(try field("Schalter für Feste.Ein", in: saved).action?.type, "Hide", "for other readers")
            try coordinator.pdfEngine.save(saved, to: url)
        }

        try click(try field("Schalter für Feste.Ein", in: view.document), in: view)
        XCTAssertEqual(shown(in: view.document), ["Feste.1", "Feste.2", "Schalter für Feste.Aus", "Tag"])
    }

    func testAFieldUnderAPictureCanBeTypedInto() throws {
        let (url, view) = try open(try writeCalendar())
        let day = try field("Tag", in: view.document)
        XCTAssertEqual(day.page?.annotation(at: CGPoint(x: day.bounds.midX, y: day.bounds.midY))?.fieldName, "Feste.1")
        try type("Zahnarzt", into: day, in: view)
        XCTAssertEqual(shown(in: view.document), ["Feste.1", "Feste.2", "Schalter für Feste.Aus", "Tag"], "the picture is back")
        let tabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertTrue(session.saveDocument(tabID))
        XCTAssertEqual(try field("Tag", in: PDFDocument(url: url)).widgetStringValue, "Zahnarzt")
    }

    func testClickingASwitchFinishesTyping() throws {
        let (_, view) = try open(try writeCalendar())
        try type("Zug", into: try field("Tag", in: view.document), in: view)
        try click(try field("Schalter für Feste.Aus", in: view.document), in: view)
        XCTAssertEqual(try field("Tag", in: view.document).widgetStringValue, "Zug")
        XCTAssertEqual(shown(in: view.document), ["Schalter für Feste.Ein", "Tag"])
        XCTAssertFalse(window.firstResponder is NSTextView)
    }

    func testThePointerIsSetOncePerMoveAndFitsTheField() throws {
        let (_, view) = try open(try writeCalendar())
        let page = try XCTUnwrap(view.document?.page(at: 0))
        CursorLog.start()
        defer { CursorLog.stop() }
        func pointers(at point: CGPoint) throws -> Set<NSCursor> {
            CursorLog.cursors = []
            // PDFKit changes its mind only when the pointer stays in the same place or field.
            for x in [0, 0, 0, 1, 2, 2] {
                view.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(
                    with: .mouseMoved, location: view.convert(view.convert(CGPoint(x: point.x + CGFloat(x), y: point.y), from: page), to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 0, pressure: 0
                )))
            }
            return Set(CursorLog.cursors)
        }
        let day = CGPoint(x: 100, y: 215)
        XCTAssertEqual(try pointers(at: day), [.iBeam], "a field under a picture")
        XCTAssertEqual(try pointers(at: CGPoint(x: 300, y: 100)), [.arrow], "only a picture")
        XCTAssertEqual(try pointers(at: CGPoint(x: 312, y: 355)), [.pointingHand], "a switch")
        try type("Zug", into: try field("Tag", in: view.document), in: view)
        XCTAssertEqual(try pointers(at: day), [.iBeam], "while typing")
        window.makeFirstResponder(view)
        try click(try field("Schalter für Feste.Aus", in: view.document), in: view)
        XCTAssertEqual(try pointers(at: day), [.iBeam], "a field with nothing over it")
        view.interactionMode = .redact
        XCTAssertEqual(try pointers(at: CGPoint(x: 312, y: 355)), [.crosshair])
    }

    func testFieldsToFillInAreShadedOnScreenOnly() throws {
        let (url, view) = try open(try writeCalendar())
        let page = try XCTUnwrap(view.document?.page(at: 0))
        let overlay = try XCTUnwrap(view.coordinator?.overlay(for: page))
        let image = try XCTUnwrap(overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds))
        overlay.cacheDisplay(in: overlay.bounds, to: image)
        func shade(at point: CGPoint) throws -> CGFloat {
            let place = overlay.convert(view.convert(point, from: page), from: view)
            let y = overlay.isFlipped ? place.y : overlay.bounds.height - place.y
            let scale = CGFloat(image.pixelsWide) / overlay.bounds.width
            return try XCTUnwrap(image.colorAt(x: Int(place.x * scale), y: Int(y * scale))).alphaComponent
        }
        XCTAssertGreaterThan(try shade(at: CGPoint(x: 100, y: 215)), 0.05, "the field")
        XCTAssertEqual(try shade(at: CGPoint(x: 300, y: 100)), 0, "a picture")
        XCTAssertEqual(try shade(at: CGPoint(x: 315, y: 355)), 0, "a switch shows what it is by itself")
        XCTAssertEqual(PDFDocument(url: url)?.page(at: 0)?.annotations.count, page.annotations.count)
        XCTAssertFalse(session.isDocumentDirty(try XCTUnwrap(session.activeTab?.id)))
    }

    func testLettingGoOutsideASwitchDoesNothing() throws {
        let (_, view) = try open(try writeCalendar())
        let button = try field("Schalter für Feste.Aus", in: view.document)
        try click(button, in: view, releasingAt: CGPoint(x: 350, y: 20))
        XCTAssertEqual(shown(in: view.document), ["Feste.1", "Feste.2", "Schalter für Feste.Aus", "Tag"])
    }

    // MARK: - Helpers

    private func field(_ name: String, in document: PDFDocument?) throws -> PDFAnnotation {
        try XCTUnwrap(fields(in: document).first { $0.fieldName == name }, name)
    }

    private func fields(in document: PDFDocument?) -> [PDFAnnotation] {
        guard let document else { return [] }
        return (0..<document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }
    }

    private func shown(in document: PDFDocument?) -> [String] {
        fields(in: document).filter(\.shouldDisplay).compactMap(\.fieldName).sorted()
    }

    /// A text field under a full-page picture on two pages, with a pair of switches for it. Written by hand, because
    /// PDFKit can't make such actions.
    private func writeCalendar() throws -> URL {
        func hex(_ text: String) -> String { "<FEFF" + text.utf16.map { String(format: "%04X", $0) }.joined() + ">" }
        let group = hex("Schalter für Feste")
        func full(_ part: String) -> String { hex("Schalter für Feste." + part) }
        func hide(_ target: String, _ hides: String, then next: String = "") -> String {
            "<< /S /Hide /T \(target) \(hides) \(next.isEmpty ? "" : "/Next \(next)") >>"
        }
        let off = hide("(Feste)", "", then: hide(full("Aus"), "/H true", then: hide("[\(full("Ein"))]", "/H false")))
        let on = hide("(Feste)", "/H false", then: "[\(hide("9 0 R", "/H false")) \(hide(full("Ein"), "/H true"))]")
        let button = "/Type /Annot /Subtype /Widget /FT /Btn /Ff 65536"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 8 0 R] /DA (/Helv 0 Tf 0 g) >> >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Annots [5 0 R 7 0 R 9 0 R 10 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Annots [11 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (Tag) /Rect [40 200 240 230] /F 4 /DA (/Helvetica 10 Tf 0 g) /P 3 0 R >>",
            "<< /T (Feste) /FT /Btn /Ff 65536 /Kids [7 0 R 11 0 R] >>",
            "<< \(button) /Parent 6 0 R /T (1) /Rect [20 20 380 300] /F 4 /P 3 0 R >>",
            "<< /T \(group) /Kids [9 0 R 10 0 R] >>",
            "<< \(button) /Parent 8 0 R /T (Aus) /Rect [300 340 330 370] /F 4 /P 3 0 R /A \(off) >>",
            "<< \(button) /Parent 8 0 R /T (Ein) /Rect [300 340 330 370] /F 36 /P 3 0 R /A \(on) >>",
            "<< \(button) /Parent 6 0 R /T (2) /Rect [20 20 380 300] /F 4 /P 4 0 R >>"
        ]
        var file = "%PDF-1.7\n", offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(file.utf8.count)
            file += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let table = file.utf8.count
        file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { file += String(format: "%010d 00000 n \n", offset) }
        file += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        let url = root.appendingPathComponent("Kalender.pdf")
        try Data(file.utf8).write(to: url)
        return url
    }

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

    private func openForm() throws -> (URL, InteractivePDFView) { try open(try writeForm()) }

    private func open(_ url: URL) throws -> (URL, InteractivePDFView) {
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

    private func click(_ annotation: PDFAnnotation, in view: InteractivePDFView, releasingAt end: CGPoint? = nil) throws {
        let page = try XCTUnwrap(annotation.page)
        let middle = CGPoint(x: annotation.bounds.midX, y: annotation.bounds.midY)
        let start = view.convert(view.convert(middle, from: page), to: nil)
        let release = end.map { view.convert(view.convert($0, from: page), to: nil) } ?? start
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            let point = type == .leftMouseUp ? release : start
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        // Not every kind of field takes the release out of the queue, and a stale one would end this click early.
        while NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) != nil {}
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

/// Notes every pointer that is set, also those replaced at once.
@MainActor
private enum CursorLog {
    /// Pointers are only ever set on the main thread.
    nonisolated(unsafe) static var cursors: [NSCursor] = []
    private static var isOn = false

    static func start() { if !isOn { swap() } }
    static func stop() { if isOn { swap() } }

    private static func swap() {
        guard let original = class_getInstanceMethod(NSCursor.self, #selector(NSCursor.set)),
              let logging = class_getInstanceMethod(NSCursor.self, #selector(NSCursor.setAndLog)) else { return }
        method_exchangeImplementations(original, logging)
        isOn.toggle()
    }
}

private extension NSCursor {
    @objc func setAndLog() {
        CursorLog.cursors.append(self)
        setAndLog()
    }
}
