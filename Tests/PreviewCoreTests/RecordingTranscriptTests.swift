@testable import PreviewCore
import XCTest

final class RecordingTranscriptTests: XCTestCase {
    private func said(_ start: Double, _ end: Double, _ text: String) -> TranscriptPassage { .init(start: start, end: end, text: text) }

    func testParagraphsFollowPausesAndTimes() {
        let paragraphs = RecordingTranscript.paragraphs([
            said(0, 2, "Welcome."), said(2.5, 30, " Today we talk about automata. "), said(31.5, 40, "Next topic."),
            said(46, 47, "After a long pause."), said(47, 48, "  ")
        ])
        XCTAssertEqual(paragraphs.map(\.text), ["Welcome. Today we talk about automata.", "Next topic.", "After a long pause."])
        XCTAssertEqual(paragraphs.map(\.start), [0, 31.5, 46])
    }

    func testSpeechWithoutPausesIsStillSplit() {
        let steady = (0..<30).map { said(Double($0) * 10, Double($0 + 1) * 10, "One sentence.") }
        XCTAssertEqual(RecordingTranscript.paragraphs(steady).count, 5)
    }

    func testCalloutIsFoldedAndKeepsMoneyAsText() {
        XCTAssertEqual(
            RecordingTranscript.callout([said(0, 1, "It costs $5 to $10."), said(3725, 3726, "Done.")]),
            "> [!quote]- Transcript\n> **0:00** It costs \\$5 to \\$10.\n>\n> **1:02:05** Done."
        )
    }

    func testRecordingGoesToTheEndOfTheNote() {
        XCTAssertEqual(RecordingTranscript.appending("![[a.m4a]]", to: ""), "![[a.m4a]]\n")
        XCTAssertEqual(RecordingTranscript.appending("![[a.m4a]]", to: "# Lecture\n- one\n\n\n"), "# Lecture\n- one\n\n![[a.m4a]]\n")
    }

    func testTranscriptGoesUnderItsRecordingAndReplacesTheOldOne() {
        let note = "Intro\n\n![[a.m4a]]\n\nNotes typed since\n"
        let first = RecordingTranscript.inserting(RecordingTranscript.callout([said(0, 1, "First.")]), under: "![[a.m4a]]", in: note)
        XCTAssertEqual(first, "Intro\n\n![[a.m4a]]\n\n> [!quote]- Transcript\n> **0:00** First.\n\nNotes typed since\n")
        XCTAssertTrue(RecordingTranscript.hasTranscript(under: (first as NSString).range(of: "![[a.m4a]]"), in: first))
        XCTAssertFalse(RecordingTranscript.hasTranscript(under: (note as NSString).range(of: "![[a.m4a]]"), in: note))

        let second = RecordingTranscript.inserting(RecordingTranscript.callout([said(0, 1, "Second.")]), under: "![[a.m4a]]", in: first)
        XCTAssertEqual(second, first.replacingOccurrences(of: "First.", with: "Second."))
    }

    func testTranscriptIsKeptWhenItsRecordingWasRemovedFromTheNote() {
        XCTAssertEqual(RecordingTranscript.inserting("> [!quote]- Transcript", under: "![[a.m4a]]", in: "Text"), "Text\n\n> [!quote]- Transcript\n")
        XCTAssertEqual(RecordingTranscript.inserting("> x", under: "![[a.m4a]]", in: "![[a.m4a]]"), "![[a.m4a]]\n\n> x\n")
    }

    func testTranscriptLanguageIsSaved() throws {
        let store = try WorkspaceStore(inMemory: true)
        XCTAssertEqual(try store.fetchSettings().transcriptLanguage, "")
        var settings = try store.fetchSettings()
        settings.transcriptLanguage = "de_DE"
        try store.saveSettings(settings)
        XCTAssertEqual(try store.fetchSettings().transcriptLanguage, "de_DE")
    }
}
