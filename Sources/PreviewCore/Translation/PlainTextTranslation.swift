import Foundation

/// The passages of a plain text file. Everything between them, such as indents, bullets, and columns, stays as it is.
public struct PlainTextTranslation: Sendable {
    public let segments: [TranslationSegment]

    public init(_ source: String) {
        let text = source as NSString
        var lines: [NSRange] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            lines.append(line)
        }
        let wrapped = WrappedLines(allLines: lines.lazy.map { Substring(text.substring(with: $0)) })

        var segments: [TranslationSegment] = []
        func add(_ pieces: [NSRange]) {
            guard let first = pieces.first, let last = pieces.last else { return }
            var content = ""
            for (index, piece) in pieces.enumerated() {
                let line = Substring(text.substring(with: piece)).trimmed
                if index > 0 { content += WrappedLines.space(between: content[...], and: line) }
                content += line
            }
            let runs = Self.runs(of: content)
            guard runs.hasWords else { return }
            segments.append(.init(range: NSRange(location: first.location, length: last.upperBound - first.location), runs: runs))
        }

        var block: [NSRange] = []
        func finish() {
            let joins = wrapped.joins(block.map { Substring(text.substring(with: $0)) })
            var pieces: [NSRange] = []
            for (index, line) in block.enumerated() {
                pieces.append(index == 0 || pieces.isEmpty ? Self.content(of: line, in: text) : line.trimmed(in: text))
                if !joins.indices.contains(index) || !joins[index] {
                    add(pieces)
                    pieces = []
                }
            }
            block = []
        }
        for line in lines {
            let columns = Self.columns(of: line, in: text)
            if columns.count > 1 {
                finish()
                for column in columns { add([column]) }
            } else if line.trimmed(in: text).length == 0 {
                finish()
            } else {
                if Self.content(of: line, in: text).location > line.trimmed(in: text).location { finish() }
                block.append(line)
            }
        }
        finish()
        self.segments = segments
    }

    /// Addresses would come back changed.
    private static func runs(of text: String) -> [TranslationRun] {
        var runs: [TranslationRun] = []
        var start = text.startIndex
        for match in text.matches(of: /(?:https?:\/\/|www\.)[^\s<>"]*[^\s<>".,;:!?)\]'’”]|[\w.+\-]+@[\w\-]+\.[\w.\-]*\w/) {
            if start < match.range.lowerBound { runs.append(TranslationRun(String(text[start..<match.range.lowerBound]))) }
            runs.append(TranslationRun(String(match.output), isKept: true))
            start = match.range.upperBound
        }
        if start < text.endIndex { runs.append(TranslationRun(String(text[start...]))) }
        return runs
    }

    private static let marker = try! NSRegularExpression(pattern: #"^[ \t]*(?:(?:[-*•·◦▪+>–—]|\d{1,3}[.)])[ \t]+)*"#)
    private static let gap = try! NSRegularExpression(pattern: #"\t+| {3,}"#)

    /// The line without its indent, bullet, or number.
    static func content(of line: NSRange, in text: NSString) -> NSRange {
        let start = marker.firstMatch(in: text as String, options: .anchored, range: line)?.range.upperBound ?? line.location
        return NSRange(location: start, length: line.upperBound - start).trimmed(in: text)
    }

    /// Text lined up with tabs or spaces, as in a table.
    private static func columns(of line: NSRange, in text: NSString) -> [NSRange] {
        let content = content(of: line, in: text)
        var columns: [NSRange] = [], start = content.location
        gap.enumerateMatches(in: text as String, range: content) { match, _, _ in
            guard let match else { return }
            columns.append(NSRange(location: start, length: match.range.location - start))
            start = match.range.upperBound
        }
        columns.append(NSRange(location: start, length: content.upperBound - start))
        return columns
    }
}

extension Substring {
    public var trimmed: Substring {
        var text = drop(while: \.isWhitespace)
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }
}

extension NSRange {
    public func trimmed(in text: NSString) -> NSRange {
        var start = location, end = upperBound
        func isSpace(_ index: Int) -> Bool {
            Unicode.Scalar(text.character(at: index)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
        }
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }
}
