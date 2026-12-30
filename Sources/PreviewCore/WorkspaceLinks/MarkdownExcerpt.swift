import Foundation

/// The part of a note a link's anchor stands for: all of it, one section (`#Heading`) or one block (`#^id`).
public enum MarkdownExcerpt {
    public struct Block: Equatable, Sendable {
        public let id: String
        /// The whole paragraph or list item, with its id.
        public let range: NSRange
    }

    /// An id at the end of a line, or alone on the line below the block it names.
    public static let blockIDPattern = #"(?:(?<=\S)[ \t]+|^)\^([A-Za-z0-9-]+)[ \t]*$"#
    private static let blockID = try! NSRegularExpression(pattern: blockIDPattern, options: .anchorsMatchLines)

    /// Where the text begins, after the properties at the top.
    public static func bodyStart(of markdown: String) -> Int {
        let ns = markdown as NSString
        var end = 0
        while end < ns.length {
            let line = ns.lineRange(for: NSRange(location: end, length: 0))
            let isRule = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == "---"
            if end == 0, !isRule { return 0 }
            if end > 0, isRule { return line.upperBound }
            end = line.upperBound
        }
        return 0
    }

    public static func blocks(in markdown: String) -> [Block] {
        guard markdown.contains("^") else { return [] }
        let ns = markdown as NSString
        let code = WorkspaceLinkParser.parse(markdown: markdown, outlineOnly: true).codeBlockRanges + formulas(in: markdown)
        let body = bodyStart(of: markdown)
        return blockID.matches(in: markdown, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.range.location >= body, !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return nil }
            return Block(id: ns.substring(with: match.range(at: 1)), range: block(endingAt: match.range, in: ns))
        }
    }

    /// Every paragraph and list item a link can lead to, with its id if it has one. Headings have links of their own.
    public static func linkableBlocks(in markdown: String) -> [(range: NSRange, id: String?, text: String)] {
        let ns = markdown as NSString
        let code = WorkspaceLinkParser.parse(markdown: markdown, outlineOnly: true).codeBlockRanges
        let named = blocks(in: markdown)
        var found: [(NSRange, String?, String)] = []
        var location = bodyStart(of: markdown)
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            location = line.upperBound
            let isCode = code.contains { NSIntersectionRange($0, line).length > 0 }
            guard !isCode, !isBlank(line, in: ns), !startsAlone(line, in: ns) else { continue }
            let range = block(at: line.location, in: markdown)
            // Items nested in a list item can be linked to as well.
            let isItem = itemIndent(line, in: ns) != nil
            if !isItem { location = max(location, range.upperBound) }
            let own = isItem ? trimmed(line, in: ns) : range
            let id = named.first { $0.range.location == range.location }?.id
            let text = blockID.stringByReplacingMatches(
                in: ns.substring(with: own), range: NSRange(location: 0, length: own.length), withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { found.append((own, id, text)) }
        }
        return found
    }

    /// What to insert, and where, to give the block in `range` a name.
    public static func naming(_ range: NSRange, id: String, in markdown: String) -> (location: Int, text: String) {
        let first = (markdown as NSString).substring(with: range).trimmingCharacters(in: .whitespaces).first
        // At the end of a table row or quote the id would become part of it.
        return (range.upperBound, first == "|" || first == ">" ? "\n\n^\(id)" : " ^\(id)")
    }

    /// The paragraph or list item at `location`, without its line break.
    public static func block(at location: Int, in markdown: String) -> NSRange {
        let ns = markdown as NSString
        let line = ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0))
        return trimmed(block(of: line, in: ns, down: true), in: ns)
    }

    private static func block(endingAt id: NSRange, in text: NSString) -> NSRange {
        var line = text.lineRange(for: id)
        guard text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("^") else {
            return trimmed(block(of: line, in: text, down: false), in: text)
        }
        let end = line.upperBound
        // The block may be directly above, or above one blank line.
        for _ in 0..<2 where line.location > 0 {
            line = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
            if !isBlank(line, in: text) { break }
        }
        let start = isBlank(line, in: text) ? id.location : block(of: line, in: text, down: false).location
        return trimmed(NSRange(location: start, length: end - start), in: text)
    }

    private static func block(of line: NSRange, in text: NSString, down: Bool) -> NSRange {
        var start = line.location, end = line.upperBound
        if let indent = itemIndent(line, in: text) {
            // What is nested in a list item belongs to it.
            while end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                guard !isBlank(next, in: text), indentation(next, in: text) > indent else { break }
                end = next.upperBound
            }
        } else if !startsAlone(line, in: text) {
            while start > 0 {
                let previous = text.lineRange(for: NSRange(location: start - 1, length: 0))
                guard !isBlank(previous, in: text), !startsAlone(previous, in: text) else { break }
                start = previous.location
                if itemIndent(previous, in: text) != nil { break }
            }
            while down, end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                guard !isBlank(next, in: text), !startsAlone(next, in: text), itemIndent(next, in: text) == nil else { break }
                end = next.upperBound
            }
        }
        return NSRange(location: start, length: end - start)
    }

    private static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var range = range
        while range.length > 0, [10, 13].contains(text.character(at: range.upperBound - 1)) { range.length -= 1 }
        return range
    }

    private static func isBlank(_ line: NSRange, in text: NSString) -> Bool {
        text.substring(with: line).allSatisfy(\.isWhitespace)
    }

    private static func startsAlone(_ line: NSRange, in text: NSString) -> Bool {
        text.range(of: #"^\s*(?:#{1,6}\s|```|~~~)"#, options: .regularExpression, range: line).location != NSNotFound
    }

    private static func indentation(_ line: NSRange, in text: NSString) -> Int {
        text.substring(with: line).prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func itemIndent(_ line: NSRange, in text: NSString) -> Int? {
        text.range(of: #"^\s*(?:[-*+]|\d{1,9}[.)])\s"#, options: .regularExpression, range: line).location == NSNotFound
            ? nil : indentation(line, in: text)
    }

    /// Where `anchor` (without its `#`) leads in `markdown`, or nil when there is no such heading or block.
    public static func range(of anchor: String?, in markdown: String) -> NSRange? {
        let ns = markdown as NSString
        guard let anchor, !anchor.isEmpty else {
            let start = bodyStart(of: markdown)
            return NSRange(location: start, length: ns.length - start)
        }
        if anchor.hasPrefix("^") {
            let id = anchor.dropFirst().lowercased()
            return blocks(in: markdown).first { $0.id.lowercased() == id }?.range
        }
        let headings = WorkspaceLinkParser.parse(markdown: markdown, outlineOnly: true).headings
        // `Note#Chapter#Section` names the way to the last heading.
        let wanted = anchor.split(separator: "#").last.map(String.init) ?? anchor
        let slug = WorkspaceLinkParser.headingSlug(wanted)
        guard let index = headings.firstIndex(where: {
            $0.slug == slug || $0.title.localizedCaseInsensitiveCompare(wanted) == .orderedSame
        }) else { return nil }
        let start = headings[index].characterLocation
        let end = headings[(index + 1)...].first { $0.level <= headings[index].level }?.characterLocation ?? ns.length
        return NSRange(location: start, length: end - start)
    }

    /// Without the ids that name blocks and without `%%comments%%`, neither of which is meant to be read.
    public static func readable(_ markdown: String) -> String {
        guard markdown.contains("%%") || markdown.contains("^") else { return markdown }
        let text = NSMutableString(string: markdown)
        for range in hiddenRanges(in: markdown).reversed() {
            // Line breaks stay, so that line numbers still match the note.
            let breaks = text.substring(with: range).filter(\.isNewline)
            text.replaceCharacters(in: range, with: breaks)
        }
        return text as String
    }

    private static let comment = try! NSRegularExpression(pattern: #"%%[\s\S]*?%%"#)
    private static let formula = try! NSRegularExpression(pattern: #"\$\$[\s\S]*?\$\$"#)

    /// In a formula `^2` is a power and `%` a comment of its own.
    private static func formulas(in markdown: String) -> [NSRange] {
        guard markdown.contains("$$") else { return [] }
        return formula.matches(in: markdown, range: NSRange(location: 0, length: (markdown as NSString).length)).map(\.range)
    }

    /// Comments and block ids outside code, in order.
    public static func hiddenRanges(in markdown: String, code: [NSRange]? = nil) -> [NSRange] {
        guard markdown.contains("%%") || markdown.contains("^") else { return [] }
        var code = (code ?? WorkspaceLinkParser.parse(markdown: markdown).codeBlockRanges) + formulas(in: markdown)
        code.append(NSRange(location: 0, length: bodyStart(of: markdown)))
        let all = NSRange(location: 0, length: (markdown as NSString).length)
        func isInCode(_ range: NSRange) -> Bool { code.contains { NSIntersectionRange($0, range).length > 0 } }
        let comments = comment.matches(in: markdown, range: all).map(\.range).filter { !isInCode($0) }
        let ids = blockID.matches(in: markdown, range: all).map(\.range).filter { id in
            !isInCode(id) && !comments.contains { NSIntersectionRange($0, id).length > 0 }
        }
        return (comments + ids).sorted { $0.location < $1.location }
    }
}
