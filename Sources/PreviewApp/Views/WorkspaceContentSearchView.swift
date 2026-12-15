import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import SwiftUI

struct WorkspaceContentMatch: Identifiable, Sendable {
    enum Location: Sendable {
        case filename
        case markdown(NSRange)
        case pdf(page: Int, matchIndex: Int)
        case image(matchIndex: Int)
        case epub(chapter: Int, request: EPUBTextRevealRequest)
    }

    let id = UUID()
    let file: WorkspaceSearchResult
    let location: Location
    let line: Int?
    let snippet: String
    let highlight: NSRange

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
    static func search(
        _ query: String,
        options: DocumentFindOptions,
        root: URL?,
        additionalFiles: [URL],
        openMarkdown: [URL: String]
    ) throws -> [WorkspaceContentMatch] {
        let limit = 1_000
        guard let pattern = try DocumentSearchPattern(query, options: options) else { return [] }
        let files = FileSystemService().searchWorkspaceFiles(
            query: "", in: root, additionalURLs: additionalFiles, limit: Int.max
        ).sorted {
            let comparison = $0.fileName.localizedStandardCompare($1.fileName)
            if comparison == .orderedSame {
                return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
            }
            return comparison == .orderedAscending
        }

        var results: [WorkspaceContentMatch] = []
        for file in files {
            try Task.checkCancellation()
            if let range = pattern.ranges(in: file.fileName).first {
                results.append(.init(file: file, location: .filename, line: nil, snippet: file.fileName, highlight: range))
            }
            switch file.kind {
            case .markdown:
                if let text = openMarkdown[file.url] ?? (try? String(contentsOf: file.url, encoding: .utf8)) {
                    appendMatches(in: text, file: file, pattern: pattern, limit: limit, results: &results) { range, _ in
                        .markdown(range)
                    }
                }
            case .pdf:
                guard let pages = try? DocumentTextRecognition.pdfText(at: file.url) else { break }
                var matchIndex = 0
                for (index, text) in pages.enumerated() {
                    try Task.checkCancellation()
                    guard results.count < limit else { break }
                    appendMatches(in: text, file: file, pattern: pattern, limit: limit, results: &results) { _, _ in
                        defer { matchIndex += 1 }
                        return .pdf(page: index, matchIndex: matchIndex)
                    }
                }
            case .epub:
                guard let epub = try? EPUBDocumentEngine().openEPUB(at: file.url) else { break }
                for (index, chapter) in epub.chapters.enumerated() {
                    try Task.checkCancellation()
                    guard results.count < limit else { break }
                    guard let text = try? EPUBChapterText.read(from: chapter.fileURL) else { continue }
                    appendMatches(in: text, file: file, pattern: pattern, limit: limit, results: &results) { range, _ in
                        .epub(chapter: index, request: EPUBChapterText.revealRequest(for: range, in: text))
                    }
                }
            case .image:
                if let lines = try? DocumentTextRecognition.imageLines(at: file.url) {
                    var matchIndex = 0
                    appendMatches(in: lines.map(\.text).joined(separator: "\n"), file: file, pattern: pattern, limit: limit, results: &results) { _, _ in
                        defer { matchIndex += 1 }
                        return .image(matchIndex: matchIndex)
                    }
                }
            default:
                break
            }
            if results.count >= limit { break }
        }
        return Array(results.prefix(limit))
    }

    private static func appendMatches(
        in text: String,
        file: WorkspaceSearchResult,
        pattern: DocumentSearchPattern,
        limit: Int,
        results: inout [WorkspaceContentMatch],
        location: (NSRange, Int) -> WorkspaceContentMatch.Location
    ) {
        let source = text as NSString
        var lineNumber = 1
        var lineStart = 0
        for match in pattern.ranges(in: text) {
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
                file: file, location: location(match, lineNumber), line: lineNumber,
                snippet: snippet, highlight: NSRange(location: highlightLocation, length: highlightLength)
            ))
        }
    }
}

struct WorkspaceContentSearchView: View {
    @Bindable var session: WorkspaceSessionController
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var results: [WorkspaceContentMatch] = []
    @State private var status = ""

    private struct SearchRequest: Hashable {
        let query: String
        let options: DocumentFindOptions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Search Workspace…", text: $query).focused($searchFocused)
                FindOptionsControls(options: $session.findOptions)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if !status.isEmpty {
                Text(status).foregroundStyle(.secondary).font(.caption)
            }
            List(results) { match in
                Button {
                    let shouldOpenInNewTab = session.panes.count > 1
                        ? NSEvent.modifierFlags.contains(.command)
                        : true
                    session.openWorkspaceContentMatch(match, query: query, inNewTab: shouldOpenInNewTab)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(match.file.relativePath).font(.callout.weight(.medium))
                            if case .pdf(let page, _) = match.location {
                                Text("Page \(page + 1)").foregroundStyle(.secondary)
                            } else if case .epub(let chapter, _) = match.location {
                                Text("Chapter \(chapter + 1)").foregroundStyle(.secondary)
                            } else if let line = match.line {
                                Text("Line \(line)").foregroundStyle(.secondary)
                            }
                        }
                        match.highlightedSnippet.font(.caption.monospaced()).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(
                    MiddleClickAction {
                        session.openWorkspaceContentMatch(match, query: query, inNewTab: true)
                        dismiss()
                    }
                )
            }
            .listStyle(.plain)
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 420)
        .onAppear { searchFocused = true }
        .task(id: SearchRequest(query: query, options: session.findOptions)) {
            results = []
            status = query.isEmpty ? "" : "Searching…"
            guard !query.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let (query, options) = (query, session.findOptions)
                let (root, files, buffers) = session.workspaceContentSearchScope()
                let worker = Task.detached(priority: .userInitiated) {
                    try WorkspaceContentSearch.search(query, options: options, root: root, additionalFiles: files, openMarkdown: buffers)
                }
                let matches = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                results = matches
                status = matches.isEmpty ? "No matches" : ""
            } catch is CancellationError {
            } catch {
                status = "Invalid regular expression"
            }
        }
    }
}
