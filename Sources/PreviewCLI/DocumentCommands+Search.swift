import Foundation
import PreviewCore
import PreviewEPUB

/// What `ppp search` prints. Everything the search left out is counted here, because an agent may never see stderr.
struct DocumentSearchReport: Encodable {
    /// Numbers start at 1, as in `ppp annotations` and in the app's `#page=`, `#chapter=`, and `#line=` links.
    struct Match: Encodable {
        let path: String
        let kind: DocumentKind
        var page: Int?
        var chapter: Int?
        var line: Int?
        let snippet: String
    }

    struct Unreadable: Encodable {
        let path: String
        let reason: String
    }

    struct NeedsOCR: Encodable, Equatable {
        var images = 0
        /// PDF pages without text of their own: scans, and blank pages.
        var pdfPages = 0
    }

    var matches: [Match] = []
    var truncated = false
    var unreadable: [Unreadable] = []
    var needsOCR = NeedsOCR()
}

extension DocumentCommands {
    /// Small enough for an agent to read the whole answer.
    static let searchLimit = 100

    static func runSearch(_ arguments: [String]) -> Int32 {
        let recognizesText = arguments.contains("--ocr")
        let values = arguments.filter { $0 != "--ocr" }
        guard (1...2).contains(values.count), !values.contains(where: { $0.hasPrefix("--") }),
              !values[0].allSatisfy(\.isWhitespace) else {
            stderr("Usage: ppp search <text> [folder or file] [--ocr]")
            return 64
        }
        let url = URL(fileURLWithPath: values.count == 2 ? values[1] : FileManager.default.currentDirectoryPath)
            .standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else {
            stderr("File or folder not found: \(url.path)")
            return 66
        }
        guard directory.boolValue || DocumentKind.detect(for: url) != .unsupported else {
            stderr("Unsupported format for search: \(url.lastPathComponent)")
            return 65
        }
        do {
            if directory.boolValue { _ = try FileManager.default.contentsOfDirectory(atPath: url.path) }
            let report = try search(for: values[0], at: url, recognizesText: recognizesText)
            for file in report.unreadable { stderr("Could not search \(file.path): \(file.reason)") }
            try output(report)
            return 0
        } catch {
            stderr(error.localizedDescription)
            return 74
        }
    }

    /// Searches one file, or the files `ppp list` shows for a folder.
    static func search(
        for query: String, at url: URL, recognizesText: Bool = false, limit: Int = searchLimit
    ) throws -> DocumentSearchReport {
        var report = DocumentSearchReport()
        // A PDF or book breaks lines anywhere, so any whitespace may stand between two words.
        var options = DocumentFindOptions()
        options.regularExpression = true
        let words = query.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard let pattern = try DocumentSearchPattern(words.joined(separator: #"\s+"#), options: options) else { return report }

        for file in filesToSearch(at: url, report: &report) {
            guard !report.truncated else { break }
            do {
                try autoreleasepool {
                    try search(file, for: pattern, recognizesText: recognizesText, limit: limit, report: &report)
                }
            } catch {
                report.unreadable.append(.init(path: file.path, reason: error.localizedDescription))
            }
        }
        return report
    }

    private static func filesToSearch(at url: URL, report: inout DocumentSearchReport) -> [URL] {
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        // An unpacked book is a folder that opens as a file.
        guard isFolder, url.pathExtension.lowercased() != "epub" else { return [url] }
        var files: [URL] = []
        func visit(_ nodes: [FileTreeNode]) {
            for node in nodes {
                if node.canOpen {
                    files.append(node.url)
                } else if node.isDirectory, !node.children.isEmpty {
                    visit(node.children)
                } else if node.isDirectory {
                    // The tree shows a folder that macOS refuses to list as an empty one.
                    do {
                        _ = try FileManager.default.contentsOfDirectory(atPath: node.url.path)
                    } catch {
                        report.unreadable.append(.init(path: node.url.path, reason: error.localizedDescription))
                    }
                }
            }
        }
        visit(FileSystemService().buildTree(at: url))
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func search(
        _ url: URL, for pattern: DocumentSearchPattern, recognizesText: Bool, limit: Int,
        report: inout DocumentSearchReport
    ) throws {
        let kind = DocumentKind.detect(for: url)

        /// Returns false once there are more matches than fit.
        func addMatches(in text: String, page: Int? = nil, chapter: Int? = nil, countsLines: Bool = false) -> Bool {
            let source = text as NSString
            var line = 1
            var lineStart = 0
            for match in pattern.ranges(in: text, limit: limit - report.matches.count + 1) {
                guard report.matches.count < limit else {
                    report.truncated = true
                    return false
                }
                while countsLines, lineStart < match.location {
                    let next = source.lineRange(for: NSRange(location: lineStart, length: 0)).upperBound
                    guard next <= match.location else { break }
                    lineStart = next
                    line += 1
                }
                report.matches.append(.init(
                    path: url.path, kind: kind, page: page, chapter: chapter, line: countsLines ? line : nil,
                    snippet: snippet(around: match, in: source)
                ))
            }
            return true
        }

        switch kind {
        case .markdown, .text, .json:
            _ = addMatches(in: try String(contentsOf: url, encoding: .utf8), countsLines: true)
        case .rtf:
            _ = addMatches(in: try RTFDocument(contentsOf: url).storage.string, countsLines: true)
        case .pdf:
            try DocumentTextRecognition.visitPDFText(at: url, recognizeScanned: recognizesText) { index, text, _ in
                if !recognizesText, text.allSatisfy(\.isWhitespace) { report.needsOCR.pdfPages += 1 }
                return addMatches(in: text, page: index + 1)
            }
        case .epub:
            for (index, chapter) in try EPUBDocumentEngine().openEPUB(at: url).chapters.enumerated() {
                do {
                    guard addMatches(in: try EPUBChapterText.read(from: chapter.fileURL), chapter: index + 1) else { return }
                } catch {
                    report.unreadable.append(.init(path: url.path, reason: "Chapter \(index + 1): \(error.localizedDescription)"))
                }
            }
        case .image where recognizesText:
            let lines = try DocumentTextRecognition.imageLines(at: url)
            _ = addMatches(in: lines.map(\.text).joined(separator: "\n"))
        case .image:
            report.needsOCR.images += 1
        case .graph, .translation, .unsupported:
            break
        }
    }

    /// The match with some words around it, on one line.
    private static func snippet(around match: NSRange, in source: NSString) -> String {
        let start = max(0, match.location - 60)
        let end = min(source.length, match.upperBound + 80)
        let range = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        return source.substring(with: range).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
