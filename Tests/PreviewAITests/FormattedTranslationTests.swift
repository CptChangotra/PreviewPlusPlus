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
        let gatekeeper = AIGatekeeper()
        gatekeeper.setAIEnabled(true)
        gatekeeper.registerTranslator(translator)
        let segment = TranslationSegment(range: NSRange(location: 0, length: runs.text.utf16.count), runs: runs, links: [0])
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
}
