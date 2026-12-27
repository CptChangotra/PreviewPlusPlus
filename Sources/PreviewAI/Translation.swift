import Foundation
import PreviewCore
import Translation

public enum TranslationReadiness: Sendable, Equatable {
    case ready
    /// macOS can translate this pair once it has downloaded the languages.
    case needsDownload
    case unsupported
}

/// Turns text into another language. Tests use their own.
public protocol TextTranslator: Sendable {
    /// Part of what a saved translation is filed under, so another engine never reuses its text.
    var engine: String { get }
    func languages() async -> [Locale.Language]
    func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness
    /// One translation for each text, in the same order.
    func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String]
    /// One passage, with each style on the words it now belongs to. `nil` when this Mac can only translate plain text.
    func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]?
}

extension TextTranslator {
    public func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]? {
        nil
    }
}

/// Apple's translator. It runs on this Mac and never downloads a language by itself.
public struct AppleTranslator: TextTranslator {
    public let engine = "apple"

    public init() {}

    public func languages() async -> [Locale.Language] {
        await LanguageAvailability().supportedLanguages
    }

    public func readiness(from source: Locale.Language, to target: Locale.Language) async -> TranslationReadiness {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: .ready
        case .supported: .needsDownload
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }

    public func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        let session = TranslationSession(installedSource: source, target: target)
        let responses = try await session.translations(from: texts.enumerated().map {
            .init(sourceText: $0.element, clientIdentifier: String($0.offset))
        })
        var found: [String: String] = [:]
        for response in responses { found[response.clientIdentifier ?? ""] = response.targetText }
        return try texts.indices.map { index in
            guard let text = found[String(index)] else { throw CocoaError(.coderValueNotFound) }
            return text
        }
    }

    /// Only the newer model carries formats over, and it needs Apple Intelligence. The older one puts them on the
    /// wrong letters.
    public func translate(_ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language) async throws -> [TranslationRun]? {
        guard #available(macOS 26.4, *),
              await LanguageAvailability(preferredStrategy: .highFidelity).status(from: source, to: target) == .installed else { return nil }
        // A link is the one format that comes back with a value of its own.
        let scheme = "style:"
        var text = AttributedString()
        for run in passage {
            var part = AttributedString(run.text)
            if let style = run.style { part.link = URL(string: "\(scheme)\(style)") }
            if run.isKept { part.translation.skipsTranslation = true }
            text += part
        }
        let session = TranslationSession(installedSource: source, target: target, preferredStrategy: .highFidelity)
        guard session.preferredStrategy == .highFidelity,
              let result = try await session.translate(text).attributedTargetText else { return nil }
        return result.runs.map { run in
            TranslationRun(
                String(result[run.range].characters),
                style: (run.link?.absoluteString).flatMap { $0.hasPrefix(scheme) ? Int($0.dropFirst(scheme.count)) : nil }
            )
        }
    }
}

extension AIGatekeeper {
    /// Translates a passage without losing its code, formulas, or links. Bold and the like stay where this Mac
    /// can tell which words they belong to. `isFinal` is false when asking again later could keep more of it.
    public func translate(
        _ segment: TranslationSegment, from source: Locale.Language, to target: Locale.Language
    ) async throws -> (runs: [TranslationRun], isFinal: Bool) {
        let passage = segment.runs
        if passage.isPlain {
            return ([TranslationRun(try await translate([passage.text], from: source, to: target)[0])], true)
        }
        var formatted: [TranslationRun]?, hasFailed = false
        do {
            formatted = try await translateFormatted(passage, from: source, to: target)
        } catch {
            // The plain translator may still manage a passage that the newer model refuses.
            try Task.checkCancellation()
            if error as? AIServiceError == .aiDisabledByUser { throw error }
            hasFailed = true
        }
        if let formatted, let result = passage.matched(with: formatted), result.styles == passage.styles {
            return (result, true)
        }

        // The sentence as plain text, and then each formatted phrase alone to find it in there.
        let phrases = passage.filter { $0.style != nil && !$0.isKept && [$0].hasWords }
        let texts = try await translate([passage.text] + phrases.map(\.text), from: source, to: target)
        if let sentence = passage.matched(with: [TranslationRun(texts[0])]) {
            let result = zip(phrases, texts.dropFirst()).reduce(sentence) { $0.styling($1.1, as: $1.0.style) }
            if segment.links.isSubset(of: result.styles) { return (result, !hasFailed || result.styles == passage.styles) }
        }

        // Piece by piece reads worse, but keeps everything.
        let pieces = passage.indices.filter { !passage[$0].isKept && [passage[$0]].hasWords }
        let translated = try await translate(pieces.map { passage[$0].text }, from: source, to: target)
        var result = passage
        for (index, text) in zip(pieces, translated) {
            let original = passage[index].text
            let start = original.prefix(while: \.isWhitespace)
            let end = original.reversed().prefix(while: \.isWhitespace).reversed()
            result[index].text = start + text.trimmingCharacters(in: .whitespacesAndNewlines) + String(end)
        }
        return (result, !hasFailed)
    }
}

extension [TranslationRun] {
    /// Gives a style to the first plain place that reads like `phrase`.
    fileprivate func styling(_ phrase: String, as style: Int?) -> [TranslationRun] {
        let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !phrase.isEmpty else { return self }
        for (index, run) in enumerated() where run.style == nil && !run.isKept {
            guard var range = run.text.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            // Alone, a word can have another ending than in its sentence. In the middle of a word it's another word.
            func isInWord(_ character: Character?) -> Bool { character.map { $0.isLetter && !$0.isWide } ?? false }
            if isInWord(phrase.first), isInWord(run.text[..<range.lowerBound].last) { continue }
            if isInWord(phrase.last) {
                let ending = run.text[range.upperBound...].prefix { isInWord($0) }
                range = range.lowerBound..<ending.endIndex
            }
            let parts = [
                TranslationRun(String(run.text[..<range.lowerBound])),
                TranslationRun(String(run.text[range]), style: style),
                TranslationRun(String(run.text[range.upperBound...]))
            ]
            return Array(self[..<index]) + parts.filter { !$0.text.isEmpty } + Array(self[(index + 1)...])
        }
        return self
    }
}
