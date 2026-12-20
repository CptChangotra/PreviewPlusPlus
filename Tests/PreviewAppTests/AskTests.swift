import AppKit
import CoreText
import PDFKit
@testable import PreviewAI
@testable import PreviewApp
@testable import PreviewCore
import PreviewEPUB
import XCTest

@MainActor
final class AskTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var pasteboard: NSPasteboard!
    private var opened: [URL] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Ask", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        opened = []
    }

    override func tearDown() async throws {
        session.cancelAsk()
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    private var copied: String? { pasteboard.string(forType: .string) }

    private func draw(_ text: String, in context: CGContext, size: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black]
        ))
        context.textPosition = CGPoint(x: 40, y: 90)
        CTLineDraw(line, context)
    }

    /// One page per text. An empty text makes a blank page.
    private func textPDF(_ pages: [String]) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 220)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        for text in pages {
            context.beginPDFPage(nil)
            if !text.isEmpty { draw(text, in: context, size: 24) }
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    private func scannedPDF(_ text: String) throws -> PDFDocument {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 900, height: 220, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 220))
        draw(text, in: context, size: 64)
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 450, height: 110))
        let pdf = PDFDocument()
        pdf.insert(try XCTUnwrap(PDFPage(image: image)), at: 0)
        return pdf
    }

    private func open(
        _ pdf: PDFDocument, as name: String = "Biology.pdf", options: [PDFDocumentWriteOption: Any] = [:]
    ) throws -> (tab: TabState, document: PDFDocument) {
        let url = folder.appendingPathComponent(name)
        XCTAssertTrue(pdf.write(to: url, withOptions: options))
        session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tab = try XCTUnwrap(session.activeTab)
        return (tab, try XCTUnwrap(session.pdfDocuments[tab.id]))
    }

    private func ask(_ provider: AskProvider = .chatGPT, browserOpens: Bool = true) async {
        session.ask(provider, pasteboard: pasteboard) { [weak self] url in
            self?.opened.append(url)
            return browserOpens
        }
        await session.askTask?.value
    }

    private func assertNothingHappened(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(copied, "untouched", file: file, line: line)
        XCTAssertTrue(opened.isEmpty, file: file, line: line)
        XCTAssertFalse(session.isReadingForAsk, file: file, line: line)
    }

    func testCopiesAShortPDFWholeAndOpensTheSite() async throws {
        coordinator.chooseAskProvider(.claude)
        let (tab, _) = try open(textPDF(["First page", "Second page"]))
        session.updateTabPDFPosition(tabID: tab.id, pageIndex: 1, zoomScale: 1)
        await ask(.claude)
        let text = try XCTUnwrap(copied)
        XCTAssertTrue(text.hasPrefix("From \"Biology.pdf\", all 2 pages:"), text)
        XCTAssertTrue(text.contains("[Page 1]\nFirst page"))
        XCTAssertTrue(text.contains("[Page 2]\nSecond page"))
        XCTAssertTrue(text.contains("I am on page 2."))
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Copied the whole PDF."))
        XCTAssertEqual(opened, [AskProvider.claude.url])
        XCTAssertFalse(session.isReadingForAsk)
    }

    func testSelectionIsAddedToThePDF() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let (_, document) = try open(textPDF(["Alpha beta", "Gamma delta"]))
        let page = try XCTUnwrap(document.page(at: 1))
        session.activePDFSelection = page.selection(for: NSRange(location: 0, length: 5))
        await ask()
        let text = try XCTUnwrap(copied)
        XCTAssertTrue(text.contains("I am asking about this part, from page 2:\n\n\"\"\"\nGamma\n"), text)
        XCTAssertTrue(text.contains("Alpha beta"))
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Copied your selection and the whole PDF."))
    }

    func testSelectionFromAnotherDocumentIsIgnored() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let other = try textPDF(["Elsewhere"])
        _ = try open(textPDF(["Right here"]))
        session.activePDFSelection = other.page(at: 0)?.selection(for: NSRange(location: 0, length: 5))
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).contains("Right here"))
        XCTAssertFalse(try XCTUnwrap(copied).contains("asking about"))
    }

    func testScannedPageIsRecognized() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        _ = try open(scannedPDF("Local invoice 42"))
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).contains("invoice 42"), copied ?? "")
    }

    func testLeavingTheDocumentDropsTheRequestButScrollingDoesNot() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let other = try openText("Other", as: "Other.md")
        let pdf = try scannedPDF("Local invoice 42")
        pdf.insert(try XCTUnwrap(textPDF(["Next"]).page(at: 0)), at: 1)
        let (tab, _) = try open(pdf)
        session.ask(.chatGPT, pasteboard: pasteboard) { [weak self] in self?.opened.append($0); return true }
        XCTAssertTrue(session.isReadingForAsk)
        session.selectTab(other.id)
        await session.askTask?.value
        assertNothingHappened()

        session.selectTab(tab.id)
        session.ask(.chatGPT, pasteboard: pasteboard) { [weak self] in self?.opened.append($0); return true }
        session.updateTabPDFPosition(tabID: tab.id, pageIndex: 1, zoomScale: 1)
        await session.askTask?.value
        XCTAssertTrue(try XCTUnwrap(copied).contains("invoice 42"))
        XCTAssertTrue(try XCTUnwrap(copied).contains("I am on page 1."))
    }

    func testCancelAndTurningAIOffDropTheRequest() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        _ = try open(scannedPDF("Local invoice 42"))
        session.ask(.chatGPT, pasteboard: pasteboard) { [weak self] in self?.opened.append($0); return true }
        let cancelled = session.askTask
        session.cancelAsk()
        await cancelled?.value
        assertNothingHappened()

        session.ask(.chatGPT, pasteboard: pasteboard) { [weak self] in self?.opened.append($0); return true }
        coordinator.setAskEnabled(false)
        await session.askTask?.value
        assertNothingHappened()
    }

    func testEmptyPageLeavesTheClipboardAlone() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        _ = try open(textPDF([""]))
        await ask()
        assertNothingHappened()
        XCTAssertEqual(session.statusMessage, "No text found in this PDF.")
    }

    func testAIOffCopiesNothing() async throws {
        _ = try open(textPDF(["Some text"]))
        await ask()
        assertNothingHappened()
        XCTAssertNil(session.askTask)
    }

    func testCopyProtectedPDFCopiesNothing() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let (_, document) = try open(textPDF(["Protected text"]), options: [
            .ownerPasswordOption: "owner", .userPasswordOption: "",
            .accessPermissionsOption: NSNumber(value: PDFAccessPermissions.allowsLowQualityPrinting.rawValue)
        ])
        XCTAssertFalse(document.isLocked)
        XCTAssertFalse(document.allowsCopying)
        XCTAssertNotNil(session.askBlockedReason)
        await ask()
        assertNothingHappened()
    }

    func testBrowserFailureKeepsTheTextAndSaysSo() async throws {
        coordinator.chooseAskProvider(.claude)
        _ = try open(textPDF(["Some text"]))
        await ask(.claude, browserOpens: false)
        XCTAssertTrue(try XCTUnwrap(copied).contains("Some text"))
        XCTAssertTrue(try XCTUnwrap(session.statusMessage).contains("browser did not open"))
    }

    func testSplitPanesAskAboutTheFocusedOne() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        _ = try open(textPDF(["Left text"]), as: "Left.pdf")
        _ = try open(textPDF(["Right text"]), as: "Right.pdf")
        session.splitFocusedPane()
        XCTAssertEqual(session.panes.count, 2)
        for pane in session.panes {
            session.focusPane(pane.id)
            let name = try XCTUnwrap(session.activeTab).fileURL.lastPathComponent
            await ask()
            XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("From \"\(name)\""), copied ?? "")
        }
    }

    private func openText(_ text: String, as name: String) throws -> TabState {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        return try XCTUnwrap(session.activeTab)
    }

    func testTextFilesCopyTheWholeFileWithUnsavedEdits() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        for name in ["Note.md", "Log.txt", "Data.json"] {
            let tab = try openText("{\"saved\": 1}", as: name)
            await ask()
            XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("From \"\(name)\":\n"), copied ?? "")
            XCTAssertTrue(try XCTUnwrap(copied).contains("saved"))
            session.updateMarkdownText("fresh edit", for: tab.id)
            await ask()
            XCTAssertTrue(try XCTUnwrap(copied).contains("fresh edit"), name)
        }
    }

    func testRTFCopiesPlainText() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let tab = try openText("{\\rtf1\\ansi Rich \\b words\\b0 .}", as: "Essay.rtf")
        await session.rtfLoadTasks[tab.id]?.value
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).contains("Rich words."), copied ?? "")
    }

    func testSelectedTextInANoteIsAddedToTheFile() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let tab = try openText("Alpha beta gamma", as: "Note.md")
        let view = NSTextView()
        view.string = "Alpha beta gamma"
        session.markdownController(for: tab.id).textView = view
        view.setSelectedRange(NSRange(location: 6, length: 4))
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).contains("\nbeta\n"), copied ?? "")
        XCTAssertTrue(try XCTUnwrap(copied).contains("Alpha beta gamma"))
        view.setSelectedRange(NSRange(location: 6, length: 0))
        await ask()
        XCTAssertFalse(try XCTUnwrap(copied).contains("asking about"), "A bare cursor is not a selection")
    }

    func testEmptyNoteLeavesTheClipboardAlone() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        _ = try openText(" \n", as: "Empty.md")
        await ask()
        assertNothingHappened()
        XCTAssertEqual(session.statusMessage, "This file has no text yet.")
    }

    func testBookCopiesTheChapterOrTheSelection() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let chapters = try ["One", "Two"].map { name in
            let url = folder.appendingPathComponent("\(name).xhtml")
            try Data("<html><body><p>Text of \(name)</p></body></html>".utf8).write(to: url)
            return EPUBChapter(id: name, title: name == "Two" ? "" : "Cells", fileURL: url)
        }
        let tab = TabState(workspaceID: session.workspace.id, filePath: folder.appendingPathComponent("Book.epub").path)
        session.tabs = [tab]
        session.epubDocuments[tab.id] = EPUBDocument(
            sourceURL: tab.fileURL, title: "Book", author: nil, rootDirectoryURL: folder, chapters: chapters
        )
        session.selectTab(tab.id)
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("From \"Book.epub\", section \"Cells\":"), copied ?? "")
        XCTAssertTrue(try XCTUnwrap(copied).contains("Text of One"))

        session.epubSelectedTexts[tab.id] = "just this"
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).contains("\njust this\n"))
        XCTAssertTrue(try XCTUnwrap(copied).contains("Text of One"))

        session.setEPUBChapter(1, for: tab.id)
        await ask()
        XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("From \"Book.epub\", chapter 2:"), copied ?? "")
        XCTAssertTrue(try XCTUnwrap(copied).contains("Text of Two"))
        XCTAssertFalse(try XCTUnwrap(copied).contains("just this"), "The old chapter's selection is gone")
    }

    func testImagesCopyTheirRecognizedText() async throws {
        coordinator.chooseAskProvider(.chatGPT)
        let page = try XCTUnwrap(scannedPDF("Local invoice 42").page(at: 0))
        let raster = try XCTUnwrap(DocumentTextRecognition.rasterize(page)).image
        let png = folder.appendingPathComponent("Photo.png")
        try XCTUnwrap(NSBitmapImageRep(cgImage: raster).representation(using: .png, properties: [:])).write(to: png)
        let svg = folder.appendingPathComponent("Diagram.svg")
        try Data("""
            <svg xmlns="http://www.w3.org/2000/svg" width="600" height="160">\
            <text x="30" y="90" font-size="48" font-family="Helvetica">Local invoice 42</text></svg>
            """.utf8).write(to: svg)
        for url in [png, svg] {
            session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
            await ask()
            XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("From \"\(url.lastPathComponent)\":"), copied ?? "")
            XCTAssertTrue(try XCTUnwrap(copied).contains("invoice 42"), copied ?? "")
        }
    }

    func testAskIsOfferedForEveryReadableKindOnly() throws {
        XCTAssertFalse(session.canShowAsk, "Nothing is open")
        for kind in DocumentKind.searchableKinds {
            let tab = TabState(workspaceID: session.workspace.id, filePath: "/tmp/File.\(kind.filenameExtensions[0])")
            session.tabs = [tab]
            session.selectTab(tab.id)
            XCTAssertTrue(session.canShowAsk, kind.rawValue)
        }
    }

    func testFirstChoiceTurnsAIOnAndTheSwitchHidesAsk() {
        XCTAssertFalse(coordinator.appSettings.isAIEnabled)
        XCTAssertTrue(coordinator.showsAsk)
        XCTAssertEqual(coordinator.askChoices, AskProvider.allCases)

        coordinator.chooseAskProvider(.claude)
        XCTAssertTrue(coordinator.aiGatekeeper.isAIEnabled)
        XCTAssertEqual(coordinator.askChoices, [.claude])

        coordinator.setAskEnabled(false)
        XCTAssertFalse(coordinator.aiGatekeeper.isAIEnabled)
        XCTAssertFalse(coordinator.showsAsk)
        XCTAssertTrue(coordinator.askChoices.isEmpty)

        coordinator.setAskEnabled(true)
        XCTAssertEqual(coordinator.askProvider, .claude, "Turning AI back on keeps the choice")
    }
}
