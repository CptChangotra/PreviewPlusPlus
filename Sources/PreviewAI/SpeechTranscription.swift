import AVFoundation
import Foundation
import PreviewCore
import Speech

public enum TranscriptionStage: Equatable, Sendable {
    /// macOS downloads a language the first time it is used.
    case preparingLanguage
    /// From 0 to 1.
    case transcribing(Double)
}

/// Writes down what is said in a sound file. Tests use their own.
public protocol SpeechReader: Sendable {
    func languages() async -> [Locale]
    func passages(
        in file: URL, language: Locale, onProgress: @escaping @Sendable (TranscriptionStage) -> Void
    ) async throws -> [TranscriptPassage]
}

public enum SpeechReaderError: LocalizedError {
    case unsupportedLanguage(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedLanguage(let name): "This Mac can't transcribe \(name)."
        }
    }
}

/// Apple's speech models. The sound never leaves this Mac.
public struct AppleSpeechReader: SpeechReader {
    public init() {}

    public func languages() async -> [Locale] {
        // The dictation model knows more languages. The newer one is better at long recordings, and needs a newer Mac.
        var found = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
        let known = Set(found.map { $0.identifier(.bcp47) })
        found += await DictationTranscriber.supportedLocales.filter { !known.contains($0.identifier(.bcp47)) }
        return found
    }

    public func passages(
        in file: URL, language: Locale, onProgress: @escaping @Sendable (TranscriptionStage) -> Void
    ) async throws -> [TranscriptPassage] {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            let model = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
            return try await read(file, with: model, locale: locale, results: model.results, onProgress: onProgress) {
                (String($0.text.characters), $0.range)
            }
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else {
            throw SpeechReaderError.unsupportedLanguage(Locale(identifier: "en").localizedString(forIdentifier: language.identifier) ?? language.identifier)
        }
        let model = DictationTranscriber(locale: locale, preset: .longDictation)
        return try await read(file, with: model, locale: locale, results: model.results, onProgress: onProgress) {
            (String($0.text.characters), $0.range)
        }
    }

    private func read<Results: AsyncSequence & Sendable>(
        _ url: URL, with model: any SpeechModule, locale: Locale, results: Results,
        onProgress: @escaping @Sendable (TranscriptionStage) -> Void,
        passage: (Results.Element) -> (text: String, range: CMTimeRange)
    ) async throws -> [TranscriptPassage] {
        let file = try AVAudioFile(forReading: url)
        let duration = max(1, Double(file.length) / file.processingFormat.sampleRate)
        onProgress(.preparingLanguage)
        try await install(model, locale: locale)
        onProgress(.transcribing(0))

        let analyzer = try await SpeechAnalyzer(inputAudioFile: file, modules: [model], finishAfterFile: true)
        return try await withTaskCancellationHandler {
            var passages: [TranscriptPassage] = []
            for try await result in results {
                let (text, range) = passage(result)
                passages.append(TranscriptPassage(start: range.start.seconds, end: range.end.seconds, text: text))
                onProgress(.transcribing(min(1, range.end.seconds / duration)))
            }
            try Task.checkCancellation()
            return passages
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private func install(_ model: any SpeechModule, locale: Locale) async throws {
        guard await AssetInventory.status(forModules: [model]) != .installed else { return }
        // An app may only hold a few languages at once.
        let held = await AssetInventory.reservedLocales
        if held.count >= AssetInventory.maximumReservedLocales, !held.contains(locale), let oldest = held.first {
            await AssetInventory.release(reservedLocale: oldest)
        }
        try await AssetInventory.assetInstallationRequest(supporting: [model])?.downloadAndInstall()
    }
}

extension AIGatekeeper {
    public func transcribe(
        _ file: URL, language: Locale, onProgress: @escaping @Sendable (TranscriptionStage) -> Void
    ) async throws -> [TranscriptPassage] {
        guard isAIEnabled else { throw AIServiceError.aiDisabledByUser }
        let passages = try await speechReader.passages(in: file, language: language, onProgress: onProgress)
        // The switch may have been turned off meanwhile.
        guard isAIEnabled else { throw AIServiceError.aiDisabledByUser }
        return passages
    }
}
