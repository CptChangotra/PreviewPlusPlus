import Foundation
import NaturalLanguage
import Observation
import PDFKit
import PreviewAI
import PreviewCore

/// The translation one tab shows. It works on one page at a time: the one being read, then the ones after it.
@MainActor @Observable
final class PDFTranslation {
    /// Why nothing can be translated.
    enum Problem: Equatable { case aiIsOff, missing, unreadable, locked, copyingNotAllowed }

    struct Paragraph: Equatable {
        let text: String
        var style = PDFParagraph.Style.body
        /// Top left of the original paragraph, in page coordinates.
        let top: CGPoint
    }

    enum Status: Equatable {
        case translated
        /// The text is shown as it is in the PDF, with the reason.
        case original(String)
        case needsDownload(Locale.Language)
        case failed(String)
    }

    struct Page: Equatable {
        var paragraphs: [Paragraph] = []
        var status: Status
    }

    /// What the pages were made from. A change starts them over, and saved translations keep that quick.
    private struct Source: Equatable {
        let path: String
        let document: ObjectIdentifier?
        let revision: Int
        let version: DocumentFileVersion?
        let target: String
        let isAllowed: Bool
    }

    private(set) var problem: Problem?
    private(set) var pageCount = 0
    private(set) var pages: [Int: Page] = [:]
    private(set) var target = Locale.Language(identifier: "en")
    /// Pages finished so far while saving a file, which needs all of them.
    private(set) var saveProgress: Int?

    /// Only the side the reader last moved leads, so the two can't push each other.
    enum Side { case pdf, translation }
    var isLinked = true {
        didSet {
            leader = nil
            gap = nil
        }
    }
    @ObservationIgnored var leader: Side? = .pdf
    /// How far the leader would have to scroll if it were the one following. More than nothing once the other
    /// side has reached its end and can't keep up. `nil` when nothing was lined up yet.
    @ObservationIgnored var gap: CGFloat?
    /// The distance the side that follows still keeps after the sides swap. The reader's next scrolling makes up
    /// for it little by little, so nothing jumps.
    @ObservationIgnored var lag: CGFloat = 0
    /// The link itself is moving the PDF, so that isn't the reader.
    @ObservationIgnored var isMovingPDF = false
    /// Where the link last put the PDF. The PDF can report that move late, once `isMovingPDF` is off again.
    @ObservationIgnored var movedPDFTo: CGFloat?
    /// Where a page's top rests in the translation's pane. The PDF beside it rests its pages there too.
    var topLine: CGFloat = 0
    /// How large the PDF beside the list draws a point, and the space it leaves between two pages and at either end.
    private(set) var pdfLayout: (scale: CGFloat, gap: CGFloat, top: CGFloat, bottom: CGFloat)?
    /// The page the list should go to next.
    var scrollTarget: Int?
    @ObservationIgnored private(set) var topPage: Int
    @ObservationIgnored private(set) var visiblePages: Set<Int> = []

    @ObservationIgnored private(set) var document: PDFDocument?
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var finished: Set<Int> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The last language a page showed clearly. A title page has too few words to tell.
    @ObservationIgnored private var usualLanguage: Locale.Language?
    @ObservationIgnored private let gatekeeper: AIGatekeeper
    @ObservationIgnored private let store: WorkspaceStore

    init(page: Int, gatekeeper: AIGatekeeper, store: WorkspaceStore) {
        topPage = page
        scrollTarget = page
        self.gatekeeper = gatekeeper
        self.store = store
    }

    var isWorking: Bool { task != nil }

    /// The shape of the PDF's page as displayed. One very long page, such as a saved website, counts as two squares.
    func heightToWidth(ofPage index: Int) -> CGFloat {
        guard let page = document?.page(at: index) else { return 0 }
        let size = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).size
        return size.width > 0 ? min(size.height / size.width, 2) : 0
    }

    /// The least height of a translated page. Beside the PDF, with `TranslationPlaces.gap` added, it takes as much
    /// room as the PDF's page does there, so both sides stay level from one page to the next. A PDF zoomed far in or
    /// out is only followed part of the way.
    func pageHeight(_ index: Int, width: CGFloat) -> CGFloat {
        let usual = width * heightToWidth(ofPage: index)
        guard let pdfLayout, let page = document?.page(at: index) else { return usual }
        let height = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).height * pdfLayout.scale
        return min(max(height + pdfLayout.gap - TranslationPlaces.gap, usual / 2), usual * 1.5)
    }

    /// The space before the first page and after the last one, so both sides stop at the same place.
    var endSpaces: (top: CGFloat, bottom: CGFloat) {
        guard let pdfLayout else { return (0, 60) }
        // `pageHeight` took the difference between the two gaps off the last page.
        return (pdfLayout.top, max(0, pdfLayout.bottom + TranslationPlaces.gap - pdfLayout.gap))
    }

    /// Takes the measures of a page the PDF shows, or `nil` once the PDF isn't beside the list.
    func measure(
        _ span: (top: CGFloat, height: CGFloat?, end: CGFloat)?, ofPage index: Int, ends: (top: CGFloat, bottom: CGFloat)? = nil
    ) {
        guard let span, let height = span.height, let page = document?.page(at: index) else {
            if pdfLayout != nil { pdfLayout = nil }
            return
        }
        let points = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).height
        guard points > 0 else { return }
        // Nothing follows the last page.
        let gap = index + 1 < pageCount ? span.end - span.top - height : pdfLayout?.gap ?? TranslationPlaces.gap
        let ends = ends ?? (gap / 2, gap / 2)
        if let pdfLayout, abs(pdfLayout.scale * points - height) < 0.5, abs(pdfLayout.gap - gap) < 0.5,
           abs(pdfLayout.top - ends.top) < 0.5, abs(pdfLayout.bottom - ends.bottom) < 0.5 { return }
        pdfLayout = (height / points, gap, ends.top, ends.bottom)
    }

    // MARK: - Source

    /// `open` is the PDF as it is in its own tab, with any page changes not saved yet. Without one the file is read.
    func update(path: String, open: PDFDocument?, revision: Int, target: Locale.Language) {
        let url = URL(fileURLWithPath: path)
        let isAllowed = gatekeeper.isAIEnabled
        let version = open == nil ? try? DocumentFileVersion.read(at: url, includeDigest: false) : nil
        let next = Source(
            path: path, document: open.map(ObjectIdentifier.init), revision: revision, version: version,
            target: target.maximalIdentifier, isAllowed: isAllowed
        )
        guard next != source else { return }
        let previous = source
        source = next
        task?.cancel()
        task = nil
        finished = []
        if previous?.target != next.target { pages = [:] }
        if previous?.target != next.target || !isAllowed { cancelSave() }
        self.target = target

        if let open {
            document = open
        } else if let document, document.isEncrypted, !document.isLocked, previous?.path == path,
                  previous?.version == nil || previous?.version == version {
            // The password was typed in the PDF's own tab, which has closed. Keep reading what it unlocked.
        } else {
            document = PDFDocument(url: url)
        }
        problem = if !isAllowed {
            .aiIsOff
        } else if let document {
            document.isLocked ? .locked : (document.allowsCopying ? nil : .copyingNotAllowed)
        } else {
            FileManager.default.fileExists(atPath: path) ? .unreadable : .missing
        }
        pageCount = problem == nil ? document?.pageCount ?? 0 : 0
        if problem != nil {
            pages = [:]
            cancelSave()
        }
        pages = pages.filter { $0.key < pageCount }
        start()
    }

    func stop() {
        task?.cancel()
        task = nil
        cancelSave()
    }

    /// Tries again the pages that failed or were waiting for a language.
    func retry() {
        for (index, page) in pages {
            switch page.status {
            case .failed, .needsDownload:
                pages[index] = nil
                finished.remove(index)
            case .translated, .original:
                break
            }
        }
        start()
    }

    // MARK: - Pages

    func didShow(top: Int, pages: Set<Int>) {
        topPage = top
        visiblePages = pages
        start()
    }

    private func nextPage() -> Int? {
        let wanted = [topPage] + visiblePages.sorted() + [topPage + 1, topPage + 2]
        if let page = wanted.first(where: { $0 < pageCount && !finished.contains($0) }) { return page }
        return saveProgress == nil ? nil : (0..<pageCount).first { !finished.contains($0) }
    }

    private func start() {
        guard task == nil, problem == nil, nextPage() != nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled, let index = self?.nextPage() {
                let page = await self?.translate(index)
                guard !Task.isCancelled, let self else { return }
                guard let page else { break }
                finished.insert(index)
                if pages[index] != page { pages[index] = page }
                if saveProgress != nil { saveProgress = finished.count }
            }
            if !Task.isCancelled { self?.task = nil }
        }
    }

    /// `nil` when the work was cancelled or AI features were turned off.
    private func translate(_ index: Int) async -> Page? {
        guard let document else { return nil }
        do {
            let found = try await PDFParagraphs.find(onPage: index, of: document)
            guard !found.isEmpty else { return Page(status: .original("No text found on this page.")) }
            let original = found.map { Paragraph(text: $0.text, style: $0.style, top: $0.top) }
            guard let language = language(of: found.map(\.text).joined(separator: "\n")) else {
                return Page(paragraphs: original, status: .original("The language of this page is not clear, so it is not translated."))
            }
            if Self.isSame(language, target) {
                return Page(paragraphs: original, status: .original("This page is already in \(Self.name(of: language))."))
            }

            let translator = gatekeeper.translator
            let keys = found.map { key(for: $0, from: language, engine: translator.engine) }
            var translations: [String: String] = [:]
            var missing: [(key: String, text: String)] = []
            for (key, text) in zip(keys, found.map(\.text)) where translations[key] == nil && !missing.contains(where: { $0.key == key }) {
                // Page numbers and rules have nothing to translate.
                guard text.contains(where: \.isLetter) else { translations[key] = text; continue }
                translations[key] = try? store.savedTranslation(forKey: key)
                if translations[key] == nil { missing.append((key, text)) }
            }
            if !missing.isEmpty {
                switch await translator.readiness(from: language, to: target) {
                case .ready: break
                case .needsDownload: return Page(status: .needsDownload(language))
                case .unsupported:
                    let pair = "\(Self.name(of: language)) into \(Self.name(of: target))"
                    return Page(paragraphs: original, status: .original("Apple can't translate \(pair)."))
                }
                let new = try await gatekeeper.translate(missing.map(\.text), from: language, to: target)
                try Task.checkCancellation()
                let saved = Dictionary(uniqueKeysWithValues: zip(missing.map(\.key), new))
                translations.merge(saved) { $1 }
                // A translation that could not be kept is only made again next time.
                try? store.saveTranslations(saved)
            }
            return Page(
                paragraphs: zip(keys, original).map { key, paragraph in
                    Paragraph(text: translations[key] ?? paragraph.text, style: paragraph.style, top: paragraph.top)
                },
                status: .translated
            )
        } catch {
            if Task.isCancelled || error as? AIServiceError == .aiDisabledByUser { return nil }
            return Page(status: .failed(error.localizedDescription))
        }
    }

    private func key(for paragraph: PDFParagraph, from language: Locale.Language, engine: String) -> String {
        WorkspaceStore.translationKey(
            for: paragraph.text, style: paragraph.style,
            from: language.maximalIdentifier, to: target.maximalIdentifier, engine: engine
        )
    }

    // MARK: - Languages

    private func language(of text: String) -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.key != .undetermined else { return usualLanguage }
        let language = Locale.Language(identifier: best.key.rawValue)
        guard best.value > 0.8, text.count > 60 else { return usualLanguage ?? language }
        usualLanguage = language
        return language
    }

    /// English for the US and the UK count as the same. Simplified and Traditional Chinese do not.
    static func isSame(_ a: Locale.Language, _ b: Locale.Language) -> Bool {
        let a = Locale.Language(identifier: a.maximalIdentifier), b = Locale.Language(identifier: b.maximalIdentifier)
        return a.languageCode == b.languageCode && a.script == b.script
    }

    /// The language without its region, since the choice is between languages.
    static func withoutRegion(_ language: Locale.Language) -> Locale.Language {
        let full = Locale.Language(identifier: language.maximalIdentifier)
        return Locale.Language(languageCode: full.languageCode, script: full.script)
    }

    /// Chinese is the one language offered in two scripts, so only its name says which.
    static func name(of language: Locale.Language) -> String {
        let plain = withoutRegion(language)
        let identifier = plain.languageCode == .chinese ? plain.maximalIdentifier.split(separator: "-").prefix(2).joined(separator: "-")
            : plain.languageCode?.identifier ?? language.minimalIdentifier
        return Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? identifier
    }

    // MARK: - Linked scrolling

    /// The paragraphs to line up on both sides, and how far down the page each starts, from 0 to 1.
    func paragraphStarts(onPage index: Int) -> [(paragraph: Int, start: CGFloat)] {
        guard let page = document?.page(at: index), let paragraphs = pages[index]?.paragraphs else { return [] }
        // Measure as displayed, since a rotated page's own coordinates run sideways.
        let toDisplay = page.transform(for: .cropBox)
        let bounds = page.bounds(for: .cropBox).applying(toDisplay)
        guard bounds.height > 0 else { return [] }
        return Self.inOrder(paragraphs.map { (bounds.maxY - $0.top.applying(toDisplay).y) / bounds.height })
    }

    /// Leaves out a paragraph beside the one before it, as in a table, and all of them when the text goes back up
    /// for another column.
    static func inOrder(_ starts: [CGFloat]) -> [(paragraph: Int, start: CGFloat)] {
        let least: CGFloat = 0.01
        var found: [(paragraph: Int, start: CGFloat)] = []
        for (paragraph, start) in starts.enumerated() {
            let last = found.last?.start ?? 0
            if start < last - least { return [] }
            if start > last + least, start < 1 - least { found.append((paragraph, start)) }
        }
        return found
    }

    /// The page's two ends, and only those paragraphs that sit far from their original. Matching the others too would
    /// shift the whole page a little up and down while it scrolls.
    static func placesToMatch(pdf: [CGFloat], list: [CGFloat]) -> (pdf: [CGFloat], list: [CGFloat]) {
        guard pdf.count == list.count, pdf.count > 2 else { return (pdf, list) }
        let kept = pdf.indices.filter {
            $0 == 0 || $0 == pdf.count - 1 || abs((list[$0] - list[0]) - (pdf[$0] - pdf[0])) > 48
        }
        return (kept.map { pdf[$0] }, kept.map { list[$0] })
    }

    /// How far one side has to scroll to show what the other has at its top line. Both lists give the distances
    /// of the same places below that line, so a line halfway between two of them stays halfway on both sides.
    static func distance(for following: [CGFloat], toMatch leading: [CGFloat]) -> CGFloat? {
        guard leading.count == following.count, leading.count > 1 else { return nil }
        // Above the first page.
        if leading[0] > 0 { return following[0] - leading[0] }
        let next = max(1, leading.firstIndex { $0 > 0 } ?? leading.count - 1)
        let length = leading[next] - leading[next - 1]
        let part = length > 0 ? min(max(-leading[next - 1] / length, 0), 1) : 0
        return following[next - 1] + part * (following[next] - following[next - 1])
    }

    // MARK: - Saving

    /// Translates the rest of the PDF first, then hands over the whole text once.
    func save(title: String, then finish: @escaping @MainActor (Result<String, SaveError>) -> Void) {
        guard problem == nil, saveTask == nil else { return }
        saveProgress = 0
        retry()
        saveProgress = finished.count
        saveTask = Task { [weak self] in
            // An edit to the PDF starts the pages over with another task.
            while !Task.isCancelled, let task = self?.task { await task.value }
            guard !Task.isCancelled, let self else { return }
            saveTask = nil
            saveProgress = nil
            let unfinished = (0..<pageCount).first { index in
                switch pages[index]?.status {
                case .translated, .original: false
                case .needsDownload, .failed, nil: true
                }
            }
            if let unfinished {
                finish(.failure(SaveError(page: unfinished + 1)))
            } else {
                let texts = (0..<pageCount).map { pages[$0]?.paragraphs ?? [] }
                finish(.success(TranslationMarkdown.text(title: title, language: Self.name(of: target), pages: texts)))
            }
        }
    }

    struct SaveError: Error { let page: Int }

    func cancelSave() {
        saveTask?.cancel()
        saveTask = nil
        saveProgress = nil
    }
}

enum TranslationMarkdown {
    static func text(title: String, language: String, pages: [[PDFTranslation.Paragraph]]) -> String {
        var blocks = ["# \(escape(title))", "*Machine translation into \(language) by Apple. It can contain mistakes or leave things out.*"]
        for (index, paragraphs) in pages.enumerated() where !paragraphs.isEmpty {
            blocks.append("## Page \(index + 1)")
            var previous = PDFParagraph.Style.body
            for paragraph in paragraphs {
                let text = escape(paragraph.text)
                switch paragraph.style {
                case .body:
                    blocks.append(text)
                case .heading(let level):
                    // Below the page's own heading. A "#" at the end would be dropped as decoration.
                    blocks.append(String(repeating: "#", count: level + 2) + " " + text.replacing(/#$/, with: "\\#"))
                case .listItem(let marker):
                    let item = "\(listMarker(marker)) \(text)"
                    // Items of one list follow each other without an empty line.
                    if case .listItem = previous { blocks[blocks.count - 1] += "\n" + item } else { blocks.append(item) }
                }
                previous = paragraph.style
            }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// Markdown knows "4." and "4)", so "(4)" and "4、" become "4.".
    private static func listMarker(_ marker: String) -> String {
        let number = marker.filter { $0.isASCII && $0.isNumber }
        guard !number.isEmpty else { return "-" }
        return marker == number + ")" ? marker : number + "."
    }

    /// Keeps characters from the PDF from turning into formatting.
    static func escape(_ text: String) -> String {
        let line = text.replacing(/\s*\n\s*/, with: " ").replacing(/[\\`*_<>$|~]/) { "\\\($0.output)" }
        if line.contains(/^([#+\-=]|\[[^\]]+\]:)/) { return "\\" + line }
        return line.replacing(/^(\d{1,9})([.)])(?=\s|$)/) { "\($0.output.1)\\\($0.output.2)" }
    }
}
