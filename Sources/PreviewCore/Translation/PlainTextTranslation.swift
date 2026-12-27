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

    private static func runs(of content: String) -> [TranslationRun] {
        let text = content as NSString
        var runs: [TranslationRun] = []
        var start = 0
        for address in TranslationAddress.ranges(in: content, NSRange(location: 0, length: text.length)) {
            if start < address.location {
                runs.append(TranslationRun(text.substring(with: NSRange(location: start, length: address.location - start))))
            }
            runs.append(TranslationRun(text.substring(with: address), isKept: true))
            start = address.upperBound
        }
        if start < text.length { runs.append(TranslationRun(text.substring(from: start))) }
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

/// Web and email addresses, which a translator would change. Chinese, Japanese, and Korean text can go on right after
/// one, without a space. Such letters only count as part of an address where a name in it starts, as in `/wiki/東京`,
/// and only when no such letter stands right before the address.
public enum TranslationAddress {
    private static let wide = #"\x{2E80}-\x{9FFF}\x{AC00}-\x{D7A3}\x{F900}-\x{FAFF}\x{FF00}-\x{FF60}\x{20000}-\x{3FFFF}"#
    private static let wideLetters = #"\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\x{30FC}"#
    private static let letters = #"\p{Latin}\p{Greek}\p{Cyrillic}\x{0300}-\x{036F}0-9"#
    private static let start = #"(?:https?://|(?<![A-Za-z0-9])www\.)"#
    private static let end = #"(?<![.,;:!?)\]'’”*_~])(?<!://)"#
    private static let wideName = #"[\#(wideLetters)](?:[[^\s<>"()\[\]*~`|\#(wide)]\#(wideLetters)]|\([[^\s<>"()\[\]*~`|\#(wide)]\#(wideLetters)]*\))*"#
    public static let pattern = #"(?<![\#(wideLetters)])\#(start)[^\s<>"\#(wide)]*(?<=[/=#])\#(wideName)(?<![.,;:!?\]'’”*_~])"#
        + #"|\#(start)[^\s<>"\#(wide)]*\#(end)"#
        + #"|[\#(letters)][\#(letters)._%+-]*@[\#(letters)-]+\.[\#(letters).-]*[\#(letters)]"#
    private static let expression = try! NSRegularExpression(pattern: pattern)

    static func ranges(in text: String, _ range: NSRange) -> [NSRange] {
        expression.matches(in: text, range: range).map(\.range)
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
