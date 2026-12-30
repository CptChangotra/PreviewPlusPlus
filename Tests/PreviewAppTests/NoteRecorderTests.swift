import AppKit
import AVFoundation
import PreviewAI
@testable import PreviewApp
import PreviewCore
import PreviewMarkdown
import XCTest

/// Recording into a note, its transcript, and presenting a note. No microphone or speech model is used.
@MainActor
final class NoteRecorderTests: XCTestCase {
    private var root: URL!
    private var staging: URL!
    private var app: AppCoordinator!
    private var session: WorkspaceSessionController!
    private let reader = FakeReader()
    private var capture: FakeCapture?

    override func setUp() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        root = base.appendingPathComponent("Workspace")
        staging = base.appendingPathComponent("Recordings")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        app = AppCoordinator(store: store)
        app.aiGatekeeper.registerSpeechReader(reader)
        app.updateAppSettings { $0.isAIEnabled = true }
        app.recorder = makeRecorder()
        session = app.session(for: workspace.id)
        app.focusedSession = session
    }

    override func tearDown() async throws {
        session.activeLinkIndex?.stop()
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func makeRecorder() -> NoteRecorder {
        let recorder = NoteRecorder(coordinator: app, folder: staging)
        recorder.askPermission = { true }
        recorder.startCapture = { [weak self] file in
            try Self.sound().write(to: file)
            let capture = FakeCapture()
            self?.capture = capture
            return capture
        }
        return recorder
    }

    /// One second of a tone, as the microphone would have written it.
    private static func sound() throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aac")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let output = try AVAudioFile(forWriting: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVAudioFileTypeKey: kAudioFileAAC_ADTSType,
                AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            for frame in 0..<44_100 { buffer.floatChannelData?[0][frame] = sin(Float(frame) * 0.05) * 0.3 }
            try output.write(from: buffer)
        }
        return try Data(contentsOf: file)
    }

    private func open(_ name: String, _ text: String) throws -> URL {
        let note = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: note)
        session.openFile(note)
        return note
    }

    private func recordings(in folder: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.filter { ["m4a", "aac"].contains($0.pathExtension) }
    }

    func testRecordingAndTranscriptEndUpInTheNote() async throws {
        let note = try open("Lecture.md", "# Lecture 3\n")
        await app.recorder.start(in: session)
        XCTAssertNotNil(app.recorder.recording)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "# Lecture 3\n", "nothing changes while recording")
        app.recorder.stop()
        await app.recorder.waitUntilDone()

        let saved = try XCTUnwrap(recordings(in: root).first)
        XCTAssertEqual(saved.pathExtension, "m4a")
        let duration = try await AVURLAsset(url: saved).load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.2)
        XCTAssertEqual(
            try String(contentsOf: note, encoding: .utf8),
            "# Lecture 3\n\n![[\(saved.lastPathComponent)]]\n\n> [!quote]- Transcript\n> **0:00** Hello class.\n"
        )
        XCTAssertEqual(session.markdownTexts[try XCTUnwrap(session.activeTab?.id)], try String(contentsOf: note, encoding: .utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [])
        XCTAssertNil(app.recorder.transcription)
    }

    func testNotesTypedWhileRecordingAreKept() async throws {
        let note = try open("Lecture.md", "Start")
        await app.recorder.start(in: session)
        session.updateMarkdownText("Start and typed", for: try XCTUnwrap(session.activeTab?.id))
        app.recorder.stop()
        await app.recorder.waitUntilDone()
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).hasPrefix("Start and typed\n\n![[Recording"))
    }

    func testRecordingOutlivesItsTab() async throws {
        let note = try open("Lecture.md", "Text")
        await app.recorder.start(in: session)
        session.closeTab(try XCTUnwrap(session.activeTab?.id))
        app.recorder.stop()
        await app.recorder.waitUntilDone()
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains("Hello class."))
    }

    func testAIFeaturesOffKeepTheRecordingWithoutATranscript() async throws {
        app.updateAppSettings { $0.isAIEnabled = false }
        let note = try open("Lecture.md", "Text")
        await app.recorder.start(in: session)
        app.recorder.stop()
        await app.recorder.waitUntilDone()
        XCTAssertEqual(reader.count, 0)
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).hasSuffix(".m4a]]\n"))
        do {
            _ = try await app.aiGatekeeper.transcribe(note, language: Locale(identifier: "en_US")) { _ in }
            XCTFail("the switch applies to everyone who asks")
        } catch { XCTAssertEqual(error as? AIServiceError, .aiDisabledByUser) }
    }

    func testAFailedTranscriptLeavesTheRecordingAndCanBeRepeated() async throws {
        reader.fails = true
        let note = try open("Lecture.md", "Text")
        await app.recorder.start(in: session)
        app.recorder.stop()
        await app.recorder.waitUntilDone()
        XCTAssertFalse(try String(contentsOf: note, encoding: .utf8).contains("Transcript"))

        reader.fails = false
        session.transcribeRecording()
        await app.recorder.waitUntilDone()
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).hasSuffix(".m4a]]\n\n> [!quote]- Transcript\n> **0:00** Hello class.\n"))
    }

    func testANoteOutsideTheWorkspaceGetsTheRecordingBesideIt() async throws {
        let folder = root.deletingLastPathComponent().appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = folder.appendingPathComponent("Solo.md")
        try Data("Solo".utf8).write(to: note)
        let id = app.createEmptyWindowID()
        let solo = app.session(for: id)
        solo.openFile(note, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(solo.activeTab?.fileURL.lastPathComponent, "Solo.md")
        await app.recorder.start(in: solo)
        app.recorder.stop()
        await app.recorder.waitUntilDone()

        let saved = try XCTUnwrap(recordings(in: folder).first)
        XCTAssertEqual(saved.deletingLastPathComponent().lastPathComponent, "Elsewhere")
        let text = try String(contentsOf: note, encoding: .utf8)
        XCTAssertTrue(text.contains("](<\(saved.lastPathComponent)>)"), text)
        XCTAssertTrue(text.contains("Hello class."), text)
        XCTAssertEqual(NoteRecording.all(in: text).count, 1)
        reader.text = "Second try."
        solo.transcribeRecording()
        await app.recorder.waitUntilDone()
        XCTAssertFalse(try String(contentsOf: note, encoding: .utf8).contains("Second try."), "needs the cursor on it to replace a transcript")
    }

    func testPausingStopsTheClock() async throws {
        _ = try open("Lecture.md", "Text")
        await app.recorder.start(in: session)
        app.recorder.togglePause()
        let recording = try XCTUnwrap(app.recorder.recording)
        XCTAssertTrue(recording.isPaused)
        XCTAssertEqual(capture?.isPaused, true)
        XCTAssertEqual(recording.duration(at: Date().addingTimeInterval(60)), recording.duration(), accuracy: 0.01)
        app.recorder.togglePause()
        XCTAssertEqual(app.recorder.recording?.isPaused, false)
        await app.recorder.finishBeforeQuit()
    }

    func testAnEndedMicrophoneAndQuittingBothSave() async throws {
        let note = try open("Lecture.md", "Text")
        await app.recorder.start(in: session)
        capture?.onEnd?()
        await app.recorder.waitUntilDone()
        XCTAssertEqual(recordings(in: root).count, 1)

        let second = try open("Second.md", "Text")
        await app.recorder.start(in: session)
        XCTAssertTrue(app.recorder.isBusyBeforeQuit)
        await app.recorder.finishBeforeQuit()
        XCTAssertFalse(app.recorder.isBusyBeforeQuit)
        XCTAssertEqual(reader.count, 1, "quitting does not wait for a transcript")
        XCTAssertTrue(try String(contentsOf: second, encoding: .utf8).contains(".m4a]]"))
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains(".m4a]]"))
    }

    func testARecordingCutOffByACrashIsRecovered() async throws {
        let note = try open("Lecture.md", "Text")
        let file = try RecordingFile.create(for: .init(note: note, root: root), in: staging)
        let whole = try Self.sound()
        try whole.prefix(whole.count * 2 / 3).write(to: file.sound)

        await makeRecorder().recoverRecordings()
        let saved = try XCTUnwrap(recordings(in: root).first)
        let duration = try await AVURLAsset(url: saved).load(.duration).seconds
        XCTAssertGreaterThan(duration, 0.4)
        XCTAssertTrue(try String(contentsOf: note, encoding: .utf8).contains(saved.lastPathComponent))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [])
    }

    func testWithoutPermissionNothingStarts() async throws {
        _ = try open("Lecture.md", "Text")
        app.recorder.askPermission = { false }
        await app.recorder.start(in: session)
        XCTAssertNil(app.recorder.recording)
        XCTAssertTrue(session.statusMessage?.contains("microphone") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
    }

    func testLanguageFollowsTheMac() {
        let known = ["de_AT", "de_DE", "en_AU", "en_US", "pt_BR"].map { Locale(identifier: $0) }
        XCTAssertEqual(NoteRecorder.match(["de-AT"], in: known)?.identifier, "de_AT")
        XCTAssertEqual(NoteRecorder.match(["de-LU"], in: known)?.identifier, "de_DE")
        XCTAssertEqual(NoteRecorder.match(["hi-IN", "en-DE"], in: known)?.identifier, "en_US")
        XCTAssertNil(NoteRecorder.match(["hi-IN"], in: known))
    }

    func testSlideKeys() throws {
        _ = try open("Talk.md", "# One\n\n---\n\n# Two\n\n---\n\n# Three")
        let slides = try XCTUnwrap(session.makeSlides())
        var ended = 0
        let window = SlidesWindow(slides: slides, title: "Talk", screen: nil) { ended += 1 }
        func press(_ character: Int, _ modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
            let text = String(try XCTUnwrap(UnicodeScalar(character)))
            return window.handle(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0
            )))
        }
        XCTAssertTrue(try press(NSRightArrowFunctionKey, [.function, .numericPad]))
        XCTAssertEqual(slides.index, 1)
        XCTAssertTrue(try press(32))
        XCTAssertEqual(slides.index, 2)
        XCTAssertTrue(try press(32, .shift))
        XCTAssertEqual(slides.index, 1)
        XCTAssertTrue(try press(NSPageUpFunctionKey, .function))
        XCTAssertEqual(slides.index, 0)
        XCTAssertFalse(try press(97))
        XCTAssertFalse(try press(NSRightArrowFunctionKey, .command))
        XCTAssertTrue(try press(27))
        window.end()
        XCTAssertEqual(ended, 1)
    }

    func testAnEmptyNoteIsNotPresented() throws {
        _ = try open("Empty.md", "\n")
        XCTAssertNil(session.makeSlides())
        XCTAssertNotNil(session.statusMessage)
    }
}

@MainActor
private final class FakeCapture: SoundCapture {
    var onEnd: (() -> Void)?
    var isPaused = false
    func pause() { isPaused = true }
    func resume() -> Bool { isPaused = false; return true }
    func stop() {}
}

private final class FakeReader: SpeechReader, @unchecked Sendable {
    // Only touched between awaits of the main actor's tests.
    var fails = false
    var text = "Hello class."
    var count = 0

    func languages() async -> [Locale] { [Locale(identifier: "en_US"), Locale(identifier: "de_DE")] }

    func passages(
        in file: URL, language: Locale, onProgress: @escaping @Sendable (TranscriptionStage) -> Void
    ) async throws -> [TranscriptPassage] {
        count += 1
        onProgress(.transcribing(0.5))
        if fails { throw CocoaError(.fileReadUnknown) }
        return [TranscriptPassage(start: 0, end: 1, text: text)]
    }
}
