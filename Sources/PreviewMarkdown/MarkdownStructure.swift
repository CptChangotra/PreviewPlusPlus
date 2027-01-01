import Foundation
import Markdown
import Synchronization

/// Inline patterns that the preview and the editor share, so that both draw the same text the same way.
enum MarkdownInlinePattern {
    /// A backslash that keeps the next character literal. `[[:punct:]]` would leave out symbols such as `$` and `<`.
    static let escape = #"\\[!-/:-@\[-`{-~]"#
    /// `$…$` with no space inside either dollar sign. A backslash and the character after it count as one,
    /// so `\$` never ends a formula, and `$5-$10` are two prices. The scan never backtracks, because no shorter run can end at a dollar sign.
    static let math = #"\$(?!\s)(?:[^\\$\n]++|\\.)++(?<!\s)\$(?!\d)"#
    /// `==…==`. A single `=` may be part of the text, so equations can be highlighted.
    static let highlight = #"(?<!=)==(?![\s=])((?:[^=\n]|=(?!=))+)(?<!\s)==(?!=)"#
}

/// cmark columns count UTF-8 bytes. TextKit, search and undo count UTF-16 code units.
/// Retain only source coordinates and styles, never a mutable tree shared across actors.
struct MarkdownStructure: Sendable {
    let emphasis: [MarkdownToken]
    let htmlBlocks: [NSRange]

    private static let recent = Mutex<[(Data, MarkdownStructure)]>([])

    static func parse(_ source: String) -> Self {
        let bytes = Data(source.utf8)
        if let hit = recent.withLock({ $0.first { $0.0 == bytes }?.1 }) { return hit }
        let result = Self(source)
        if bytes.count <= 256_000 {
            recent.withLock {
                if $0.count >= 12 { $0.removeFirst() }
                $0.append((bytes, result))
            }
        }
        return result
    }

    private init(_ source: String) {
        var starts = [0]
        var offsets = [Int]()
        offsets.reserveCapacity(source.utf8.count + 1)
        var utf16 = 0
        for scalar in source.unicodeScalars {
            for _ in scalar.utf8 { offsets.append(utf16) }
            utf16 += scalar.utf16.count
            if scalar == "\n" { starts.append(offsets.count) }
        }
        offsets.append(utf16)

        var corrections: [Int: Int] = [:]
        var indents: [Int: Int] = [:]
        func offset(_ location: SourceLocation, skipping spaces: Int = 0) -> Int? {
            guard starts.indices.contains(location.line - 1) else { return nil }
            let byte = starts[location.line - 1] + location.column - 1 - (corrections[location.line] ?? 0)
                - min(spaces, indents[location.line] ?? 0)
            return offsets.indices.contains(byte) ? offsets[byte] : nil
        }

        // cmark knows no footnotes, and takes `[^1]: **Ibid.**` for the address of a link.
        let parsed = source.contains("[^")
            ? source.replacingOccurrences(of: #"(?m)^([ \t>]*\[\^[^\]\n]+\]):"#, with: "$1;", options: .regularExpression) : source
        // After a line that ends in a backslash it loses count of the lines. Any other mark keeps the count.
        let counted = parsed.contains("\\\n") || parsed.contains("\\\r\n")
            ? parsed.replacingOccurrences(of: #"(?<!\\)((?:\\\\)*)\\(?=\r?\n)"#, with: "$1;", options: .regularExpression) : parsed
        let document = Document(parsing: counted, options: [.disableSmartOpts])
        htmlBlocks = document.children.compactMap { node in
            guard node is HTMLBlock, let span = node.range,
                  let start = offset(span.lowerBound), let end = offset(span.upperBound), end > start else { return nil }
            return NSRange(location: start, length: end - start)
        }
        let ns = source as NSString
        var tokens: [MarkdownToken] = []
        func visit(_ node: any Markup, depth: Int, quotes: Int = 0) {
            guard depth < 64 else { return }
            let quotes = node is BlockQuote ? quotes + 1 : quotes
            // cmark counts every line of a paragraph as if it were indented like the first one.
            if node is Paragraph || node is Heading, let span = node.range, span.lowerBound.line < span.upperBound.line {
                for line in (span.lowerBound.line + 1)...span.upperBound.line where starts.indices.contains(line - 1) {
                    let start = offsets[starts[line - 1]]
                    var index = start, marks = 0, indent = 0
                    while index < ns.length {
                        let character = ns.character(at: index)
                        if character == 62, marks < quotes { (marks, indent) = (marks + 1, -1) } else if character != 9, character != 32 { break }
                        index += 1
                        indent += 1
                    }
                    indents[line] = indent
                    corrections[line] = span.lowerBound.column - 1 - (index - start)
                }
            }
            if node is Strong || node is Emphasis || node is Strikethrough,
               let span = node.range {
                let combined = node.childCount == 1 && node.child(at: 0)?.range == span
                    && (node.child(at: 0) is Strong || node.child(at: 0) is Emphasis)
                let kind: MarkdownTokenKind = combined ? .boldItalic : node is Strong ? .bold : node is Emphasis ? .italic : .strikethrough
                let length = kind.delimiterLength
                // It also counts the spaces of a line that is indented less than the list item it continues.
                for spaces in 0...min(16, max(indents[span.lowerBound.line] ?? 0, indents[span.upperBound.line] ?? 0)) {
                    guard let lo = offset(span.lowerBound, skipping: spaces), let hi = offset(span.upperBound, skipping: spaces),
                          hi - lo > length * 2 else { continue }
                    let marker = ns.substring(with: NSRange(location: lo, length: length))
                    if ["***", "___", "**", "__", "*", "_", "~~"].contains(marker),
                       ns.substring(with: NSRange(location: hi - length, length: length)) == marker {
                        tokens.append(MarkdownToken(kind: kind, range: NSRange(location: lo, length: hi - lo)))
                        break
                    }
                }
                if combined, let inner = node.child(at: 0) {
                    for child in inner.children { visit(child, depth: depth + 1, quotes: quotes) }
                    return
                }
            }
            for child in node.children { visit(child, depth: depth + 1, quotes: quotes) }
        }
        visit(document, depth: 0)
        emphasis = tokens
    }

    /// The caller has already sanitized HTML and replaced links, math and code with opaque tokens.
    static func renderEmphasis(_ source: String) -> String {
        guard source.contains("*") || source.contains("_") || source.contains("~~") else { return source }
        let output = NSMutableString(string: source)
        var changes: [(NSRange, String)] = []
        for token in parse(source).emphasis {
            let tags: (String, String)
            switch token.kind {
            case .boldItalic: tags = ("<em><strong>", "</strong></em>")
            case .bold: tags = ("<strong>", "</strong>")
            case .italic: tags = ("<em>", "</em>")
            case .strikethrough: tags = ("<del>", "</del>")
            default: continue
            }
            let n = token.kind.delimiterLength
            changes.append((NSRange(location: token.range.location, length: n), tags.0))
            changes.append((NSRange(location: token.range.upperBound - n, length: n), tags.1))
        }
        var end = output.length
        for (range, value) in changes.sorted(by: { $0.0.location > $1.0.location }) where range.upperBound <= end {
            output.replaceCharacters(in: range, with: value)
            end = range.location
        }
        return output as String
    }
}

private extension MarkdownTokenKind {
    var delimiterLength: Int {
        switch self {
        case .boldItalic: 3
        case .italic: 1
        default: 2
        }
    }
}
