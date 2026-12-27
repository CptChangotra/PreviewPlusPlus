@testable import PreviewAI
import PreviewCore
import XCTest

/// Answers from a list, and turns everything else into capitals.
private struct ListTranslator: TextTranslator {
    let engine = "list"
    var answers: [String: String] = [:]
    var formatted: [TranslationRun]?
    var failsFormatted = false

    func languages() async -> [Locale.Language] { [] }
    func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness { .ready }
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        texts.map { answers[$0] ?? $0.uppercased() }
    }
    func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]? {
        if failsFormatted { throw CocoaError(.featureUnsupported) }
        return formatted
    }
}

final class FormattedTranslationTests: XCTestCase {
    private let runs = [
        TranslationRun("Run "), TranslationRun("swift build", isKept: true), TranslationRun(" and read "),
        TranslationRun("the guide", style: 0), TranslationRun(".")
    ]

    private func translate(_ translator: ListTranslator) async throws -> [TranslationRun] {
        try await translateNotingLoss(translator).runs
    }

    private func translateNotingLoss(
        _ translator: ListTranslator, _ passage: [TranslationRun]? = nil, links: Set<Int> = [0]
    ) async throws -> (runs: [TranslationRun], isFinal: Bool) {
        let gatekeeper = AIGatekeeper()
        gatekeeper.setAIEnabled(true)
        gatekeeper.registerTranslator(translator)
        let runs = passage ?? runs
        let segment = TranslationSegment(range: NSRange(location: 0, length: runs.text.utf16.count), runs: runs, links: links)
        return try await gatekeeper.translate(segment, from: .init(identifier: "en"), to: .init(identifier: "es"))
    }

    func testTheTranslatorsOwnFormatsAreUsed() async throws {
        let formatted = [TranslationRun("Lee "), TranslationRun("la guía", style: 0), TranslationRun(" y ejecuta swift build.")]
        let result = try await translate(ListTranslator(formatted: formatted))
        XCTAssertEqual(result.text, "Lee la guía y ejecuta swift build.")
        XCTAssertEqual(result.first { $0.style == 0 }?.text, "la guía")
        XCTAssertEqual(result.first(where: \.isKept)?.text, "swift build")
    }

    func testAPhraseIsFoundInThePlainSentence() async throws {
        let result = try await translate(ListTranslator(answers: [
            runs.text: "Ejecuta swift build y lee la guía.", "the guide": "La guía"
        ]))
        XCTAssertEqual(result.text, "Ejecuta swift build y lee la guía.")
        XCTAssertEqual(result.first { $0.style == 0 }?.text, "la guía")
    }

    func testAPhraseWithAnotherEndingCoversItsWholeWord() async throws {
        let result = try await translate(ListTranslator(answers: [
            runs.text: "Lies den alten Teil über swift build.", "the guide": "alt"
        ]))
        XCTAssertEqual(result.first { $0.style == 0 }?.text, "alten")
    }

    func testNothingIsLostWhenTheSentenceDropsTheLinkOrTheCode() async throws {
        for sentence in ["Ejecuta swift build y léela.", "Ejecútalo y lee la guía."] {
            let result = try await translate(ListTranslator(answers: [runs.text: sentence, "the guide": "la guía"]))
            XCTAssertEqual(result.text, "RUN swift build AND READ la guía.")
            XCTAssertEqual(result.first { $0.style == 0 }?.text, "la guía")
        }
    }

    func testASentenceIsStillTranslatedWhenTheFormattedModelFails() async throws {
        let result = try await translate(ListTranslator(answers: [
            runs.text: "Ejecuta swift build y lee la guía.", "the guide": "la guía"
        ], failsFormatted: true))
        XCTAssertEqual(result.text, "Ejecuta swift build y lee la guía.")
    }

    func testBoldLostOnlyBecauseTheModelFailedIsNotFinal() async throws {
        let bold = [TranslationRun("Read "), TranslationRun("this part", style: 0), TranslationRun(" now")]
        let answers = [bold.text: "Lee eso ahora", "this part": "esta parte"]
        for (fails, isFinal) in [(true, false), (false, true)] {
            let result = try await translateNotingLoss(ListTranslator(answers: answers, failsFormatted: fails), bold, links: [])
            XCTAssertEqual(result.runs.text, "Lee eso ahora")
            XCTAssertEqual(result.isFinal, isFinal)
        }
    }
}
