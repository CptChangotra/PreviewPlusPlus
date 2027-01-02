import Foundation
import Markdown
import Synchronization

/// Inline patterns that the preview and the editor share, so that both draw the same text the same way.
enum MarkdownInlinePattern {
    /// The `(address "title")` of a link. The address may hold brackets in pairs, as many in Wikipedia do.
    static let destination = #"\((?:[^()\n]|\([^()\n]*\))+\)"#
    /// The end of a line inside a paragraph, which code and the text of a link may run over.
    static let softBreak = #"\r?\n(?![ \t]*(?:\r?\n|$|[-*+][ \t]|[>|]|#{1,6}[ \t]|\d+[.)][ \t]|```|~~~))"#
    /// A whole line of `---`, `***` or `* * *`.
    static let rule = #" {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#
    /// `[!note]`, `[!my-note]` or `[!note|wide]`.
    static let calloutType = #"\[![^\[\]\n]+\]"#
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
    /// Headings with a line of `===` or `---` below them, which is part of the range.
    let underlinedHeadings: [NSRange]
    /// Where quotes start that hold more than paragraphs: lists, headings, code or other quotes.
    let richQuotes: [Int]
    /// The HTML as it is drawn: a `<details>` reaches to its closing tag, also over blank lines, where cmark ends the block.
    let htmlElements: [HTMLElement]

    struct HTMLElement: Sendable, Equatable {
        let range: NSRange
        /// Whether a `<details>` starts open. Nil for other HTML.
        var isOpen: Bool?
    }

    private static let recent = Mutex<[(Data, MarkdownStructure)]>([])

    static func parse(_ source: String) -> Self {
        let bytes = Data(source.utf8)
        if let hit = recent.withLock({ $0.first { $0.0 == bytes }?.1 }) { return hit }
        let result = reading(source)
        if bytes.count <= 1_000_000 {
            recent.withLock {
                if $0.count >= 12 { $0.removeFirst() }
                $0.append((bytes, result))
            }
        }
        return result
    }

    /// swift-markdown calls itself for every level of quotes, emphasis and pictures, so thousands of `>` in a row use up
    /// the stack, which ends the app. Only text with that many marks goes to a thread with room for them.
    private static func reading(_ source: String) -> Self {
        let marks = source.utf8.count { [UInt8(ascii: ">"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "["), UInt8(ascii: "~")].contains($0) }
        guard marks > (Thread.isMainThread ? 1_500 : 80) else { return Self(source) }
        guard marks < 250_000 else { return Self("") }
        let result = Mutex<Self?>(nil), done = DispatchSemaphore(value: 0)
        let thread = Thread {
            let structure = Self(source)
            result.withLock { $0 = structure }
            done.signal()
        }
        thread.stackSize = 1 << 30
        thread.qualityOfService = .userInteractive
        thread.start()
        done.wait()
        return result.withLock { $0 } ?? Self("")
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
        let document = Document(parsing: Self.separatingTables(counted), options: [.disableSmartOpts])
        htmlBlocks = document.children.compactMap { node in
            guard node is HTMLBlock, let span = node.range,
                  let start = offset(span.lowerBound), let end = offset(span.upperBound), end > start else { return nil }
            return NSRange(location: start, length: end - start)
        }
        let ns = source as NSString
        var tokens: [MarkdownToken] = []
        var listed: [NSRange] = [], headings: [NSRange] = [], rich: [Int] = []
        func visit(_ node: any Markup, depth: Int, quotes: Int = 0) {
            guard depth < 64 else { return }
            let quotes = node is BlockQuote ? quotes + 1 : quotes
            if node is Heading, depth == 1, let span = node.range, let start = offset(span.lowerBound),
               start < ns.length, ns.character(at: start) != 35 {
                // cmark ends the heading at its text.
                var line = ns.lineRange(for: NSRange(location: start, length: 0))
                while line.upperBound < ns.length {
                    line = ns.lineRange(for: NSRange(location: line.upperBound, length: 0))
                    let text = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let mark = text.first, mark == "=" || mark == "-", text.allSatisfy({ $0 == mark }) else { continue }
                    headings.append(NSRange(location: start, length: line.location + (ns.substring(with: line) as NSString).range(of: text).upperBound - start))
                    break
                }
            }
            if node is BlockQuote, quotes == 1, node.children.contains(where: { !($0 is Paragraph) }), let span = node.range, let start = offset(span.lowerBound) {
                rich.append(start)
            }
            if node is HTMLBlock, depth > 1, quotes == 0, let span = node.range,
               let start = offset(span.lowerBound), let end = offset(span.upperBound), end > start {
                listed.append(NSRange(location: start, length: end - start))
            }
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
        underlinedHeadings = headings
        richQuotes = rich
        htmlElements = Self.elements(in: ns, blocks: htmlBlocks, listed: listed)
    }

    /// Whether there is nothing to see, as in a comment or in a `<div>` whose text is in the paragraphs below.
    static func isInvisible(_ html: String) -> Bool {
        MarkdownHTMLSanitizer.tokenize(html).allSatisfy {
            switch $0 {
            case .comment, .endTag: true
            case .text(let text): text.allSatisfy(\.isWhitespace)
            case .startTag(let name, _, _, _): name == "p" || MarkdownHTMLSanitizer.blockContainerTags.contains(name)
            }
        }
    }

    /// Of the HTML in lists (`listed`), only a `<details>` is an element.
    private static func elements(in source: NSString, blocks: [NSRange], listed: [NSRange]) -> [HTMLElement] {
        // cmark leaves out the last line of a comment or `<pre>` that has several.
        let blocks = blocks.map { block in
            let text = source.substring(with: block).prefix(5).lowercased()
            guard let closing = text.hasPrefix("<!--") ? "-->" : text.hasPrefix("<pre") ? "</pre>" : nil else { return block }
            let end = source.range(of: closing, options: .caseInsensitive, range: NSRange(location: block.location, length: source.length - block.location))
            return end.location == NSNotFound ? block : NSUnionRange(block, end)
        }
        guard !blocks.isEmpty || !listed.isEmpty, source.range(of: "<details", options: .caseInsensitive).location != NSNotFound else {
            return blocks.map { HTMLElement(range: $0) }
        }
        var lines: [String] = [], ranges: [NSRange] = [], next = 0
        while next < source.length {
            var end = 0
            let start = next
            source.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: start, length: 0))
            ranges.append(NSRange(location: start, length: end - start))
            lines.append(source.substring(with: ranges[ranges.count - 1]))
        }
        var elements: [HTMLElement] = []
        var covered = 0, line = 0
        // Looking for an end that isn't there takes long in a note with many.
        let lastClosing = lines.lastIndex { $0.range(of: "</details", options: .caseInsensitive) != nil } ?? -1
        func addHTML(to end: Int) {
            guard end > covered else { return }
            let range = NSRange(location: covered, length: end - covered)
            if !source.substring(with: range).allSatisfy(\.isWhitespace) { elements.append(HTMLElement(range: range)) }
        }
        for block in (blocks + listed).sorted(by: { $0.location < $1.location }) where block.upperBound > covered {
            let isListed = listed.contains(block)
            covered = max(covered, block.location)
            while line < ranges.count, ranges[line].upperBound <= covered { line += 1 }
            while line < ranges.count, ranges[line].location < block.upperBound {
                let text = lines[line]
                let indent = text.prefix { $0 == " " || $0 == "\t" }.utf16.count
                if line <= lastClosing, case let .startTag("details", _, attributes, false)? = MarkdownHTMLSanitizer.tokenize(text.trimmingCharacters(in: .whitespaces)).first,
                   let close = MarkdownHTMLRenderer.findClosingBlockLine(for: "details", startingAt: line, in: lines) {
                    let start = ranges[line].location + indent
                    if !isListed { addHTML(to: start) }
                    elements.append(HTMLElement(range: NSRange(location: start, length: ranges[close].upperBound - start),
                                                isOpen: attributes.contains { $0.name.lowercased() == "open" }))
                    covered = ranges[close].upperBound
                    line = close + 1
                } else if text.dropFirst(indent).isEmpty {
                    line += 1
                } else {
                    // Text right below an answer is text again.
                    if covered > block.location, !text.dropFirst(indent).hasPrefix("<") { covered = block.upperBound }
                    break
                }
            }
            if !isListed { addHTML(to: block.upperBound) }
            covered = max(covered, block.upperBound)
        }
        return elements
    }

    /// cmark gives no places for a paragraph with a table right below it. Dots in the place of the dashes make the
    /// table a part of the paragraph, which keeps every place. Tables have a parser of their own.
    private static func separatingTables(_ source: String) -> String {
        guard source.contains("|"), source.contains("-") else { return source }
        // `\r\n` is one character, so the lines are told apart by scalars.
        var lines = source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map(Substring.init)
        var changed = false
        for index in lines.indices.dropFirst(2) where lines[index].contains("|") && lines[index].contains("-") {
            guard lines[index].allSatisfy({ "|-: \t\r".contains($0) }), lines[index - 1].contains("|"),
                  !lines[index - 2].allSatisfy(\.isWhitespace) else { continue }
            lines[index] = Substring(lines[index].map { $0 == "-" ? "." : String($0) }.joined())
            changed = true
        }
        return changed ? lines.joined(separator: "\n") : source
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
