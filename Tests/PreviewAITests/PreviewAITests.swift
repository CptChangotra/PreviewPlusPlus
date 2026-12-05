import Foundation
@testable import PreviewAI
import XCTest

private struct MockMarkitdownProvider: MarkitdownConversionProvider {
    func convertDocumentToMarkdown(at url: URL) async throws -> String {
        "# Converted \(url.lastPathComponent)"
    }
}

private struct MockLLMProvider: LLMAssistanceProvider {
    func assist(prompt: String, contextMarkdown: String) async throws -> String {
        "Response to \(prompt)"
    }
}

final class PreviewAITests: XCTestCase {
    func testGlobalAIKillSwitchBlocksAllProvidersWhenDisabled() async throws {
        let gatekeeper = AIGatekeeper(
            isAIEnabled: false,
            markitdownProvider: MockMarkitdownProvider(),
            llmProvider: MockLLMProvider()
        )

        do {
            _ = try await gatekeeper.convertToMarkdown(at: URL(fileURLWithPath: "/tmp/doc.pdf"))
            XCTFail("Expected aiDisabledByUser error")
        } catch let error as AIServiceError {
            XCTAssertEqual(error, .aiDisabledByUser)
        }

        do {
            _ = try await gatekeeper.runLLMAssist(prompt: "Summarize", contextMarkdown: "# Notes")
            XCTFail("Expected aiDisabledByUser error")
        } catch let error as AIServiceError {
            XCTAssertEqual(error, .aiDisabledByUser)
        }

        // Enabling allows registered providers to run, disabling immediately cuts them off again
        gatekeeper.setAIEnabled(true)
        let md = try await gatekeeper.convertToMarkdown(at: URL(fileURLWithPath: "/tmp/doc.pdf"))
        XCTAssertEqual(md, "# Converted doc.pdf")

        gatekeeper.setAIEnabled(false)
        do {
            _ = try await gatekeeper.runLLMAssist(prompt: "Summarize", contextMarkdown: "# Notes")
            XCTFail("Expected aiDisabledByUser after toggle off")
        } catch let error as AIServiceError {
            XCTAssertEqual(error, .aiDisabledByUser)
        }
    }
}
