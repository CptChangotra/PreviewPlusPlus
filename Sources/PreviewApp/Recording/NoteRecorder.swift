import AppKit
import PreviewAI
import PreviewCore
import PreviewMarkdown

/// Records into a note and writes down what was said. There is one for the whole app, as there is one microphone,
/// so a lecture goes on while its note, tab or window is closed.
@MainActor
@Observable
final class NoteRecorder {
    struct Recording {
        fileprivate let file: RecordingFile
        fileprivate let target: Target
        fileprivate let capture: any SoundCapture
        fileprivate var recorded: TimeInterval = 0
        fileprivate var resumedAt: Date? = Date()

        var isPaused: Bool { resumedAt == nil }
        func duration(at date: Date = Date()) -> TimeInterval {
            recorded + max(0, resumedAt.map { date.timeIntervalSince($0) } ?? 0)
        }
    }

    /// The note, found again through its tab when it was renamed since.
    struct Target {
        let note: URL
        let root: URL?
        weak var session: WorkspaceSessionController?
        var tabID: UUID?

        @MainActor var currentNote: URL {
            guard let tab = session?.tabs.first(where: { $0.id == tabID }), tab.kind == .markdown,
                  !FileManager.default.fileExists(atPath: note.path) else { return note }
            return tab.fileURL
        }
    }

    private struct Job {
        let sound: URL
        let embed: String
        let target: Target
    }

    private(set) var recording: Recording?
    /// Nil when nothing is being transcribed.
    private(set) var transcription: TranscriptionStage?
    private(set) var languages: [Locale] = []

    @ObservationIgnored var askPermission: () async -> Bool = MicrophoneCapture.askPermission
    @ObservationIgnored var startCapture: (URL) throws -> any SoundCapture = { try MicrophoneCapture(writingTo: $0) }
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private weak var coordinator: AppCoordinator?
    @ObservationIgnored private var isStarting = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var jobs: [Job] = []
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var work: Task<[TranscriptPassage], any Error>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    init(coordinator: AppCoordinator, folder: URL = RecordingFile.standardFolder) {
        self.coordinator = coordinator
        self.folder = folder
    }

    // MARK: - Recording

    func start(in session: WorkspaceSessionController) async {
        guard recording == nil, !isStarting, var tab = session.activeTab, tab.kind == .markdown else { return }
        isStarting = true
        defer { isStarting = false }
        // The recording is saved beside the note, so the note needs a place first.
        if session.requiresSaveAs(for: tab.id) {
            guard session.saveDocument(tab.id), let saved = session.tabs.first(where: { $0.id == tab.id }), !saved.isUntitled else { return }
            tab = saved
        }
        guard await askPermission() else {
            session.showStatus("Allow Preview++ to use the microphone in System Settings → Privacy & Security → Microphone.", duration: 8)
            return
        }
        let root = session.isTabInsideWorkspace(tab) ? session.workspace.rootURL : nil
        var file: RecordingFile?
        do {
            let made = try RecordingFile.create(for: .init(note: tab.fileURL, root: root), in: folder)
            file = made
            let capture = try startCapture(made.sound)
            capture.onEnd = { [weak self] in self?.stop() }
            recording = Recording(file: made, target: Target(note: tab.fileURL, root: root, session: session, tabID: tab.id), capture: capture)
        } catch {
            file?.remove()
            session.showStatus("Could not start recording. \(error.localizedDescription)", duration: 6)
            return
        }
        // A lecture is long, and nobody touches the Mac meanwhile.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording audio")
        await loadLanguages()
    }

    func togglePause() {
        guard var current = recording else { return }
        if let since = current.resumedAt {
            current.capture.pause()
            current.recorded += Date().timeIntervalSince(since)
            current.resumedAt = nil
        } else {
            guard current.capture.resume() else {
                notify("The microphone is not available.")
                return
            }
            current.resumedAt = Date()
        }
        recording = current
    }

    /// Ends the recording and puts it into its note, followed by the transcript.
    func stop() {
        guard let ended = endCapture() else { return }
        let earlier = saving
        saving = Task {
            await earlier?.value
            await save(ended.file, to: ended.target, transcribes: true)
        }
    }

    var isBusyBeforeQuit: Bool { recording != nil || saving != nil }

    /// Quitting keeps the recording. Its transcript can be made later.
    func finishBeforeQuit() async {
        let ended = endCapture()
        await saving?.value
        if let ended { await save(ended.file, to: ended.target, transcribes: false) }
        saving = nil
    }

    /// Puts recordings that a crash cut off into their notes.
    func recoverRecordings() async {
        for file in RecordingFile.leftovers(in: folder) where file.sound != recording?.file.sound {
            await save(file, to: Target(note: file.destination.note, root: file.destination.root), transcribes: true)
        }
    }

    private func endCapture() -> Recording? {
        guard let ended = recording else { return nil }
        recording = nil
        ended.capture.onEnd = nil
        ended.capture.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        return ended
    }

    private func save(_ file: RecordingFile, to target: Target, transcribes: Bool) async {
        guard let coordinator else { return }
        guard let sound = await file.finished() else {
            file.remove()
            notify("Nothing was recorded.")
            return
        }
        let note = target.currentNote, settings = coordinator.appSettings, files = coordinator.fileSystem
        let destination = target.root.map {
            files.markdownAttachmentFolderURL(
                for: note, workspaceRootURL: $0, mode: settings.attachmentFolderMode, customFolderName: settings.customAttachmentFolderName
            )
        } ?? note.deletingLastPathComponent()
        let hasFolder = FileManager.default.fileExists(atPath: note.deletingLastPathComponent().path)
        let saved = await Task.detached { () -> URL? in
            if hasFolder, let copy = try? files.copyAttachmentAtomically(from: sound, to: destination) { return copy }
            // The folder is gone or can't be written to. The recording must not be lost with it.
            return try? files.copyAttachmentAtomically(from: sound, to: .downloadsDirectory)
        }.value
        guard let saved else {
            notify("Could not save the recording. Preview++ keeps it and tries again the next time it opens.", duration: 8)
            return
        }

        let sessions = coordinator.sessions.values.filter { $0.workspace.rootURL == target.root && target.root != nil }
        let embed = sessions.first?.attachmentLinks(to: [saved], from: note)
            ?? files.formatAttachmentLink(to: saved, from: note, format: target.root == nil ? .markdown : settings.markdownLinkFormat)
        let isInNote = coordinator.editNote(at: note) { RecordingTranscript.appending(embed, to: $0) }
        file.remove()
        for session in sessions {
            session.refreshFileTree()
            session.activeLinkIndex?.scheduleRebuild()
            session.markdownAssetRevision += 1
        }
        guard isInNote else {
            notify("The recording could not be added to its note. It is in “\(saved.deletingLastPathComponent().lastPathComponent)” as “\(saved.lastPathComponent)”.", duration: 10)
            return
        }
        guard transcribes, settings.transcriptLanguage != AppSettings.noTranscript, settings.isAIEnabled else {
            notify("Recording added to the end of “\(note.lastPathComponent)”.", duration: 5)
            return
        }
        transcribe(saved, shownAs: embed, in: target)
    }

    // MARK: - Transcript

    /// Writes down `sound` below `embed`, in place of an earlier transcript. Recordings wait for each other.
    func transcribe(_ sound: URL, shownAs embed: String, in target: Target) {
        jobs.append(Job(sound: sound, embed: embed, target: target))
        guard runner == nil else { return }
        runner = Task {
            while !jobs.isEmpty { await run(jobs.removeFirst()) }
            runner = nil
        }
    }

    func cancelTranscription() { work?.cancel() }

    /// For tests.
    func waitUntilDone() async {
        await saving?.value
        await runner?.value
    }

    private func run(_ job: Job) async {
        guard let coordinator else { return }
        await loadLanguages()
        let gatekeeper = coordinator.aiGatekeeper, language = language
        let (stages, feed) = AsyncStream.makeStream(of: TranscriptionStage.self, bufferingPolicy: .bufferingNewest(1))
        transcription = .preparingLanguage
        let task = Task.detached(priority: .userInitiated) {
            defer { feed.finish() }
            return try await gatekeeper.transcribe(job.sound, language: language) { feed.yield($0) }
        }
        work = task
        for await stage in stages where stage != transcription { transcription = stage }
        let result = await task.result
        work = nil
        transcription = nil

        switch result {
        case .success(let passages):
            let callout = RecordingTranscript.callout(passages)
            guard passages.contains(where: { !$0.text.allSatisfy(\.isWhitespace) }) else {
                notify("No \(Self.name(of: language)) speech was found in the recording.", duration: 6)
                return
            }
            let note = job.target.currentNote
            if coordinator.editNote(at: note, { RecordingTranscript.inserting(callout, under: job.embed, in: $0) }) {
                notify("Transcript added to “\(note.lastPathComponent)”.", duration: 5)
            } else {
                notify("The transcript could not be added to “\(note.lastPathComponent)”.", duration: 8)
            }
        case .failure where task.isCancelled:
            notify("Transcript cancelled. The recording is in the note.")
        case .failure(let error):
            notify("The recording is in the note, but has no transcript. \(error.localizedDescription) Try again with Markdown → Transcribe Recording.", duration: 10)
        }
    }

    // MARK: - Language

    /// The chosen language, or the first of this Mac's that can be transcribed.
    var language: Locale {
        let chosen = coordinator?.appSettings.transcriptLanguage ?? ""
        if !chosen.isEmpty, chosen != AppSettings.noTranscript { return Locale(identifier: chosen) }
        return Self.match(Locale.preferredLanguages, in: languages) ?? Locale(identifier: "en_US")
    }

    static func match(_ preferred: [String], in languages: [Locale]) -> Locale? {
        for wanted in preferred.map({ Locale(identifier: $0) }) {
            let same = languages.filter { $0.language.languageCode == wanted.language.languageCode }
            if let exact = same.first(where: { $0.region == wanted.region }) { return exact }
            // `de_DE` for a German speaker elsewhere, not the first of its kind.
            let code = wanted.language.languageCode?.identifier ?? ""
            let home = Locale.Language(identifier: code).maximalIdentifier.split(separator: "-").last.map(String.init)
            if let match = same.first(where: { $0.region?.identifier == home }) ?? same.first { return match }
        }
        return nil
    }

    static func name(of language: Locale) -> String {
        Locale(identifier: "en").localizedString(forIdentifier: language.identifier) ?? language.identifier
    }

    func loadLanguages() async {
        guard languages.isEmpty, let reader = coordinator?.aiGatekeeper.speechReader else { return }
        languages = await reader.languages().sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
    }

    private func notify(_ message: String, duration: TimeInterval = 4) {
        coordinator?.activeSession?.showStatus(message, duration: duration)
    }
}

extension WorkspaceSessionController {
    func toggleRecording() {
        let recorder = coordinator.recorder
        if recorder.recording != nil { recorder.stop() } else { Task { await recorder.start(in: self) } }
    }

    /// Transcribes the recording at the cursor, or else the first one in the note without a transcript.
    func transcribeRecording() {
        guard let tab = activeTab, tab.kind == .markdown, !requiresSaveAs(for: tab.id), let text = markdownTexts[tab.id] else { return }
        guard coordinator.appSettings.isAIEnabled else {
            showStatus("Turn on AI features in Settings → AI to transcribe recordings. They never leave this Mac.", duration: 6)
            return
        }
        let recordings = NoteRecording.all(in: text)
        guard !recordings.isEmpty else {
            showStatus("There is no recording in this note.")
            return
        }
        let cursor = markdownController(for: tab.id).textView?.selectedRange()
        let line = cursor.map { (text as NSString).lineRange(for: NSRange(location: min($0.location, (text as NSString).length), length: 0)) }
        guard let chosen = recordings.first(where: { item in line.map { NSIntersectionRange($0, item.range).length > 0 } ?? false })
            ?? recordings.first(where: { !RecordingTranscript.hasTranscript(under: $0.range, in: text) }) else {
            showStatus("Every recording here has a transcript. Put the cursor on one to transcribe it again.", duration: 6)
            return
        }
        let inside = isTabInsideWorkspace(tab)
        let file = inside
            ? makeMarkdownLinkMetaResolver(for: tab.id)?(chosen.target, chosen.isWikilink).url
            : URL(fileURLWithPath: chosen.target.removingPercentEncoding ?? chosen.target, relativeTo: tab.fileURL.deletingLastPathComponent())
        guard let file, FileManager.default.fileExists(atPath: file.path) else {
            showStatus("The recording “\(chosen.target)” was not found.")
            return
        }
        coordinator.recorder.transcribe(
            file.absoluteURL, shownAs: chosen.source,
            in: .init(note: tab.fileURL, root: inside ? workspace.rootURL : nil, session: self, tabID: tab.id)
        )
    }
}
