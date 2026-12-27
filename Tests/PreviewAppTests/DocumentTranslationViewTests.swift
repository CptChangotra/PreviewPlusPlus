import AppKit
@testable import PreviewAI
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewMarkdown
import SwiftUI
import XCTest

/// Makes every text longer, as most translations are.
private struct LongTranslator: TextTranslator {
    let engine = "long"
    static func ending(_ text: String) -> String { text.count > 60 ? " Y también las rosas del jardín, que crecen junto a la puerta y necesitan agua por la tarde." : "" }
    func languages() async -> [Locale.Language] { ["en", "es"].map(Locale.Language.init(identifier:)) }
    func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness { .ready }
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        texts.map { "★\($0)\(Self.ending($0))" }
    }
    func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]? {
        [TranslationRun("★")] + passage + [TranslationRun(Self.ending(passage.text))]
    }
}

@MainActor
final class DocumentTranslationViewTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var window: NSWindow?

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DocView-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        coordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: folder.appendingPathComponent("db.sqlite")))
        coordinator.aiGatekeeper.registerTranslator(LongTranslator())
        coordinator.setAIEnabled(true)
        coordinator.setTranslationTarget(.init(identifier: "es"))
        session = coordinator.session(for: coordinator.createWorkspace(name: "Garden", color: .ocean, rootURL: folder).id)
    }

    override func tearDown() async throws {
        window?.close()
        for translation in session.documentTranslations.values { translation.stop() }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Samples

    private func sentence(_ number: Int) -> String {
        "Note \(number) is about the garden, where the tomatoes need water every morning before the sun gets too hot for them."
    }

    private func note(sections: Int) -> String {
        (1...sections).map { number in
            var text = "## Part \(number)\n\n\(sentence(number)) \(sentence(number + 1000))\n\n- Bring a **can** of water\n- Bring a hat"
            if number % 5 == 0 { text += "\n\n```\nlet water = \(number)\nlet sun = 2\nlet rose = 3\n```" }
            if number % 7 == 0 { text += "\n\n| Plant | Water |\n| --- | --- |\n| Tomato \(number) | Every day |\n| Rose | Every week |" }
            return text
        }.joined(separator: "\n\n") + "\n"
    }

    private func plain(_ paragraphs: Int) -> String {
        (1...paragraphs).map { $0 % 4 == 0 ? "\(sentence($0)) \(sentence($0 + 1000)) \(sentence($0 + 2000))" : sentence($0) }.joined(separator: "\n\n")
    }

    private func write(_ name: String, _ text: String) throws {
        let url = folder.appendingPathComponent(name)
        guard url.pathExtension == "rtf" else { return try Data(text.utf8).write(to: url) }
        let rich = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Georgia", size: 15)!])
        try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [
            .documentType: NSAttributedString.DocumentType.rtf, .leftMargin: 99
        ]).write(to: url)
    }

    @discardableResult
    private func open(_ name: String) throws -> TabState {
        session.openFile(folder.appendingPathComponent(name), inNewTab: true, allowOutsideWorkspacePrompt: false)
        return try XCTUnwrap(session.activeTab)
    }

    private func translate() throws -> (tab: TabState, translation: DocumentTranslation) {
        XCTAssertTrue(session.canTranslate)
        session.translateActiveDocument()
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(tab.kind, .translation)
        session.refreshTranslation(tab.id)
        return (tab, session.documentTranslation(for: tab))
    }

    private func wait(_ message: String = "", line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), message, line: line)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }

    /// The app's own window content in a window that is never seen.
    private func showWindow(width: CGFloat = 1400) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 860), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: WorkspaceWindowView(session: session).environment(coordinator))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        self.window = window
    }

    private struct Pair {
        let original: PassageText, shown: PassageText
        let translation: DocumentTranslation
        let tab: TabState, originalTab: TabState
        @MainActor func scroll(_ text: PassageText) -> NSScrollView { text.view.enclosingScrollView! }
    }

    private func pair(_ original: TabState, _ tab: TabState, _ translation: DocumentTranslation) throws -> Pair {
        let places = translation.places
        return Pair(
            original: PassageText(view: try XCTUnwrap(session.visibleOriginalText(for: tab)), count: places.count) { places[$0].original.location },
            shown: PassageText(view: try XCTUnwrap(translation.controller.vimTextView), count: places.count) { places[$0].shown.location },
            translation: translation, tab: tab, originalTab: original
        )
    }

    private func showSideBySide(_ name: String, _ text: String) async throws -> Pair {
        try write(name, text)
        let original = try open(name)
        let (tab, translation) = try translate()
        session.splitFocusedPane(withTabID: original.id)
        XCTAssertTrue(session.isBesideOriginal(tab))
        showWindow()
        try await wait("never settled") {
            translation.status == .translated && translation.settledRevision == translation.revision && session.visibleOriginalText(for: tab) != nil
        }
        // Everything, so its length stays put while the test measures.
        translation.save { _ in }
        try await wait("never finished") { translation.translatedCount == translation.places.count && translation.settledRevision == translation.revision }
        try await settle()
        return try pair(original, tab, translation)
    }

    private func scrollBy(_ step: CGFloat, times: Int, _ side: PassageText, watching other: PassageText) async throws -> [CGFloat] {
        var moves: [CGFloat] = []
        for _ in 0..<times {
            let before = other.y
            side.view.enclosingScrollView!.scrollDown(by: step)
            moves.append(other.y - before)
            try await Task.sleep(for: .milliseconds(8))
        }
        return moves
    }

    private func assertSmooth(_ moves: [CGFloat], down: Bool = true, _ message: String, line: UInt = #line) {
        let ahead = moves.map { down ? $0 : -$0 }
        XCTAssertGreaterThanOrEqual(ahead.min() ?? -1, -0.6, "\(message) went back", line: line)
        XCTAssertLessThan(ahead.max() ?? .infinity, 60, "\(message) jumped", line: line)
        XCTAssertLessThan(ahead.filter { $0 < 0.5 }.count, max(2, moves.count / 6), "\(message) stood still", line: line)
    }

    /// The passage at the line that both sides share, and how far apart its two places are.
    private func gap(_ pair: Pair) -> CGFloat {
        let lead = pair.original, limits = lead.limits
        let part = (lead.y - limits.lowerBound) / max(1, limits.upperBound - limits.lowerBound)
        func line(_ text: PassageText) -> CGFloat { text.y + text.inset + part * (text.height - text.inset) }
        let passage = max(0, lead.passage(at: line(lead)))
        let length = lead.top(of: passage + 1) - lead.top(of: passage)
        let done = (line(lead) - lead.top(of: passage)) / max(1, length)
        return pair.shown.top(of: passage) + done * (pair.shown.top(of: passage + 1) - pair.shown.top(of: passage)) - line(pair.shown)
    }

    // MARK: - Scrolling

    func testANoteAndItsTranslationScrollTogether() async throws { try await checkScrolling("Garden.md", note(sections: 60)) }
    func testATextFileAndItsTranslationScrollTogether() async throws { try await checkScrolling("Garden.txt", plain(150)) }
    func testARichTextFileAndItsTranslationScrollTogether() async throws { try await checkScrolling("Garden.rtf", plain(150)) }

    private func checkScrolling(_ name: String, _ text: String) async throws {
        let pair = try await showSideBySide(name, text)
        XCTAssertGreaterThan(abs(pair.shown.limits.upperBound - pair.original.limits.upperBound), 200, "the sides were meant to differ in length")
        XCTAssertEqual(pair.original.y, pair.original.limits.lowerBound, accuracy: 1)
        XCTAssertEqual(pair.shown.y, pair.shown.limits.lowerBound, accuracy: 1)
        XCTAssertEqual(pair.original.inset, pair.shown.inset, accuracy: 0.5, "one side starts lower")

        assertSmooth(try await scrollBy(14, times: 250, pair.original, watching: pair.shown), "The translation")
        XCTAssertEqual(gap(pair), 0, accuracy: 2)
        let rest = pair.original.y
        try await settle()
        XCTAssertEqual(pair.original.y, rest, accuracy: 0.5, "the translation pushed the original back")

        // The reader takes over on the other side, and goes back up.
        assertSmooth(try await scrollBy(14, times: 120, pair.shown, watching: pair.original), "The original")
        assertSmooth(try await scrollBy(-14, times: 120, pair.shown, watching: pair.original), down: false, "The original")

        // Both ends are reached together, and nothing jumps on the way back.
        pair.original.scroll(to: 1_000_000)
        try await settle()
        XCTAssertEqual(pair.original.y, pair.original.limits.upperBound, accuracy: 1)
        XCTAssertEqual(pair.shown.y, pair.shown.limits.upperBound, accuracy: 1)
        assertSmooth(try await scrollBy(-14, times: 60, pair.shown, watching: pair.original), down: false, "The original")
        pair.shown.scroll(to: -1_000_000)
        try await settle()
        XCTAssertEqual(pair.original.y, pair.original.limits.lowerBound, accuracy: 1)

        pair.translation.isLinked = false
        try await settle()
        _ = try await scrollBy(40, times: 20, pair.original, watching: pair.shown)
        XCTAssertEqual(pair.shown.y, pair.shown.limits.lowerBound, accuracy: 1, "moved while unlinked")
        pair.translation.isLinked = true
        try await settle()
        XCTAssertEqual(gap(pair), 0, accuracy: 2)
    }

    func testANoteAndItsTranslationHaveTheSameBlankLinesInEitherMode() async throws {
        let pair = try await showSideBySide("Garden.md", note(sections: 40))
        // From the last line of one passage to the next heading there is nothing but a blank line.
        func room(_ text: PassageText) throws -> CGFloat {
            let string = text.view.string as NSString, layout = try XCTUnwrap(text.view.layoutManager)
            let blank = string.range(of: "\n\n", range: NSRange(location: string.length / 2, length: string.length / 2)).location + 1
            return layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: blank), effectiveRange: nil).height
        }
        var rooms: [CGFloat] = []
        for mode in [MarkdownViewMode.edit, .readOnly, .edit] {
            session.setMarkdownViewMode(mode, for: pair.originalTab.id)
            try await settle()
            pair.original.scroll(to: pair.original.limits.upperBound / 2)
            try await settle()
            rooms.append(try room(pair.original))
            XCTAssertEqual(try room(pair.shown), rooms.last!, accuracy: 0.5, "\(mode)")
            XCTAssertEqual(gap(pair), 0, accuracy: 2, "\(mode)")
        }
        XCTAssertGreaterThan(rooms[0], rooms[1] + 5, "the modes were meant to differ")
    }

    func testTypingInTheOriginalKeepsItStillAndUpdatesTheTranslation() async throws {
        let pair = try await showSideBySide("Garden.md", note(sections: 40))
        // The translation was moved last, so it would lead.
        _ = try await scrollBy(20, times: 60, pair.shown, watching: pair.original)
        try await settle()
        let view = pair.original.view, visible = pair.original.visiblePassages
        view.setSelectedRange(NSRange(location: pair.original.start((visible.lowerBound + visible.upperBound) / 2), length: 0))
        try await settle()
        let place = pair.original.y
        view.insertText("The new gate squeaks a lot. ", replacementRange: view.selectedRange())
        try await wait("the edit was never translated") { pair.translation.text.contains("The new gate squeaks a lot.") }
        try await wait("the edit was never shown") {
            pair.translation.status == .translated && pair.translation.settledRevision == pair.translation.revision
        }
        try await settle()
        XCTAssertTrue(pair.shown.view.string.contains("The new gate squeaks a lot."))
        XCTAssertEqual(pair.original.y, place, accuracy: 0.5)
    }

    func testAChangeOfFontInTheOriginalReachesTheTranslation() async throws {
        let pair = try await showSideBySide("Garden.rtf", plain(20))
        let storage = try XCTUnwrap(pair.original.view.textStorage), document = try XCTUnwrap(session.rtfDocuments[pair.originalTab.id])
        let big = try XCTUnwrap(NSFont(name: "Georgia", size: 30))
        storage.addAttribute(.font, value: big, range: pair.translation.places[1].original)
        session.didEditRTF(document, for: pair.originalTab.id)
        try await wait("the new font never came") {
            guard pair.translation.status == .translated, let shown = pair.shown.view.textStorage else { return false }
            return shown.attribute(.font, at: pair.translation.places[1].shown.location + 3, effectiveRange: nil) as? NSFont == big
        }
        XCTAssertNotEqual(pair.shown.view.textStorage?.attribute(.font, at: 3, effectiveRange: nil) as? NSFont, big)
    }

    // MARK: - Places

    func testATranslationOpensAtThePlaceBeingRead() async throws {
        for name in ["Garden.md", "Garden.txt", "Garden.rtf"] {
            try write(name, name.hasSuffix("md") ? note(sections: 60) : plain(150))
            let original = try open(name)
            if window == nil { showWindow(width: 900) }
            try await wait("\(name) never appeared") { session.markdownControllers[original.id]?.textView?.window != nil }
            try await settle()
            let view = try XCTUnwrap(session.markdownControllers[original.id]?.textView)
            view.enclosingScrollView?.scrollDown(by: 3000)
            try await settle()
            let top = try XCTUnwrap(session.characterAtTop(ofTab: original.id))
            XCTAssertGreaterThan(top, 1000)

            let (tab, translation) = try translate()
            try await wait("\(name) never settled") { translation.status == .translated && translation.settledRevision == translation.revision }
            try await settle()
            XCTAssertEqual(translation.reading.passage, translation.passage(atOriginal: top), accuracy: 1, name)
            let shown = try XCTUnwrap(translation.controller.vimTextView)
            XCTAssertTrue(shown.string.contains("★"), name)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(try XCTUnwrap(session.tabs.first { $0.id == tab.id }).pdfPageIndex, translation.reading.passage, name)

            // Back at the start of the original, the open translation goes there too.
            session.selectTab(original.id)
            try await wait("\(name) never came back") { session.markdownControllers[original.id]?.textView?.window != nil }
            try await settle()
            let again = try XCTUnwrap(session.markdownControllers[original.id]?.textView?.enclosingScrollView)
            again.scrollDown(by: -100_000)
            try await settle()
            session.translateActiveDocument()
            try await wait("\(name) never went to the start") { translation.scrollTarget == nil && translation.settledRevision == translation.revision }
            try await settle()
            XCTAssertEqual(translation.reading.passage, 0, name)
        }
    }

    func testALinkToAHeadingGoesToItsTranslation() async throws {
        try write("Garden.md", note(sections: 60))
        try open("Garden.md")
        let (tab, translation) = try translate()
        showWindow(width: 900)
        try await wait("never settled") { translation.status == .translated && translation.settledRevision == translation.revision }
        session.openLink(.init(target: "#part-40", isWikilink: false, openInNewTab: false), inTranslation: tab)
        try await wait("never translated") { translation.scrollTarget == nil && translation.status == .translated }
        try await settle()
        let view = try XCTUnwrap(translation.controller.vimTextView)
        let top = (view.string as NSString).substring(with: translation.places[translation.reading.passage].shown)
        XCTAssertEqual(top, "★Part 40")
    }

    // MARK: - Which files

    func testATranslationIsLightOrDarkLikeItsOriginal() async throws {
        let defaults = UserDefaults.standard, saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(
            saved.merging([DocumentAppearance.markdownKey: DocumentAppearance.alwaysDark.rawValue]) { $1 }, forName: UserDefaults.argumentDomain
        )
        let pair = try await showSideBySide("Garden.md", note(sections: 2))
        for view in [pair.original.view, pair.shown.view] {
            XCTAssertEqual(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
        }
    }

    func testNotesTextAndRichTextCanBeTranslatedButNotWithAIOff() throws {
        for (name, isOK) in [("a.md", true), ("a.txt", true), ("a.rtf", true), ("a.json", false)] {
            try write(name, "{}")
            try open(name)
            XCTAssertEqual(session.canTranslate, isOK, name)
        }
        try open("a.md")
        coordinator.setAIEnabled(false)
        XCTAssertFalse(session.canTranslate)
    }

    func testTheOriginalIsReadFromDiskWhenItHasNoTab() async throws {
        try write("Garden.md", note(sections: 2))
        let original = try open("Garden.md")
        let (tab, translation) = try translate()
        session.closeTab(original.id)
        XCTAssertNil(session.originalTab(for: tab))
        session.refreshTranslation(tab.id)
        try await wait { translation.status == .translated }
        XCTAssertTrue(translation.text.contains("★Part 2"))
        XCTAssertEqual(session.originalStandIn(for: tab).title, "Garden.md")
    }

    // MARK: - Saving

    func testSavingWritesTheSameKindOfFile() async throws {
        for name in ["Garden.md", "Garden.txt", "Garden.rtf"] {
            try write(name, name.hasSuffix("md") ? note(sections: 30) : plain(60))
            try open(name)
            let (tab, translation) = try translate()
            try await wait { translation.status == .translated }
            let destination = folder.appendingPathComponent("Out." + (name as NSString).pathExtension)
            session.onRequestSaveAsURL = { _ in destination }
            session.saveTranslation(tab.id)
            try await wait("\(name) was never saved") { FileManager.default.fileExists(atPath: destination.path) }
            XCTAssertNil(translation.savingProgress)
            if name.hasSuffix("rtf") {
                var attributes: NSDictionary?
                let rich = try NSAttributedString(data: Data(contentsOf: destination), options: [:], documentAttributes: &attributes)
                XCTAssertTrue(rich.string.contains("★Note 60 "))
                XCTAssertEqual((rich.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)?.familyName, "Georgia")
                XCTAssertEqual(attributes?["LeftMargin"] as? Double, 99)
            } else {
                let text = try String(contentsOf: destination, encoding: .utf8)
                XCTAssertEqual(text, translation.text)
                XCTAssertTrue(text.contains(name.hasSuffix("md") ? "## ★Part 30\n" : "★Note 60 "), name)
            }
        }
    }
}
