import AppKit
import NaturalLanguage
import Observation
import PreviewAI
import PreviewCore
import PreviewMarkdown

/// The translation of a note, a text file, or a rich text file. It starts with the passages on screen, and shows the
/// original's words until theirs are ready.
@MainActor @Observable
final class DocumentTranslation: OpenTranslation {
    enum Content: Equatable {
        case markdown(String), text(String), rich(NSAttributedString)

        var string: String {
            switch self {
            case .markdown(let text), .text(let text): text
            case .rich(let text): text.string
            }
        }
    }

    private enum Passages {
        case markdown(MarkdownTranslation), text(PlainTextTranslation), rich(RichTextTranslation)

        var segments: [TranslationSegment] {
            switch self {
            case .markdown(let passages): passages.segments
            case .text(let passages): passages.segments
            case .rich(let passages): passages.segments
            }
        }
    }

    /// The same words need another translation when some of them are a link, which can't be lost.
    private struct Words: Hashable {
        let runs: [TranslationRun]
        let links: Set<Int>

        init(_ segment: TranslationSegment) {
            runs = segment.runs
            links = segment.links
        }
    }

    enum Status: Equatable {
        case working, translated
        /// The text is shown as it is in the file, with the reason.
        case original(String)
        case needsDownload(Locale.Language)
        case failed(String)
    }

    private(set) var problem: PDFTranslation.Problem?
    private(set) var status = Status.working
    private(set) var target = Locale.Language(identifier: "en")
    /// What a note or a text file shows.
    private(set) var text = ""
    /// What a rich text file shows. Its view draws from this directly.
    @ObservationIgnored let richDocument = RTFDocument(readOnly: NSTextStorage(), reason: "A translation can't be edited.")
    private var richText: NSTextStorage { richDocument.storage }
    /// Counts up when the shown text changes.
    private(set) var revision = 0
    private(set) var isSaving = false
    private(set) var translatedCount = 0
    /// Passages that stay in the original's words because the translator could not handle them.
    var failedCount: Int { passages?.segments.count { failed.contains(Words($0)) } ?? 0 }
    var isLinked = true
    /// A place in the original to go to, once its text is there.
    var scrollTarget: Int?

    /// Where each passage is in the original, and in the text shown.
    @ObservationIgnored private(set) var places: [(original: NSRange, shown: NSRange)] = []
    @ObservationIgnored private(set) var originalLength = 0
    @ObservationIgnored private(set) var shownLength = 0
    /// The passages on screen, which come first.
    @ObservationIgnored private var visible = 0..<1

    /// The view of the translation. Editing the original goes through a controller of its own.
    @ObservationIgnored let controller = MarkdownEditorController()
    @ObservationIgnored let links = LinkedTexts()
    /// How far down the translation starts, below its bar. The original beside it starts there too.
    var topLine: CGFloat = 0
    /// Where the reader is: a passage, and how far below its start. The view goes back there when the text changes.
    @ObservationIgnored var reading: (passage: Int, offset: CGFloat)
    /// The text the view was last put in place for.
    @ObservationIgnored var settledRevision: Int?
    @ObservationIgnored var settling: Task<Void, Never>?
    @ObservationIgnored var keepingPlace: Task<Void, Never>?

    @ObservationIgnored private var path: String?
    @ObservationIgnored private(set) var content: Content?
    @ObservationIgnored private var isAllowed = false
    @ObservationIgnored private var passages: Passages?
    @ObservationIgnored private var language: Locale.Language?
    /// Finished passages by their original, so an edit only sends what it changed.
    @ObservationIgnored private var known: [Words: [TranslationRun]] = [:]
    @ObservationIgnored private var failed: Set<Words> = []
    /// After this many in a row, the translator itself is taken to be broken.
    @ObservationIgnored private var failuresInARow = 0
    private static let failureLimit = 8
    @ObservationIgnored private var isShown: [Bool] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let gatekeeper: AIGatekeeper
    @ObservationIgnored private let store: WorkspaceStore

    init(passage: Int = 0, gatekeeper: AIGatekeeper, store: WorkspaceStore) {
        reading = (passage, 0)
        visible = passage..<passage + 1
        self.gatekeeper = gatekeeper
        self.store = store
    }

    var isWorking: Bool { task != nil }
    var isBusy: Bool { problem == nil && status == .working }
    var canSave: Bool { problem == nil && passages != nil }
    var savingProgress: (done: Int, total: Int)? { isSaving ? (translatedCount, places.count) : nil }

    // MARK: - Source

    /// `content` is the document as it is in its own tab, with edits not saved yet, or as it is on disk.
    func update(path: String, content: Content?, target: Locale.Language) {
        let isAllowed = gatekeeper.isAIEnabled
        let sameTarget = target.maximalIdentifier == self.target.maximalIdentifier
        guard path != self.path || content != self.content || isAllowed != self.isAllowed || !sameTarget else { return }
        let isEdit = path == self.path && sameTarget && isAllowed == self.isAllowed && self.content != nil && passages != nil
        self.path = path
        self.content = content
        self.isAllowed = isAllowed
        self.target = target
        if !sameTarget {
            known = [:]
            cancelSave()
        }
        task?.cancel()
        task = nil
        problem = if !isAllowed {
            .aiIsOff
        } else if content == nil {
            FileManager.default.fileExists(atPath: path) ? .unreadable : .missing
        } else {
            nil
        }
        guard problem == nil, let content else {
            passages = nil
            places = []
            cancelSave()
            return
        }
        task = Task { [weak self] in
            // Someone is typing. Each new key starts the wait over.
            if isEdit { try? await Task.sleep(for: .milliseconds(600)) }
            guard !Task.isCancelled else { return }
            let passages = await Self.split(content)
            guard !Task.isCancelled, let self else { return }
            open(passages, of: content)
            await work()
        }
    }

    private static func split(_ content: Content) async -> Passages {
        switch content {
        case .markdown(let text): .markdown(await Task.detached(priority: .userInitiated) { MarkdownTranslation(text) }.value)
        case .text(let text): .text(await Task.detached(priority: .userInitiated) { PlainTextTranslation(text) }.value)
        case .rich(let text): .rich(RichTextTranslation(text))
        }
    }

    private func open(_ passages: Passages, of content: Content) {
        self.passages = passages
        places = passages.segments.map { ($0.range, $0.range) }
        originalLength = content.string.utf16.count
        isShown = Array(repeating: false, count: places.count)
        forgetFailures()
        let found = language(of: content)
        if let language, let found, !PDFTranslation.isSame(language, found) { known = [:] }
        language = found
        if case .rich(let passages) = passages { richText.setAttributedString(passages.source) }
        show(original: content)
    }

    func stop() {
        task?.cancel()
        task = nil
        settling?.cancel()
        keepingPlace?.cancel()
        cancelSave()
        controller.releaseViews()
    }

    /// Tries again after a failure or a download.
    func retry() {
        forgetFailures()
        // Work that is still going on gets to them as well.
        if task != nil, case .failed = status { status = .working }
        start()
    }

    private func start() {
        guard task == nil, problem == nil, passages != nil else { return }
        task = Task { [weak self] in await self?.work() }
    }

    private func forgetFailures() {
        failed = []
        failuresInARow = 0
    }

    /// The passage a character of the original is in, or the next one. A heading's marks come before its words.
    func passage(atOriginal character: Int) -> Int {
        places.firstIndex { $0.original.upperBound > character } ?? max(0, places.count - 1)
    }

    func didShow(_ range: Range<Int>) {
        guard range != visible, !range.isEmpty else { return }
        visible = range
        if canGoOn, !nextPassages().isEmpty { start() }
    }

    // MARK: - Work

    /// There may be more to translate, and asking again could work.
    private var canGoOn: Bool {
        switch status {
        case .working, .translated: true
        case .failed: failuresInARow < Self.failureLimit
        default: false
        }
    }

    private func nextPassages() -> [Int] {
        guard let segments = passages?.segments else { return [] }
        // About two screens ahead, so the text is there by the time a reader is.
        let ahead = visible.lowerBound..<(visible.upperBound + max(20, visible.count * 2))
        var next: [Int] = []
        for range in [ahead.clamped(to: 0..<segments.count)] + (isSaving ? [0..<segments.count] : []) {
            for index in range where !next.contains(index) {
                let words = Words(segments[index])
                guard known[words] == nil, !failed.contains(words) else { continue }
                next.append(index)
                if next.count == 8 { return next }
            }
        }
        return next
    }

    private func work() async {
        defer { if !Task.isCancelled { task = nil } }
        guard let passages else { return }
        let segments = passages.segments
        guard !segments.isEmpty else { return status = .original("This document has no text to translate.") }
        guard let language else {
            return status = .original("The language of this document is not clear, so it is not translated.")
        }
        if PDFTranslation.isSame(language, target) {
            return status = .original("This document is already in \(PDFTranslation.name(of: language)).")
        }
        if failed.isEmpty { status = .working }
        var lastShown = ContinuousClock.now - .seconds(1)
        do {
            while !Task.isCancelled {
                let next = nextPassages()
                if next.isEmpty { break }
                try await translate(next.map { segments[$0] }, from: language)
                guard !Task.isCancelled else { return }
                // Each change lays the text out again, so they come about once a second.
                if ContinuousClock.now - lastShown > .seconds(0.8) {
                    show()
                    lastShown = .now
                }
            }
            guard !Task.isCancelled else { return }
            show()
            if failed.isEmpty { status = .translated }
        } catch NeedsDownload.languages {
            show()
            status = .needsDownload(language)
        } catch NeedsDownload.unsupported {
            status = .original("Apple can't translate \(PDFTranslation.name(of: language)) into \(PDFTranslation.name(of: target)).")
        } catch {
            if Task.isCancelled || error as? AIServiceError == .aiDisabledByUser { return }
            show()
            status = .failed(error.localizedDescription)
        }
    }

    private enum NeedsDownload: Error { case languages, unsupported }

    private func translate(_ segments: [TranslationSegment], from language: Locale.Language) async throws {
        let translator = gatekeeper.translator
        var missing: [TranslationSegment] = []
        for segment in segments where known[Words(segment)] == nil {
            if let saved = try? store.savedTranslation(forKey: key(for: segment, from: language, engine: translator.engine)),
               let runs = Self.runs(from: saved, isPlain: segment.runs.isPlain) {
                known[Words(segment)] = runs
            } else if !missing.contains(where: { Words($0) == Words(segment) }) {
                missing.append(segment)
            }
        }
        guard !missing.isEmpty else { return }
        switch await translator.readiness(from: language, to: target) {
        case .ready: break
        case .needsDownload: throw NeedsDownload.languages
        case .unsupported: throw NeedsDownload.unsupported
        }
        var saved: [String: String] = [:]
        // A translation that could not be kept is only made again next time.
        defer { if !saved.isEmpty { try? store.saveTranslations(saved) } }
        func finish(_ segment: TranslationSegment, _ result: [TranslationRun], isFinal: Bool = true) {
            known[Words(segment)] = result
            failuresInARow = 0
            guard isFinal else { return }
            saved[key(for: segment, from: language, engine: translator.engine)] = Self.savedText(of: result, isPlain: segment.runs.isPlain)
        }
        let plain = missing.filter(\.runs.isPlain)
        if !plain.isEmpty, let texts = try? await gatekeeper.translate(plain.map(\.runs.text), from: language, to: target) {
            try Task.checkCancellation()
            for (segment, text) in zip(plain, texts) { finish(segment, [TranslationRun(text)]) }
        }
        // One at a time, so a passage that fails doesn't stop the others.
        for segment in missing where known[Words(segment)] == nil {
            try Task.checkCancellation()
            do {
                let result = try await gatekeeper.translate(segment, from: language, to: target)
                try Task.checkCancellation()
                finish(segment, result.runs, isFinal: result.isFinal)
            } catch {
                if Task.isCancelled || error as? AIServiceError == .aiDisabledByUser { throw error }
                failed.insert(Words(segment))
                failuresInARow += 1
                status = .failed(error.localizedDescription)
                if failuresInARow >= Self.failureLimit { throw error }
            }
        }
    }

    // MARK: - Saved translations

    /// Plain passages share their saved translations with PDFs.
    private func key(for segment: TranslationSegment, from language: Locale.Language, engine: String) -> String {
        let runs = segment.runs, links = segment.links.sorted().map { " link \($0)" }.joined()
        return WorkspaceStore.translationKey(
            for: (Self.savedText(of: runs, isPlain: runs.isPlain) ?? runs.text) + links, style: .body,
            from: language.maximalIdentifier, to: target.maximalIdentifier, engine: runs.isPlain ? engine : engine + ".formatted"
        )
    }

    private static func savedText(of runs: [TranslationRun], isPlain: Bool) -> String? {
        if isPlain { return runs.text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(runs)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func runs(from saved: String, isPlain: Bool) -> [TranslationRun]? {
        isPlain ? [TranslationRun(saved)] : try? JSONDecoder().decode([TranslationRun].self, from: Data(saved.utf8))
    }

    // MARK: - Shown text

    /// Puts in the passages that are ready, and moves the places of those after them.
    private func show(original: Content? = nil) {
        guard let passages else { return }
        let segments = passages.segments
        let shown: NSMutableString? = switch original {
        case .markdown(let text), .text(let text): NSMutableString(string: text)
        case .rich: nil
        case nil: { if case .rich = passages { nil } else { NSMutableString(string: text) } }()
        }
        var changed = original != nil
        var added: [Int: Int] = [:]
        richText.beginEditing()
        for index in segments.indices.reversed() where !isShown[index] {
            guard let runs = known[Words(segments[index])] else { continue }
            let range = places[index].shown
            let length: Int
            switch passages {
            case .markdown(let passages):
                let replacement = passages.replacement(for: index, runs: runs)
                shown?.replaceCharacters(in: range, with: replacement)
                length = replacement.utf16.count
            case .text:
                shown?.replaceCharacters(in: range, with: runs.text)
                length = runs.text.utf16.count
            case .rich(let passages):
                let replacement = passages.replacement(for: index, runs: runs)
                richText.replaceCharacters(in: range, with: replacement)
                length = replacement.length
            }
            places[index].shown.length = length
            added[index] = length - range.length
            isShown[index] = true
            changed = true
        }
        richText.endEditing()
        guard changed else { return }
        var shift = 0
        for index in places.indices {
            places[index].shown.location += shift
            shift += added[index] ?? 0
        }
        if let shown { text = shown as String }
        shownLength = shown?.length ?? richText.length
        translatedCount = isShown.count { $0 }
        revision += 1
    }

    private func language(of content: Content) -> Locale.Language? {
        // The words alone, since code and addresses read like English.
        var sample = ""
        for segment in passages?.segments ?? [] {
            sample += segment.runs.filter { !$0.isKept }.map(\.text).joined() + "\n"
            if sample.count > 20_000 { break }
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.key != .undetermined else { return nil }
        // A few words typed into a longer document don't make it another language.
        if best.value <= 0.8 || sample.count <= 60, let language { return language }
        return Locale.Language(identifier: best.key.rawValue)
    }

    // MARK: - Saving

    struct SaveError: Error {}

    /// Translates the rest first, then hands over the whole document once. Passages that fail stay as they were.
    func save(then finish: @escaping @MainActor (Result<Content, SaveError>) -> Void) {
        guard canSave, saveTask == nil else { return }
        isSaving = true
        retry()
        saveTask = Task { [weak self] in
            // An edit starts the work over with another task.
            while !Task.isCancelled, let task = self?.task { await task.value }
            // The task may have looked for work just before saving began.
            if !Task.isCancelled, let self, canGoOn, !nextPassages().isEmpty {
                start()
                while !Task.isCancelled, let task = self.task { await task.value }
            }
            guard !Task.isCancelled, let self else { return }
            let isDone = switch status {
            case .translated, .original: true
            case .failed: canGoOn && translatedCount > 0 && nextPassages().isEmpty
            default: false
            }
            saveTask = nil
            isSaving = false
            guard isDone, let passages else { return finish(.failure(SaveError())) }
            switch passages {
            case .markdown: finish(.success(.markdown(MarkdownTranslation.relinkingHeadings(in: text, from: content?.string ?? text))))
            case .text: finish(.success(.text(text)))
            case .rich: finish(.success(.rich(NSAttributedString(attributedString: richText))))
            }
        }
    }

    func cancelSave() {
        saveTask?.cancel()
        saveTask = nil
        isSaving = false
    }
}
