import AppKit
@testable import PreviewAI
@testable import PreviewApp
@testable import PreviewCore
import Synchronization
import XCTest

/// Marks each text with a star, and remembers what it was asked for.
private final class StarTranslator: TextTranslator {
    let engine = "star"
    private let state = Mutex<(asked: [String], readiness: TranslationReadiness, fails: Bool, refuses: Bool, delay: Duration)>(([], .ready, false, true, .zero))
    var asked: [String] { state.withLock { $0.asked } }
    func set(_ readiness: TranslationReadiness = .ready, fails: Bool = false) {
        state.withLock { $0.readiness = readiness; $0.fails = fails }
    }
    /// Whether some passages fail, and how long each request takes.
    func set(refuses: Bool, delay: Duration = .zero) { state.withLock { $0.refuses = refuses; $0.delay = delay } }
    func languages() async -> [Locale.Language] { [] }
    func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness { state.withLock { $0.readiness } }
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        try await Task.sleep(for: state.withLock { $0.delay })
        try state.withLock { state in
            if state.fails || state.refuses && texts.contains(where: { $0.contains("refuse") }) { throw CocoaError(.featureUnsupported) }
            state.asked += texts
        }
        return texts.map { "★" + $0 }
    }
    func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]? {
        state.withLock { $0.asked.append(passage.text) }
        // As on a Mac that can only translate plain text.
        if passage.text.contains("plainly") { return nil }
        return [TranslationRun("★")] + passage
    }
}

@MainActor
final class DocumentTranslationModelTests: XCTestCase {
    private var folder: URL!
    private var store: WorkspaceStore!
    private let translator = StarTranslator()
    private let gatekeeper = AIGatekeeper()
    private let spanish = Locale.Language(identifier: "es")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DocTranslate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try WorkspaceStore(databaseURL: folder.appendingPathComponent("db.sqlite"))
        gatekeeper.setAIEnabled(true)
        gatekeeper.registerTranslator(translator)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model() -> DocumentTranslation { DocumentTranslation(gatekeeper: gatekeeper, store: store) }

    private func finish(_ translation: DocumentTranslation) async throws {
        for _ in 0..<500 where translation.isWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(translation.isWorking)
    }

    private func sentence(_ number: Int) -> String { "Note \(number) is about the garden, where the tomatoes need water every morning." }

    func testANoteIsShownTranslatedAndEveryPassageKeepsItsPlace() async throws {
        let translation = model()
        let source = "# The garden\n\n\(sentence(1)) Read **this part** and `code`.\n\n```\nkeep\n```\n\n- \(sentence(2))\n"
        translation.update(path: "/a.md", content: .markdown(source), target: spanish)
        try await finish(translation)
        XCTAssertEqual(translation.status, .translated)
        XCTAssertEqual(translation.text, "# ★The garden\n\n★\(sentence(1)) Read **this part** and `code`.\n\n```\nkeep\n```\n\n- ★\(sentence(2))\n")
        for place in translation.places {
            XCTAssertTrue((translation.text as NSString).substring(with: place.shown).hasPrefix("★"))
            XCTAssertFalse((source as NSString).substring(with: place.original).hasPrefix("★"))
        }
    }

    func testOnlyWhatIsNearTheScreenIsTranslatedUntilTheReaderGetsThere() async throws {
        let translation = model()
        translation.update(path: "/a.txt", content: .text((1...200).map(sentence).joined(separator: "\n\n")), target: spanish)
        try await finish(translation)
        XCTAssertEqual(translation.translatedCount, 21)
        translation.didShow(100..<105)
        try await finish(translation)
        XCTAssertEqual(translation.translatedCount, 46)
        XCTAssertTrue((translation.text as NSString).substring(with: translation.places[100].shown).hasPrefix("★Note 101 "))
        XCTAssertEqual((translation.text as NSString).substring(with: translation.places[199].shown), sentence(200))
    }

    func testAnEditOnlySendsTheChangedParagraph() async throws {
        let translation = model()
        translation.update(path: "/a.txt", content: .text("\(sentence(1))\n\n\(sentence(2))"), target: spanish)
        try await finish(translation)
        translation.update(path: "/a.txt", content: .text("\(sentence(1))\n\n\(sentence(3))"), target: spanish)
        try await finish(translation)
        XCTAssertEqual(translator.asked, [sentence(1), sentence(2), sentence(3)])
        XCTAssertEqual(translation.text, "★\(sentence(1))\n\n★\(sentence(3))")

        let again = model()
        again.update(path: "/b.txt", content: .text(sentence(2)), target: spanish)
        try await finish(again)
        XCTAssertEqual(again.text, "★" + sentence(2))
        XCTAssertEqual(translator.asked.count, 3)
    }

    func testRichTextKeepsItsFonts() async throws {
        let translation = model()
        let bold = NSFont.boldSystemFont(ofSize: 12)
        let source = NSMutableAttributedString(string: sentence(1), attributes: [.font: NSFont.systemFont(ofSize: 12)])
        source.addAttribute(.font, value: bold, range: (sentence(1) as NSString).range(of: "tomatoes"))
        translation.update(path: "/a.rtf", content: .rich(source), target: spanish)
        try await finish(translation)
        XCTAssertEqual(translation.richDocument.storage.string, "★" + sentence(1))
        let place = (translation.richDocument.storage.string as NSString).range(of: "tomatoes")
        XCTAssertEqual(translation.richDocument.storage.attribute(.font, at: place.location, effectiveRange: nil) as? NSFont, bold)
    }

    func testSavingTranslatesEverythingFirst() async throws {
        let translation = model()
        translation.update(path: "/a.txt", content: .text((1...60).map(sentence).joined(separator: "\n\n")), target: spanish)
        var result: Result<DocumentTranslation.Content, DocumentTranslation.SaveError>?
        try await finish(translation)
        translation.save { result = $0 }
        for _ in 0..<500 where result == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try result?.get(), .text((1...60).map { "★" + sentence($0) }.joined(separator: "\n\n")))
        XCTAssertNil(translation.savingProgress)
    }

    func testProblemsAreExplainedAndCanBeRetried() async throws {
        let translation = model()
        translator.set(.needsDownload)
        translation.update(path: "/a.txt", content: .text(sentence(1)), target: spanish)
        try await finish(translation)
        XCTAssertEqual(translation.status, .needsDownload(.init(identifier: "en")))
        XCTAssertEqual(translation.text, sentence(1))
        translator.set(fails: true)
        translation.retry()
        try await finish(translation)
        guard case .failed = translation.status else { return XCTFail("\(translation.status)") }
        var saved: Result<DocumentTranslation.Content, DocumentTranslation.SaveError>?
        translation.save { saved = $0 }
        for _ in 0..<500 where saved == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertThrowsError(try saved?.get())
        translator.set()
        translation.retry()
        try await finish(translation)
        XCTAssertEqual(translation.status, .translated)

        translation.update(path: "/a.txt", content: .text(sentence(1)), target: .init(identifier: "en-GB"))
        try await finish(translation)
        XCTAssertEqual(translation.status, .original("This document is already in English."))
        XCTAssertEqual(translation.text, sentence(1))
        gatekeeper.setAIEnabled(false)
        translation.update(path: "/a.txt", content: .text(sentence(1)), target: spanish)
        XCTAssertEqual(translation.problem, .aiIsOff)
        gatekeeper.setAIEnabled(true)
        translation.update(path: "/a.txt", content: nil, target: spanish)
        XCTAssertEqual(translation.problem, .missing)
    }

    func testOnePassageThatFailsDoesNotStopTheRest() async throws {
        let translation = model()
        let texts = (1...40).map { $0 == 3 || $0 == 30 ? "Note \($0) will refuse to be translated." : sentence($0) }
        translation.update(path: "/a.txt", content: .text(texts.joined(separator: "\n\n")), target: spanish)
        try await finish(translation)
        guard case .failed = translation.status else { return XCTFail("\(translation.status)") }
        XCTAssertEqual(translation.translatedCount, 20)
        translation.didShow(12..<15)
        try await finish(translation)
        XCTAssertEqual(translation.translatedCount, 33)

        var result: Result<DocumentTranslation.Content, DocumentTranslation.SaveError>?
        translation.save { result = $0 }
        for _ in 0..<500 where result == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try result?.get(), .text(texts.map { $0.contains("refuse") ? $0 : "★" + $0 }.joined(separator: "\n\n")))
        XCTAssertEqual(translation.failedCount, 2)
    }

    func testABrokenTranslatorIsNotAskedForEveryPassage() async throws {
        let translation = model()
        translator.set(fails: true)
        translation.update(path: "/a.txt", content: .text((1...200).map(sentence).joined(separator: "\n\n")), target: spanish)
        try await finish(translation)
        guard case .failed = translation.status else { return XCTFail("\(translation.status)") }
        translation.didShow(100..<105)
        XCTAssertFalse(translation.isWorking)
        translator.set()
        translation.retry()
        try await finish(translation)
        XCTAssertEqual(translation.status, .translated)
    }

    func testALinkIsNotLostToBoldWithTheSameWords() async throws {
        let lines = ["Read **the guide** plainly for more words.", "Read [the guide](a.md) plainly for more words."]
        for source in [lines.joined(separator: "\n\n"), lines[1]] {
            let translation = model()
            translation.update(path: "/a.md", content: .markdown(source), target: spanish)
            try await finish(translation)
            XCTAssertTrue(translation.text.contains("[★the guide](a.md)"), translation.text)
        }
    }

    func testASavedNotesLinksPointAtItsTranslatedHeadings() async throws {
        let translation = model()
        translation.update(path: "/a.md", content: .markdown("# The garden\n\n\(sentence(1))\n\n[[#The garden]]\n"), target: spanish)
        var result: Result<DocumentTranslation.Content, DocumentTranslation.SaveError>?
        try await finish(translation)
        translation.save { result = $0 }
        for _ in 0..<500 where result == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(try result?.get(), .markdown("# ★The garden\n\n★\(sentence(1))\n\n[[#★The garden]]\n"))
    }

    func testTryAgainWorksWhileTheRestIsStillBeingTranslated() async throws {
        let translation = model()
        translator.set(refuses: true, delay: .milliseconds(40))
        let texts = (1...30).map { $0 == 1 ? "Note 1 will refuse to be translated." : sentence($0) }
        translation.update(path: "/a.txt", content: .text(texts.joined(separator: "\n\n")), target: spanish)
        for _ in 0..<500 where translation.failedCount == 0 { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(translation.isWorking)
        translator.set(refuses: false, delay: .milliseconds(40))
        translation.retry()
        XCTAssertEqual(translation.status, .working)
        try await finish(translation)
        XCTAssertEqual(translation.status, .translated)
        XCTAssertTrue(translation.text.hasPrefix("★Note 1"))
    }
}
