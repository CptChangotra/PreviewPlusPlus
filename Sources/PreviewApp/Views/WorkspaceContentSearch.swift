import AppKit
import PreviewCore
import PreviewEPUB
import SwiftUI
import Synchronization

struct WorkspaceContentMatch: Identifiable, Sendable {
    enum Location: Sendable {
        case filename
        case markdown(NSRange)
        case pdf(page: Int, matchIndex: Int, allowsCopying: Bool)
        case image(matchIndex: Int)
        case epub(chapter: Int, request: EPUBTextRevealRequest)
    }

    let id = UUID()
    let file: WorkspaceSearchResult
    let location: Location
    let line: Int?
    let snippet: String
    let highlight: NSRange
    var chapterTitle: String?

    var sourceLocation: SourceLocation {
        switch location {
        case .pdf(let page, _, _): .page(page)
        case .epub(let chapter, _): .chapter(chapter)
        case .markdown: .line((line ?? 1) - 1)
        case .filename, .image: .file
        }
    }

    var canCopy: Bool {
        if case .pdf(_, _, false) = location { return false }
        return file.url.isFileURL
    }

    func markdown(root: URL?, pods: [WorkspacePod] = []) -> String {
        let source = CitationSource(file: file.url, root: root, pods: pods)
        if case .filename = location { return sourceLocation.markdown("", source: source) }
        return sourceLocation.markdown(snippet, source: source, chapterTitle: chapterTitle)
    }

    var highlightedSnippet: Text {
        let source = snippet as NSString
        guard highlight.location != NSNotFound,
              highlight.location >= 0,
              highlight.length >= 0,
              highlight.upperBound <= source.length else {
            return Text(snippet)
        }
        let prefix = source.substring(to: highlight.location)
        let match = source.substring(with: highlight)
        let suffix = source.substring(from: highlight.upperBound)
        return Text("\(prefix)\(Text(match).bold().foregroundStyle(Color.accentColor))\(suffix)")
    }
}

enum WorkspaceContentSearch {
    static let limit = 1_000

    static func search(
        _ query: String,
        options: DocumentFindOptions,
        root: URL?,
        additionalFiles: [URL],
        pods: [WorkspacePod] = [],
        openMarkdown: [URL: String],
        kind: DocumentKind? = nil,
        untitledTitles: [URL: String] = [:],
        onBatch: ([WorkspaceContentMatch]) -> Void = { _ in }
    ) throws -> [WorkspaceContentMatch] {
        try Task.checkCancellation()
        guard let pattern = try DocumentSearchPattern(query, options: options) else { return [] }
        let files = FileSystemService().searchWorkspaceFiles(
            query: "", in: root, additionalURLs: additionalFiles, pods: pods,
            kinds: kind.map { [$0] } ?? Set(DocumentKind.searchableKinds), limit: Int.max
        )
        .map { file in
            guard let title = untitledTitles[file.url] else { return file }
            return WorkspaceSearchResult(url: file.url, relativePath: title, kind: file.kind)
        }
        var results: [WorkspaceContentMatch] = []
        var sent = 0
        var lastUpdate = ContinuousClock.now
        func publish(force: Bool = false) {
            guard results.count > sent,
                  force || sent == 0 || lastUpdate.duration(to: .now) >= .milliseconds(60) else { return }
            onBatch(Array(results[sent...]))
            sent = results.count
            lastUpdate = .now
        }

        // Keep earlier rows stable while expensive PDF and image recognition finishes.
        for file in files {
            try Task.checkCancellation()
            guard results.count < limit else { break }
            let name = untitledTitles[file.url] ?? file.fileName
            if let range = pattern.ranges(in: name, limit: 1).first {
                results.append(.init(file: file, location: .filename, line: nil, snippet: name, highlight: range))
            }
        }
        publish()
        let pdfs = PDFReadAhead(files.filter { $0.kind == .pdf }.map(\.url))
        defer { pdfs.stop() }
        // Recognizing a page takes far longer than reading one, so these files wait until all the others are searched.
        var scans: [(file: WorkspaceSearchResult, pages: Int, firstPage: Int, matchIndex: Int)] = []
        for kind in [DocumentKind.markdown, .text, .rtf, .json, .epub, .pdf, .image] {
            for file in files where file.kind == kind {
                try Task.checkCancellation()
                guard results.count < limit else { break }
                switch kind {
                case .markdown, .text, .json:
                    if let text = openMarkdown[file.url] ?? (try? String(contentsOf: file.url, encoding: .utf8)) {
                        appendMatches(in: text, file: file, pattern: pattern, results: &results) { range in .markdown(range) }
                    }
                case .rtf:
                    if let text = openMarkdown[file.url] ?? (try? RTFDocument(contentsOf: file.url).storage.string) {
                        appendMatches(in: text, file: file, pattern: pattern, results: &results) { range in .markdown(range) }
                    }
                case .pdf:
                    pdfs.start(before: file.url)
                    var matchIndex = 0
                    var firstScan: Int?
                    var scannedPages = 0
                    try? DocumentTextRecognition.visitReadyPDFText(at: file.url) { index, text, allowsCopying in
                        guard let text else {
                            firstScan = firstScan ?? index
                            scannedPages += 1
                            return true
                        }
                        // Find counts matches from the first page, so the rest of the file waits for this page.
                        guard firstScan == nil else { return true }
                        appendMatches(in: text, file: file, pattern: pattern, results: &results) { _ in
                            defer { matchIndex += 1 }
                            return .pdf(page: index, matchIndex: matchIndex, allowsCopying: allowsCopying)
                        }
                        publish()
                        return results.count < limit
                    }
                    if let firstScan { scans.append((file, scannedPages, firstScan, matchIndex)) }
                case .epub:
                    guard let epub = try? EPUBDocumentEngine().openEPUB(at: file.url) else { continue }
                    for (index, chapter) in epub.chapters.enumerated() {
                        try Task.checkCancellation()
                        guard results.count < limit else { break }
                        guard let text = try? EPUBChapterText.read(from: chapter.fileURL) else { continue }
                        appendMatches(
                            in: text, file: file, pattern: pattern, results: &results, chapterTitle: chapter.contentsTitle
                        ) { range in
                            .epub(chapter: index, request: EPUBChapterText.revealRequest(for: range, in: text))
                        }
                        publish()
                    }
                case .image:
                    scans.append((file, 1, 0, 0))
                default:
                    break
                }
                publish()
            }
            publish(force: true)
        }
        for scan in scans.enumerated().sorted(by: { ($0.element.pages, $0.offset) < ($1.element.pages, $1.offset) }).map(\.element) {
            try Task.checkCancellation()
            guard results.count < limit else { break }
            var matchIndex = scan.matchIndex
            if scan.file.kind == .image {
                guard let lines = try? DocumentTextRecognition.imageLines(at: scan.file.url) else { continue }
                appendMatches(in: lines.map(\.text).joined(separator: "\n"), file: scan.file, pattern: pattern, results: &results) { _ in
                    defer { matchIndex += 1 }
                    return .image(matchIndex: matchIndex)
                }
            } else {
                try? DocumentTextRecognition.visitPDFText(at: scan.file.url, from: scan.firstPage) { index, text, allowsCopying in
                    appendMatches(in: text, file: scan.file, pattern: pattern, results: &results) { _ in
                        defer { matchIndex += 1 }
                        return .pdf(page: index, matchIndex: matchIndex, allowsCopying: allowsCopying)
                    }
                    publish()
                    return results.count < limit
                }
            }
            publish(force: true)
        }
        try Task.checkCancellation()
        return results
    }

    /// Reads the next PDFs on other threads while the search works through them in order. Both use the same cache.
    private final class PDFReadAhead: Sendable {
        private let files: [URL]
        private let state = Mutex((next: 0, isStarted: false, isStopped: false))

        init(_ files: [URL]) { self.files = files }

        func start(before file: URL) {
            let isFirst = state.withLock { state in
                if state.next < files.count, files[state.next] == file { state.next += 1 }
                defer { state.isStarted = true }
                return !state.isStarted
            }
            guard isFirst else { return }
            for _ in 0..<min(4, files.count - 1) {
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    while let file = takeNext() {
                        try? DocumentTextRecognition.visitReadyPDFText(at: file) { _, _, _ in !state.withLock(\.isStopped) }
                    }
                }
            }
        }

        func stop() { state.withLock { $0.isStopped = true } }

        private func takeNext() -> URL? {
            state.withLock { state in
                guard !state.isStopped, state.next < files.count else { return nil }
                defer { state.next += 1 }
                return files[state.next]
            }
        }
    }

    private static func appendMatches(
        in text: String,
        file: WorkspaceSearchResult,
        pattern: DocumentSearchPattern,
        results: inout [WorkspaceContentMatch],
        chapterTitle: String? = nil,
        location: (NSRange) -> WorkspaceContentMatch.Location
    ) {
        let source = text as NSString
        var lineNumber = 1
        var lineStart = 0
        for match in pattern.ranges(in: text, limit: limit - results.count) {
            guard results.count < limit else { return }
            guard match.location != NSNotFound, match.upperBound <= source.length else { continue }
            while lineStart < match.location {
                let currentLine = source.lineRange(for: NSRange(location: lineStart, length: 0))
                guard currentLine.upperBound <= match.location else { break }
                lineStart = currentLine.upperBound
                lineNumber += 1
            }
            let lineRange = source.lineRange(for: match)
            let start = max(lineRange.location, match.location - 55)
            let end = min(lineRange.upperBound, match.upperBound + 75)
            let snippetRange = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: max(0, end - start)))
            let rawSnippet = source.substring(with: snippetRange)
            let snippet = rawSnippet
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            let snippetLength = (snippet as NSString).length
            let highlightLocation = min(max(0, match.location - snippetRange.location), snippetLength)
            let highlightLength = min(max(0, match.length), max(0, snippetLength - highlightLocation))
            results.append(.init(
                file: file, location: location(match), line: lineNumber,
                snippet: snippet, highlight: NSRange(location: highlightLocation, length: highlightLength),
                chapterTitle: chapterTitle
            ))
        }
    }
}
