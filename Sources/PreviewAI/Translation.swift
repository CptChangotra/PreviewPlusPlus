import Foundation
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
}
