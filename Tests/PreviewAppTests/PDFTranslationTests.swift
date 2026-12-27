import AppKit
import CoreText
import PDFKit
@testable import PreviewAI
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import Synchronization
import XCTest

/// Marks each text with the target language, and remembers what it was asked for.
private final class FakeTranslator: TextTranslator {
    let engine = "fake"
    private let state = Mutex<(asked: [String], readiness: TranslationReadiness, delay: Duration)>(([], .ready, .zero))

    var asked: [String] { state.withLock { $0.asked } }
    func set(_ readiness: TranslationReadiness = .ready, delay: Duration = .zero) {
        state.withLock { $0.readiness = readiness; $0.delay = delay }
    }

    func languages() async -> [Locale.Language] { ["en", "en-GB", "es", "fr", "zh-Hans"].map(Locale.Language.init(identifier:)) }
    func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness {
        state.withLock { $0.readiness }
    }
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        let delay = state.withLock { state in
            state.asked += texts
            return state.delay
        }
        if delay > .zero { try await Task.sleep(for: delay) }
        return texts.map { "[\(target.languageCode?.identifier ?? "")] \($0)" }
    }
}

@MainActor
final class PDFTranslationTests: XCTestCase {
    private var folder: URL!
    private var store: WorkspaceStore!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private let translator = FakeTranslator()

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Translate-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try start(with: WorkspaceStore(databaseURL: folder.appendingPathComponent("db.sqlite")))
        coordinator.setAIEnabled(true)
        coordinator.setTranslationTarget(.init(identifier: "es"))
    }

    override func tearDown() async throws {
        for translation in session.translations.values { translation.stop() }
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(with store: WorkspaceStore) throws {
        self.store = store
        coordinator = AppCoordinator(store: store)
        coordinator.aiGatekeeper.registerTranslator(translator)
        let workspace = coordinator.workspaces.first ?? coordinator.createWorkspace(name: "Garden", color: .ocean, rootURL: folder)
        session = coordinator.session(for: workspace.id)
    }

    // MARK: - Samples

    private func paragraph(_ page: Int, _ number: Int) -> [String] {
        ["Note \(page).\(number) is about the garden, where the tomatoes need water", "every morning before the sun gets too hot for them."]
    }

    private func pdf(pages: Int, paragraphs: Int = 4, changing changed: String? = nil) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        for page in 1...pages {
            context.beginPDFPage(nil)
            for number in 1...paragraphs {
                var lines = paragraph(page, number)
                if page == 1, number == 2, let changed { lines[0] = changed }
                for (index, line) in lines.enumerated() {
                    context.textPosition = CGPoint(x: 72, y: 740 - CGFloat(number - 1) * 640 / CGFloat(paragraphs) - CGFloat(index) * 15)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                        string: line, attributes: [.font: NSFont.systemFont(ofSize: 12)]
                    )), context)
                }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    @discardableResult
    private func openPDF(_ document: PDFDocument, options: [PDFDocumentWriteOption: Any] = [:]) throws -> TabState {
        let url = folder.appendingPathComponent("Garden.pdf")
        XCTAssertTrue(document.write(to: url, withOptions: options))
        session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        return try XCTUnwrap(session.activeTab)
    }

    /// Opens the translation as the menu does, and lets it start as its view would.
    private func translate() throws -> (tab: TabState, translation: PDFTranslation) {
        session.translateActiveDocument()
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(tab.kind, .translation)
        session.refreshTranslation(tab.id)
        return (tab, session.translation(for: tab))
    }

    private func wait(_ message: String = "", file: StaticString = #filePath, line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), message, file: file, line: line)
    }

    private func text(_ page: Int, _ number: Int) -> String { paragraph(page, number).joined(separator: " ") }

    // MARK: - Pages

    func testTranslatesTheOpenPageFirstAndStopsNearby() async throws {
        let pdf = try openPDF(pdf(pages: 12))
        session.updateTabPDFPosition(tabID: pdf.id, pageIndex: 5, zoomScale: 1)
        let (tab, translation) = try translate()
        XCTAssertEqual(tab.title, "Garden.pdf (Translation)")
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages.keys.sorted(), [5, 6, 7])
        XCTAssertEqual(translator.asked.first, text(6, 1))
        XCTAssertEqual(translation.pages[5]?.status, .translated)
        XCTAssertEqual(translation.pages[5]?.paragraphs.map(\.text), (1...4).map { "[es] \(text(6, $0))" })

        translation.didShow(top: 0, pages: [0])
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages.keys.sorted(), [0, 1, 2, 5, 6, 7])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix("db.") }, ["Garden.pdf"])
    }

    func testSavedTranslationsAreReusedAndOnlyAChangedParagraphIsSentAgain() async throws {
        try openPDF(pdf(pages: 1))
        var (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        XCTAssertEqual(translator.asked.count, 4)

        session.closeTab(tab.id)
        XCTAssertNil(session.translations[tab.id])
        (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        XCTAssertEqual(translator.asked.count, 4)

        // Another app saves the file while only the translation is open.
        session.closeTab(try XCTUnwrap(session.tabs.first { $0.kind == .pdf }).id)
        session.refreshTranslation(tab.id)
        let changed = "Basil is new here and it wants a warm and quiet corner, with water"
        XCTAssertTrue(try pdf(pages: 1, changing: changed).write(to: folder.appendingPathComponent("Garden.pdf")))
        session.checkForExternalDocumentChange(tab.id)
        try await wait { !translation.isWorking }
        XCTAssertEqual(translator.asked.count, 5)
        XCTAssertTrue(try XCTUnwrap(translation.pages[0]).paragraphs[1].text.hasPrefix("[es] Basil is new here"))

        coordinator.clearSavedTranslations()
        session.closeTab(tab.id)
        session.openFile(folder.appendingPathComponent("Garden.pdf"), inNewTab: true, allowOutsideWorkspacePrompt: false)
        (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        XCTAssertEqual(translator.asked.count, 9)
    }

    func testAnotherLanguageStartsOverAndTheChoiceIsKept() async throws {
        try openPDF(pdf(pages: 1))
        let (_, translation) = try translate()
        try await wait { !translation.isWorking }
        coordinator.setTranslationTarget(.init(identifier: "fr"))
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages[0]?.paragraphs.first?.text, "[fr] \(text(1, 1))")
        XCTAssertEqual(try store.fetchSettings().translationLanguageID, "fr")

        coordinator.setTranslationTarget(.init(identifier: "en-GB"))
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages[0]?.paragraphs.first?.text, text(1, 1))
        guard case .original = translation.pages[0]?.status else { return XCTFail("\(String(describing: translation.pages[0]))") }
        XCTAssertEqual(translator.asked.count, 8)
    }

    func testClosingTheTabStopsTheWork() async throws {
        translator.set(delay: .milliseconds(200))
        try openPDF(pdf(pages: 5))
        let (tab, translation) = try translate()
        try await wait { !translator.asked.isEmpty }
        let asked = translator.asked.count
        session.closeTab(tab.id)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(translator.asked.count, asked)
        XCTAssertFalse(translation.isWorking)
        XCTAssertTrue(translation.pages.isEmpty)
        XCTAssertEqual(try store.db.query("SELECT COUNT(*) FROM translation_cache;") { $0.int(at: 0) }, [0])
    }

    func testTheAISwitchHidesAndStopsIt() async throws {
        translator.set(delay: .milliseconds(100))
        try openPDF(pdf(pages: 3))
        XCTAssertTrue(session.canTranslate)
        let (tab, translation) = try translate()
        try await wait { !translator.asked.isEmpty }
        coordinator.setAIEnabled(false)
        XCTAssertEqual(translation.problem, .aiIsOff)
        XCTAssertTrue(translation.pages.isEmpty)
        let asked = translator.asked.count
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(translator.asked.count, asked)
        XCTAssertFalse(translation.isWorking)

        session.selectTab(try XCTUnwrap(session.tabs.first { $0.kind == .pdf }).id)
        XCTAssertFalse(session.canTranslate)
        session.translateActiveDocument()
        XCTAssertEqual(session.activeTab?.kind, .pdf)
        do {
            _ = try await coordinator.aiGatekeeper.translate(["Hello"], from: .init(identifier: "en"), to: .init(identifier: "es"))
            XCTFail("the gatekeeper let it through")
        } catch { XCTAssertEqual(error as? AIServiceError, .aiDisabledByUser) }

        coordinator.setAIEnabled(true)
        try await wait { translation.pages[2]?.status == .translated }
        XCTAssertEqual(session.tabs.filter { $0.id == tab.id }.count, 1)
    }

    func testALanguageThatIsMissingOrUnknownToApple() async throws {
        translator.set(.needsDownload)
        try openPDF(pdf(pages: 1))
        let (_, translation) = try translate()
        try await wait { !translation.isWorking }
        guard case .needsDownload(let language) = translation.pages[0]?.status else { return XCTFail() }
        XCTAssertEqual(language.languageCode, "en")
        XCTAssertTrue(translator.asked.isEmpty)

        translator.set(.unsupported)
        translation.retry()
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages[0]?.status, .original("Apple can't translate English into Spanish."))

        translator.set(.ready)
        coordinator.setTranslationTarget(.init(identifier: "fr"))
        try await wait { translation.pages[0]?.status == .translated }
    }

    // MARK: - Locked PDFs

    func testALockedPDFStartsOnceItIsUnlocked() async throws {
        let pdf = try openPDF(pdf(pages: 1), options: [.userPasswordOption: "open", .ownerPasswordOption: "own"])
        let (tab, translation) = try translate()
        XCTAssertEqual(translation.problem, .locked)
        XCTAssertTrue(try XCTUnwrap(session.pdfDocuments[pdf.id]).unlock(withPassword: "own"))
        session.pdfRevisions[pdf.id, default: 0] += 1
        session.refreshTranslation(tab.id)
        XCTAssertNil(translation.problem)
        try await wait { translation.pages[0]?.status == .translated }

        session.closeTab(pdf.id)
        session.refreshTranslation(tab.id)
        XCTAssertNil(translation.problem, "what was unlocked stays readable")
    }

    func testAPDFThatForbidsCopyingSaysSo() throws {
        try openPDF(pdf(pages: 1), options: [
            .ownerPasswordOption: "own", .userPasswordOption: "",
            .accessPermissionsOption: PDFAccessPermissions.allowsHighQualityPrinting.rawValue
        ])
        let (_, translation) = try translate()
        XCTAssertEqual(translation.problem, .copyingNotAllowed)
        XCTAssertFalse(translation.isWorking)
    }

    // MARK: - The tab

    func testOneTabForEachPDF() async throws {
        let pdf = try openPDF(pdf(pages: 3))
        let (tab, translation) = try translate()
        translation.scrollTarget = nil
        session.selectTab(pdf.id)
        session.updateTabPDFPosition(tabID: pdf.id, pageIndex: 2, zoomScale: 1)
        session.translateActiveDocument()
        XCTAssertEqual(session.activeTab?.id, tab.id)
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertEqual(translation.scrollTarget, 2)
        XCTAssertFalse(session.isDocumentDirty(tab.id))
    }

    func testComesBackAfterARelaunchAndFromReopenClosed() async throws {
        try openPDF(pdf(pages: 6))
        let (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        session.translationDidShow(top: 3, pages: [3], in: tab.id)
        session.persistTabsAndUI()
        translation.stop()

        try start(with: WorkspaceStore(databaseURL: folder.appendingPathComponent("db.sqlite")))
        let restored = try XCTUnwrap(session.tabs.first { $0.kind == .translation })
        XCTAssertEqual(restored.filePath, tab.filePath)
        XCTAssertEqual(restored.pdfPageIndex, 3)
        XCTAssertEqual(session.translation(for: restored).scrollTarget, 3)

        session.closeTab(restored.id)
        XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session))
        let reopened = try XCTUnwrap(session.tabs.first { $0.kind == .translation })
        XCTAssertEqual(reopened.translatedPath, folder.appendingPathComponent("Garden.pdf").path)
        XCTAssertEqual(reopened.title, "Garden.pdf (Translation)")
    }

    func testFollowsARenameAndNoticesADeletedPDF() async throws {
        let pdf = try openPDF(pdf(pages: 1))
        let (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        let renamed = try session.renameSidebarItem(at: pdf.fileURL, to: "Beds.pdf").get()
        let moved = try XCTUnwrap(session.tabs.first { $0.id == tab.id })
        XCTAssertEqual(moved.translatedPath, renamed.path)
        XCTAssertEqual(moved.title, "Beds.pdf (Translation)")
        session.refreshTranslation(tab.id)
        try await wait { !translation.isWorking }
        XCTAssertNil(translation.problem)
        XCTAssertEqual(translator.asked.count, 4)

        session.closeTab(pdf.id)
        try FileManager.default.removeItem(at: renamed)
        session.checkForExternalDocumentChange(tab.id)
        XCTAssertEqual(translation.problem, .missing)
    }

    // MARK: - Saving

    func testSavesEveryPageOnlyWhenAsked() async throws {
        try openPDF(pdf(pages: 8, paragraphs: 2))
        let (tab, translation) = try translate()
        try await wait { !translation.isWorking }
        XCTAssertEqual(translation.pages.count, 3)
        let destination = folder.appendingPathComponent("Out.md")
        session.onRequestSaveAsURL = { _ in nil }
        session.saveTranslation(tab.id)
        XCTAssertNil(translation.saveProgress)

        session.onRequestSaveAsURL = { _ in destination }
        session.saveTranslation(tab.id)
        XCTAssertEqual(translation.saveProgress, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        try await wait { translation.saveProgress == nil }
        let markdown = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertTrue(markdown.hasPrefix("# Garden\n\n*Machine translation into Spanish by Apple."), markdown)
        XCTAssertEqual(markdown.components(separatedBy: "## Page ").count, 9)
        XCTAssertTrue(markdown.contains("## Page 8\n\n[es] \(text(8, 1))\n\n[es] \(text(8, 2))\n"))
        XCTAssertEqual(translator.asked.count, 16)
    }

    func testSavingCanBeCanceledAndNeverWritesHalfATranslation() async throws {
        translator.set(delay: .milliseconds(100))
        try openPDF(pdf(pages: 6))
        let (tab, translation) = try translate()
        let destination = folder.appendingPathComponent("Out.md")
        session.onRequestSaveAsURL = { _ in destination }
        session.saveTranslation(tab.id)
        translation.cancelSave()
        try await wait { !translation.isWorking }
        XCTAssertLessThanOrEqual(translation.pages.count, 3)

        translator.set(.needsDownload)
        session.saveTranslation(tab.id)
        try await wait { translation.saveProgress == nil }
        XCTAssertEqual(session.statusMessage, "Not saved. Page 4 could not be translated.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testALanguageIsOfferedOnceUnderItsPlainName() {
        let plain = ["es-MX", "es", "es-CL"].map { PDFTranslation.withoutRegion(.init(identifier: $0)) }
        XCTAssertEqual(Set(plain).count, 1)
        let simplified = Locale.Language(identifier: "zh"), traditional = Locale.Language(identifier: "zh-HK")
        XCTAssertFalse(PDFTranslation.isSame(simplified, traditional))
        XCTAssertNotEqual(PDFTranslation.name(of: simplified), PDFTranslation.name(of: traditional))
        XCTAssertEqual(PDFTranslation.name(of: .init(identifier: "es-MX")), PDFTranslation.name(of: .init(identifier: "es")))
    }

    func testMarkdownKeepsTheTextAsItWas() {
        XCTAssertEqual(TranslationMarkdown.escape("# 5 * 3 < x_1 $y$"), "\\# 5 \\* 3 \\< x\\_1 \\$y\\$")
        XCTAssertEqual(TranslationMarkdown.escape("1. Water\nthe roses"), "1\\. Water the roses")
        XCTAssertEqual(TranslationMarkdown.escape("- 3.5 liters"), "\\- 3.5 liters")
        XCTAssertEqual(TranslationMarkdown.escape("3.5 liters"), "3.5 liters")
    }

    func testMarkdownHasTheHeadingsAndListsOfThePDF() {
        func item(_ marker: String, _ text: String) -> PDFTranslation.Paragraph {
            .init(text: text, style: .listItem(marker: marker), top: .zero)
        }
        let text = TranslationMarkdown.text(title: "Garden", language: "Spanish", pages: [[
            .init(text: "Riego", style: .heading(level: 1), top: .zero), .init(text: "2. Nota", top: .zero),
            item("•", "Regadera"), item("•", "Abono"), .init(text: "Notas en C #", style: .heading(level: 2), top: .zero),
            item("4.", "Llena"), item("5)", "Aprieta"), item("(6)", "Riega")
        ]])
        XCTAssertEqual(text.components(separatedBy: "## Page 1\n\n").last, """
            ### Riego

            2\\. Nota

            - Regadera
            - Abono

            #### Notas en C \\#

            4. Llena
            5) Aprieta
            6. Riega

            """)
    }

    func testHeadingsAndListsKeepTheirStyleWhenReused() async throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        for (text, y, size) in [
            ("Watering", 700, 22), ("Tomatoes like a deep watering twice a week, early in the day, before", 660, 11),
            ("the sun is high enough to dry the leaves.", 646, 11), ("• Bring a can", 616, 11), ("• Bring a hat", 600, 11)
        ] as [(String, CGFloat, CGFloat)] {
            context.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [.font: NSFont.systemFont(ofSize: size)]
            )), context)
        }
        context.endPDFPage()
        context.closePDF()
        try openPDF(XCTUnwrap(PDFDocument(data: data as Data)))
        for _ in 0..<2 {
            let (tab, translation) = try translate()
            try await wait { !translation.isWorking }
            let found = try XCTUnwrap(translation.pages[0]).paragraphs
            XCTAssertEqual(found.map(\.style), [.heading(level: 1), .body, .listItem(marker: "•"), .listItem(marker: "•")])
            XCTAssertEqual(found.last?.text, "[es] Bring a hat")
            session.closeTab(tab.id)
        }
        XCTAssertEqual(translator.asked.count, 4)
    }

    // MARK: - Scrolling together

    func testALineBetweenTwoParagraphsStaysBetweenThem() {
        // Page top, two paragraphs, next page. The top line is a quarter of the way from the first paragraph to the second.
        let pdf: [CGFloat] = [-150, -50, 150, 600], list: [CGFloat] = [-500, -100, 300, 900]
        XCTAssertEqual(PDFTranslation.distance(for: list, toMatch: pdf), 0)
        XCTAssertEqual(PDFTranslation.distance(for: list.map { $0 + 30 }, toMatch: pdf), 30)
        XCTAssertEqual(PDFTranslation.distance(for: pdf, toMatch: [20, 100, 200, 300]), -170, "pulled past the start")
        XCTAssertEqual(PDFTranslation.distance(for: pdf, toMatch: [-400, -300, -200, -100]), 600, "pulled past the end")
        XCTAssertNil(PDFTranslation.distance(for: pdf, toMatch: [0, 100]))
    }

    func testOnlyParagraphsFarFromTheirOriginalShiftThePage() {
        let near = PDFTranslation.placesToMatch(pdf: [-100, 50, 200, 700], list: [-90, 90, 240, 710])
        XCTAssertEqual(near.pdf, [-100, 700])
        XCTAssertEqual(near.list, [-90, 710])
        let far = PDFTranslation.placesToMatch(pdf: [-100, 50, 200, 700], list: [-100, 60, 400, 1200])
        XCTAssertEqual(far.pdf, [-100, 200, 700])
        XCTAssertEqual(far.list, [-100, 400, 1200])
    }

    func testBothSidesScrollSmoothlyTogether() async throws {
        let (window, pdf, tab, translation) = try await showSideBySide(pages: 8)
        defer { window.close() }
        let view = try XCTUnwrap(session.visiblePDFView(for: tab))
        let pdfScroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let listScroll = try XCTUnwrap(scrollViews(in: window).first { $0 !== pdfScroll && $0.frame.height > 300 })
        let listStart = listScroll.contentView.bounds.origin.y
        let sheet = view.span(ofPage: 0).end - view.span(ofPage: 0).top
        func listDepth() -> CGFloat { listScroll.contentView.bounds.origin.y - listStart }
        func pdfDepth() -> CGFloat { -view.span(ofPage: 0).top }
        func settle() async throws { try await Task.sleep(for: .milliseconds(600)) }
        /// Scrolls by hand in small steps and returns how far the other side went in each, before it is drawn again.
        func scroll(_ side: NSScrollView, by step: CGFloat, times: Int, other: () -> CGFloat) async throws -> [CGFloat] {
            var moves: [CGFloat] = []
            for _ in 0..<times {
                let before = other()
                side.scrollDown(by: step)
                NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: side)
                moves.append(other() - before)
                try await Task.sleep(for: .milliseconds(16))
            }
            return moves
        }
        func assertSmooth(_ moves: [CGFloat], down: Bool = true, _ message: String, line: UInt = #line) {
            let ahead = moves.map { down ? $0 : -$0 }
            XCTAssertGreaterThanOrEqual(ahead.min() ?? -1, -0.6, "\(message) went back", line: line)
            XCTAssertLessThan(ahead.max() ?? .infinity, 45, "\(message) jumped", line: line)
            XCTAssertLessThan(ahead.filter { $0 < 0.5 }.count, moves.count / 10, "\(message) stood still", line: line)
        }

        // The reader scrolls the PDF through three pages.
        assertSmooth(try await scroll(pdfScroll, by: 12, times: 200, other: listDepth), "The translation")
        let place = pdfDepth()
        try await settle()
        XCTAssertEqual(pdfDepth(), place, accuracy: 0.5, "the list pushed the PDF back")
        XCTAssertGreaterThan(translation.topPage, 1)
        XCTAssertEqual(translation.topPage, view.pageIndexAtTop)

        // The reader takes over on the other side, and goes back up.
        assertSmooth(try await scroll(listScroll, by: 12, times: 120, other: pdfDepth), "The PDF")
        assertSmooth(try await scroll(listScroll, by: -12, times: 120, other: pdfDepth), down: false, "The PDF")
        let resting = listDepth()
        try await settle()
        XCTAssertEqual(listDepth(), resting, accuracy: 0.5, "the PDF pushed the list back")

        // A page that starts at the top of one side starts at the top of the other.
        listScroll.scrollDown(by: translation.endSpaces.top + 3 * sheet - listDepth())
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: listScroll)
        try await settle()
        XCTAssertEqual(view.span(ofPage: 3).top, 0, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(session.tabs.first { $0.id == pdf.id }).pdfPageIndex, view.document?.index(for: try XCTUnwrap(view.currentPage)))

        // At its end the PDF can't follow any further. Going back up from there doesn't make the list jump.
        listScroll.scrollDown(by: 100_000)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: listScroll)
        try await settle()
        assertSmooth(try await scroll(pdfScroll, by: -12, times: 60, other: listDepth), down: false, "The translation")

        // Page jumps and keys in the PDF are followed too. macOS 26 rests a page lower after a jump.
        session.selectTab(pdf.id)
        session.goToPDFPage(1)
        try await settle()
        XCTAssertEqual(listDepth(), sheet, accuracy: 120)
        XCTAssertEqual(try XCTUnwrap(translation.gap), 0, accuracy: 0.5, "the two sides rest at different places")
        let jumped = listDepth()
        view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        )))
        try await settle()
        XCTAssertGreaterThan(listDepth(), jumped + 100)

        // Unlinked, each stays where it is.
        translation.isLinked = false
        let list = listDepth()
        _ = try await scroll(pdfScroll, by: 40, times: 20, other: listDepth)
        try await settle()
        XCTAssertEqual(listDepth(), list, accuracy: 0.5)
    }

    private func listPlaces(in window: NSWindow) throws -> TranslationPlaces {
        func anchors(in view: NSView) -> [TranslationPlaces.Anchor] {
            ((view as? TranslationPlaces.Anchor).map { [$0] } ?? []) + view.subviews.flatMap(anchors)
        }
        return try XCTUnwrap(anchors(in: try XCTUnwrap(window.contentView)).first?.places)
    }

    /// Scrolls the way macOS reports it. A PDF waits for a real trackpad once a swipe begins, so it gets a mouse wheel.
    private func turnWheel(over scroll: NSScrollView, by step: Int32, times: Int, isTrackpad: Bool) async throws {
        func send(_ step: Int32, phase: Int64) throws {
            let event = try XCTUnwrap(CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0
            ))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        }
        if isTrackpad { try send(step, phase: 1) }
        for _ in 0..<times {
            try send(step, phase: isTrackpad ? 2 : 0)
            try await Task.sleep(for: .milliseconds(10))
        }
        if isTrackpad { try send(0, phase: 4) }
        // A list pulled past its end springs back first.
        try await Task.sleep(for: .milliseconds(700))
    }

    /// Either end used to leave a shift behind, because the PDF's own report of being moved counted as the reader's.
    func testReachingEitherEndLeavesNoShiftBehind() async throws {
        let (window, _, tab, translation) = try await showSideBySide(pages: 4)
        defer { window.close() }
        let view = try XCTUnwrap(session.visiblePDFView(for: tab))
        let pdf = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let list = try XCTUnwrap(scrollViews(in: window).first { $0 !== pdf && $0.frame.height > 300 })
        let places = try listPlaces(in: window)
        for (side, scroll) in [(PDFTranslation.Side.translation, list), (.pdf, pdf)] {
            for (step, times, place) in [
                (Int32(-120), 40, "at the end"), (40, 12, "back up from the end"), (120, 40, "at the start"), (-40, 12, "down from the start")
            ] {
                try await turnWheel(over: scroll, by: step, times: times, isTrackpad: side == .translation)
                let page = try XCTUnwrap(places.pageAtTop)
                let top = try XCTUnwrap(places.distances(ofPage: page, paragraphs: [])?.first)
                XCTAssertEqual(top, view.span(ofPage: page).top, accuracy: 1.5, "\(place), moving the \(side)")
                XCTAssertEqual(translation.leader, side, place)
            }
        }
    }

    /// Text that fits stays beside its original everywhere on screen, not only at the top line.
    func testEveryParagraphOnScreenStaysBesideItsOriginal() async throws {
        let (window, pdf, tab, translation) = try await showSideBySide(pages: 6)
        defer { window.close() }
        let view = try XCTUnwrap(session.visiblePDFView(for: tab))
        let pdfScroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let places = try listPlaces(in: window)
        XCTAssertEqual(view.topInset, places.topLine, "the PDF rests higher than its translation")

        func checkWhileScrolling(_ message: String, line: UInt = #line) async throws {
            var compared = 0
            for _ in 0..<12 {
                pdfScroll.scrollDown(by: 130)
                try await Task.sleep(for: .milliseconds(150))
                for page in places.visiblePages {
                    let starts = translation.paragraphStarts(onPage: page), span = view.span(ofPage: page)
                    guard let height = span.height, let list = places.distances(ofPage: page, paragraphs: starts.map(\.paragraph)),
                          list.count == starts.count + 2 else { continue }
                    let originals = [span.top] + starts.map { span.top + $0.start * height } + [span.end]
                    for (original, translated) in zip(originals, list) where original > -40 && original < view.bounds.height - view.topInset {
                        compared += 1
                        XCTAssertEqual(translated, original, accuracy: 10, "\(message), page \(page + 1)", line: line)
                    }
                }
            }
            XCTAssertGreaterThan(compared, 30, message, line: line)
        }
        try await checkWhileScrolling("side by side")

        // The PDF grows with the pane. A translated page stops at a width that is easy to read.
        window.setContentSize(CGSize(width: 2100, height: 860))
        session.goToPDFPage(0)
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertGreaterThan(view.bounds.width, 800)
        try await checkWhileScrolling("in a wide window")

        // Without the translation the PDF rests below its own controls again.
        session.closeSplitPane(try XCTUnwrap(session.panes.first { $0.tabID == tab.id }).id)
        session.selectTab(pdf.id)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertLessThan(try XCTUnwrap(session.registeredPDFView(for: pdf.id)).topInset, places.topLine)
    }

    /// Larger text can't fit beside a crowded page, so the list runs ahead there without jumping.
    func testACrowdedPageScrollsSmoothlyAndItsNextPageStartsLevel() async throws {
        let (window, _, tab, translation) = try await showSideBySide(pages: 4, paragraphs: 16)
        defer { window.close() }
        let view = try XCTUnwrap(session.visiblePDFView(for: tab))
        let pdfScroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let listScroll = try XCTUnwrap(scrollViews(in: window).first { $0 !== pdfScroll && $0.frame.height > 300 })
        let page = view.span(ofPage: 0).end - view.span(ofPage: 0).top
        let start = listScroll.contentView.bounds.minY
        var moves: [CGFloat] = []
        for _ in 0..<Int(page / 10) {
            let before = listScroll.contentView.bounds.minY
            pdfScroll.scrollDown(by: 10)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: pdfScroll)
            moves.append(listScroll.contentView.bounds.minY - before)
            try await Task.sleep(for: .milliseconds(16))
        }
        XCTAssertGreaterThan(listScroll.contentView.bounds.minY - start, page + 50, "this page was meant to be too crowded")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(moves.min()), -0.6)
        XCTAssertLessThan(try XCTUnwrap(moves.max()), 45)
        pdfScroll.scrollDown(by: view.span(ofPage: 1).top)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(translation.topPage, 1)
        XCTAssertEqual(try XCTUnwrap(translation.gap), 0, accuracy: 1)
    }

    func testAPDFOpenedBesideATranslationComesToItsPlace() async throws {
        let (window, pdf, tab, translation) = try await showSideBySide(pages: 8)
        defer { window.close() }
        session.closeSplitPane(try XCTUnwrap(session.panes.first { $0.tabID == pdf.id }).id)
        session.selectTab(tab.id)
        try await wait("the PDF is still on screen") { session.visiblePDFView(for: tab) == nil }
        try await Task.sleep(for: .milliseconds(400))
        let list = try XCTUnwrap(scrollViews(in: window).first { $0.frame.height > 300 })
        list.scrollDown(by: 3500)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: list)
        try await Task.sleep(for: .milliseconds(400))
        let page = translation.topPage
        XCTAssertGreaterThan(page, 1)

        session.splitFocusedPane(withTabID: pdf.id)
        try await wait("the PDF view never appeared") { session.visiblePDFView(for: tab) != nil }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(translation.topPage, page, accuracy: 1, "the narrower list is longer")
        XCTAssertEqual(session.visiblePDFView(for: tab)?.pageIndexAtTop, translation.topPage)
    }

    func testAShortPageStaysAsTallAsThePDFPage() async throws {
        let (window, _, tab, translation) = try await showSideBySide(pages: 4, paragraphs: 1)
        defer { window.close() }
        XCTAssertEqual(translation.heightToWidth(ofPage: 0), 792.0 / 612, accuracy: 0.01)
        let view = try XCTUnwrap(session.visiblePDFView(for: tab))
        let pdfScroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
        let listScroll = try XCTUnwrap(scrollViews(in: window).first { $0 !== pdfScroll && $0.frame.height > 300 })
        let top = listScroll.contentView.bounds.origin.y
        func scrollList(to depth: CGFloat) async throws {
            listScroll.contentView.scroll(to: CGPoint(x: 0, y: top + depth))
            listScroll.reflectScrolledClipView(listScroll.contentView)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: listScroll)
            try await Task.sleep(for: .milliseconds(600))
        }

        // The one paragraph is long past, but this is still the first page on both sides.
        try await scrollList(to: 400)
        XCTAssertEqual(translation.topPage, 0)
        XCTAssertEqual(view.pageIndexAtTop, 0)

        // The next page starts as far down as in the PDF, counted from the space above the first one.
        let page = view.span(ofPage: 0)
        try await scrollList(to: translation.endSpaces.top + page.end - page.top + 2)
        XCTAssertEqual(translation.topPage, 1)
    }

    func testParagraphsLineUpUnlessTheyGoBackUpThePage() {
        XCTAssertEqual(PDFTranslation.inOrder([0.1, 0.3, 0.302, 0.6]).map(\.paragraph), [0, 1, 3], "a table row counts once")
        XCTAssertTrue(PDFTranslation.inOrder([0.1, 0.5, 0.1, 0.5]).isEmpty, "two columns")
    }

    func testEveryPageLayoutHasItsPagesInOrder() throws {
        let view = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 700, height: 500))
        view.document = try pdf(pages: 6)
        for layout in [PDFDisplayMode.singlePageContinuous, .twoUpContinuous] {
            view.displayMode = layout
            view.scaleFactor = 0.8
            view.layoutDocumentView()
            let spans = (0..<6).map { view.span(ofPage: $0) }
            for (span, next) in zip(spans, spans.dropFirst()) {
                XCTAssertGreaterThan(span.end, span.top + 100)
                XCTAssertEqual(span.end, next.top, accuracy: 0.5, "a hole or an overlap between two pages")
            }
            for page in 0..<5 {
                let scroll = try XCTUnwrap(view.documentView?.enclosingScrollView)
                scroll.scrollDown(by: view.span(ofPage: page).top + 20)
                XCTAssertEqual(view.span(ofPage: page).top, -20, accuracy: 1)
                XCTAssertEqual(view.pageIndexAtTop, page)
            }
        }
        view.displayMode = .singlePage
        view.bringIntoLayout(try XCTUnwrap(view.document?.page(at: 4)))
        XCTAssertEqual(view.pageIndexAtTop, 4)
    }

    /// The app's own window content in a window that is never seen.
    private func showSideBySide(
        pages: Int, paragraphs: Int = 4, appearance: NSAppearance.Name = .aqua
    ) async throws -> (NSWindow, TabState, TabState, PDFTranslation) {
        let pdf = try openPDF(pdf(pages: pages, paragraphs: paragraphs))
        session.translateActiveDocument()
        let tab = try XCTUnwrap(session.activeTab)
        session.splitFocusedPane(withTabID: pdf.id)
        XCTAssertTrue(session.isBesideOriginal(tab))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1400, height: 860), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.appearance = NSAppearance(named: appearance)
        let host = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        let translation = session.translation(for: tab)
        try await wait("the page was never translated") { translation.pages[0]?.status == .translated && !translation.isWorking }
        try await wait("the PDF view never appeared") { session.visiblePDFView(for: tab) != nil }
        try await Task.sleep(for: .milliseconds(500))
        return (window, pdf, tab, translation)
    }

    private func scrollViews(in window: NSWindow) -> [NSScrollView] {
        func all(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return window.contentView.map(all) ?? []
    }
}
