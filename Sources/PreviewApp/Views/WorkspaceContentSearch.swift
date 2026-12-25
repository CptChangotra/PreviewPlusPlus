import AppKit
import PreviewCore
import PreviewEPUB
import SwiftUI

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

    func markdown(root: URL?) -> String {
        if case .filename = location { return sourceLocation.markdown("", file: file.url, root: root) }
        return sourceLocation.markdown(snippet, file: file.url, root: root, chapterTitle: chapterTitle)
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
        openMarkdown: [URL: String],
        kind: DocumentKind? = nil,
        untitledTitles: [URL: String] = [:],
        onBatch: ([WorkspaceContentMatch]) -> Void = { _ in }
    ) throws -> [WorkspaceContentMatch] {
        try Task.checkCancellation()
        guard let pattern = try DocumentSearchPattern(query, options: options) else { return [] }
        let files = FileSystemService().searchWorkspaceFiles(
            query: "", in: root, additionalURLs: additionalFiles,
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
                    var matchIndex = 0
                    try? DocumentTextRecognition.visitPDFText(at: file.url) { index, text, allowsCopying in
                        appendMatches(in: text, file: file, pattern: pattern, results: &results) { _ in
                            defer { matchIndex += 1 }
                            return .pdf(page: index, matchIndex: matchIndex, allowsCopying: allowsCopying)
                        }
                        publish()
                        return results.count < limit
                    }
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
                    if let lines = try? DocumentTextRecognition.imageLines(at: file.url) {
                        var matchIndex = 0
                        appendMatches(in: lines.map(\.text).joined(separator: "\n"), file: file, pattern: pattern, results: &results) { _ in
                            defer { matchIndex += 1 }
                            return .image(matchIndex: matchIndex)
                        }
                    }
                default:
                    break
                }
                publish()
            }
            publish(force: true)
        }
        try Task.checkCancellation()
        return results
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
