import Foundation
import os
import PreviewCore

public enum AIServiceError: Error, LocalizedError, Sendable, Equatable {
    case aiDisabledByUser
    case notConfiguredYet(phase: String)

    public var errorDescription: String? {
        switch self {
        case .aiDisabledByUser:
            "All AI features are currently disabled."
        case .notConfiguredYet(let phase):
            "\(phase) integration is not configured yet."
        }
    }
}

public enum LLMProviderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case localCLI
    case apiKey

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .localCLI: "Local CLI LLM"
        case .apiKey: "API Key Provider"
        }
    }
}

public struct AIProviderConfig: Codable, Hashable, Sendable {
    public var providerKind: LLMProviderKind
    public var cliExecutablePath: String?
    public var modelName: String?

    public init(
        providerKind: LLMProviderKind = .localCLI,
        cliExecutablePath: String? = nil,
        modelName: String? = nil
    ) {
        self.providerKind = providerKind
        self.cliExecutablePath = cliExecutablePath
        self.modelName = modelName
    }
}

/// Phase 2 extension boundary: Markitdown MCP document-to-Markdown conversion.
public protocol MarkitdownConversionProvider: Sendable {
    func convertDocumentToMarkdown(at url: URL) async throws -> String
}

/// Phase 3 extension boundary: API key or local CLI LLM assistance for PDF & notes.
public protocol LLMAssistanceProvider: Sendable {
    func assist(prompt: String, contextMarkdown: String) async throws -> String
}

/// Central gatekeeper enforcing the user's global AI kill-switch across all future AI modules.
public final class AIGatekeeper: Sendable {
    private struct State: Sendable {
        var isEnabled: Bool
        var markitdownProvider: MarkitdownConversionProvider?
        var llmProvider: LLMAssistanceProvider?
        var translator: TextTranslator
        var speechReader: SpeechReader
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(
        isAIEnabled: Bool = false,
        markitdownProvider: MarkitdownConversionProvider? = nil,
        llmProvider: LLMAssistanceProvider? = nil,
        translator: TextTranslator = AppleTranslator(),
        speechReader: SpeechReader = AppleSpeechReader()
    ) {
        state = OSAllocatedUnfairLock(initialState: State(
            isEnabled: isAIEnabled,
            markitdownProvider: markitdownProvider,
            llmProvider: llmProvider,
            translator: translator,
            speechReader: speechReader
        ))
    }

    public var isAIEnabled: Bool {
        state.withLock { $0.isEnabled }
    }

    public func setAIEnabled(_ enabled: Bool) {
        state.withLock { $0.isEnabled = enabled }
    }

    public func registerMarkitdownProvider(_ provider: MarkitdownConversionProvider?) {
        state.withLock { $0.markitdownProvider = provider }
    }

    public func registerLLMProvider(_ provider: LLMAssistanceProvider?) {
        state.withLock { $0.llmProvider = provider }
    }

    public func registerTranslator(_ translator: TextTranslator) {
        state.withLock { $0.translator = translator }
    }

    public func registerSpeechReader(_ reader: SpeechReader) {
        state.withLock { $0.speechReader = reader }
    }

    public var speechReader: SpeechReader {
        state.withLock { $0.speechReader }
    }

    public var translator: TextTranslator {
        state.withLock { $0.translator }
    }

    public func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language) async throws -> [String] {
        let (enabled, translator) = state.withLock { ($0.isEnabled, $0.translator) }
        guard enabled else { throw AIServiceError.aiDisabledByUser }
        let result = try await translator.translate(texts, from: source, to: target)
        // The switch may have been turned off meanwhile.
        guard isAIEnabled else { throw AIServiceError.aiDisabledByUser }
        return result
    }

    func translateFormatted(
        _ passage: [TranslationRun], from source: Locale.Language, to target: Locale.Language
    ) async throws -> [TranslationRun]? {
        let (enabled, translator) = state.withLock { ($0.isEnabled, $0.translator) }
        guard enabled else { throw AIServiceError.aiDisabledByUser }
        let result = try await translator.translate(passage, from: source, to: target)
        guard isAIEnabled else { throw AIServiceError.aiDisabledByUser }
        return result
    }

    public func convertToMarkdown(at url: URL) async throws -> String {
        let (enabled, provider) = state.withLock { ($0.isEnabled, $0.markitdownProvider) }
        guard enabled else { throw AIServiceError.aiDisabledByUser }
        guard let provider else { throw AIServiceError.notConfiguredYet(phase: "Phase 2 Markitdown MCP") }
        return try await provider.convertDocumentToMarkdown(at: url)
    }

    public func runLLMAssist(prompt: String, contextMarkdown: String) async throws -> String {
        let (enabled, provider) = state.withLock { ($0.isEnabled, $0.llmProvider) }
        guard enabled else { throw AIServiceError.aiDisabledByUser }
        guard let provider else { throw AIServiceError.notConfiguredYet(phase: "Phase 3 LLM") }
        return try await provider.assist(prompt: prompt, contextMarkdown: contextMarkdown)
    }
}
