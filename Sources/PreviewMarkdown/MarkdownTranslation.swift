import Foundation
import PreviewCore

/// The passages of a note, and how to write their translations back into it. Everything between the passages stays
/// exactly as it is: list and heading marks, table lines, code blocks, formulas, and the note's properties.
public struct MarkdownTranslation: Sendable {
    public let segments: [TranslationSegment]
    private let details: [Details]

    /// Formatting around some words: what stands before and after them.
    private struct Wrapper: Equatable {
        let open: String
        let close: String
        /// `*`, `**`, and `~~` only count when no space or punctuation gets in their way.
        var isEmphasis = false
    }

    private struct Details {
        /// The wrappers in each of the passage's styles, the outermost first.
        let styles: [[Wrapper]]
        let isTableCell: Bool
        let hasReferences: Bool
    }

    public init(_ source: String) {
        var reader = Reader(source)
        reader.read()
        segments = reader.segments
        details = reader.details
    }

    // MARK: - Links to headings

    /// The first group is a note link. A bar in a table has a backslash before it, and `^` starts the name of a block.
    private static let headingLink = try! NSRegularExpression(
        pattern: [
            #"\[\[#(?!\^)([^\]|\n]+?)(?=\\?\||\]\])"#,
            #"(?:\]\(|^[ \t>]*\[(?!\^)[^\]\n]+\]:)[ \t]*<#([^<>\n]+)>"#,
            #"\]\([ \t]*#((?:[^()\s]|\([^()\s]*\))+)(?=[ \t)])"#,
            #"^[ \t>]*\[(?!\^)[^\]\n]+\]:[ \t]*#(\S+)"#,
            ##"href="#([^"\n]+)""##, ##"href='#([^'\n]+)'"##
        ].joined(separator: "|"),
        options: .anchorsMatchLines
    )

    /// Points links such as `[Rope](#rope)` at the translated headings, for a copy that is read without its original.
    public static func relinkingHeadings(in translated: String, from original: String) -> String {
        let old = WorkspaceLinkParser.parse(markdown: original, outlineOnly: true).headings
        let outline = WorkspaceLinkParser.parse(markdown: translated, outlineOnly: true)
        guard !old.isEmpty, old.count == outline.headings.count else { return translated }
        let headings = Dictionary(zip(old.map(\.slug), outline.headings)) { first, _ in first }
        let code = MarkdownSyntaxHighlighter().tokenize(translated, codeBlocks: outline.codeBlockRanges)
            .filter { $0.kind == .inlineCode || $0.kind == .fencedCodeBlock }.map(\.range)
        let text = translated as NSString, result = NSMutableString(string: translated)
        for match in headingLink.matches(in: translated, range: NSRange(location: 0, length: text.length)).reversed() {
            let isWikilink = match.range(at: 1).location != NSNotFound
            guard let range = (1..<match.numberOfRanges).map(match.range(at:)).first(where: { $0.location != NSNotFound }) else { continue }
            let name = text.substring(with: range)
            guard !code.contains(where: { NSLocationInRange(range.location, $0) }),
                  let heading = headings[WorkspaceLinkParser.headingSlug(name.removingPercentEncoding ?? name)] else { continue }
            // A title that two headings share leads to the first of them.
            let isOnlyTitle = WorkspaceLinkParser.headingSlug(heading.title) == heading.slug
            let new = isWikilink && isOnlyTitle ? heading.title : heading.slug
            guard !new.contains(isWikilink ? /[\[\]|]/ : /[^\p{L}\p{M}\p{N}_\-]/) else { continue }
            result.replaceCharacters(in: range, with: new)
        }
        return result as String
    }

    // MARK: - Writing

    public func replacement(for index: Int, runs: [TranslationRun]) -> String {
        let details = details[index]
        var characters: [Styled] = []
        for run in runs {
            let wrappers = run.style.flatMap { details.styles.indices.contains($0) ? details.styles[$0] : nil } ?? []
            if run.isKept {
                characters.append(Styled(text: run.text, wrappers: wrappers, isKept: true))
            } else {
                characters += run.text.map { Styled(text: $0.isNewline ? " " : String($0), wrappers: wrappers) }
            }
        }
        while characters.last?.isSpace == true { characters.removeLast() }
        characters.trimPrefix(while: \.isSpace)
        Self.escape(&characters, isTableCell: details.isTableCell, hasReferences: details.hasReferences)
        var wrappers: [Wrapper] = []
        for wrapper in characters.flatMap(\.wrappers) where !wrappers.contains(wrapper) { wrappers.append(wrapper) }
        for wrapper in wrappers { Self.tidy(wrapper, in: &characters) }

        let (text, count) = Self.write(characters)
        guard count > 0, MarkdownStructure.parse(text).emphasis.count != count else { return text }
        // Plain words read better than stray asterisks.
        for index in characters.indices { characters[index].wrappers.removeAll(where: \.isEmphasis) }
        return Self.write(characters).text
    }

    private struct Styled {
        var text: String
        var wrappers: [Wrapper]
        var isKept = false
        var isSpace: Bool { !isKept && text.allSatisfy(\.isWhitespace) }
        var isPunctuation: Bool { text.last.map { $0.isPunctuation || $0.isSymbol } ?? false }
    }

    private static func escape(_ characters: inout [Styled], isTableCell: Bool, hasReferences: Bool) {
        let plain = characters.map { $0.isKept ? Character("\u{FFFC}") : $0.text.first ?? " " }
        func at(_ index: Int) -> Character? { plain.indices.contains(index) ? plain[index] : nil }
        let text = String(plain)
        // A lone one is only a price, unless a formula beside it has more of them.
        let dollars = characters.reduce(0) { $0 + $1.text.count { $0 == "$" } }
        let hasLinks = hasReferences || text.contains("](") || text.contains("][") || text.contains("[[") || text.contains("[^")
        for index in plain.indices where !characters[index].isKept {
            let before = at(index - 1), after = at(index + 1)
            let isLoose = (before?.isWhitespace ?? true) && (after?.isWhitespace ?? true)
            let isInWord = (before?.isLetter == true || before?.isNumber == true) && (after?.isLetter == true || after?.isNumber == true)
            let changes = switch plain[index] {
            case "\\": after.map { $0.isASCII && ($0.isPunctuation || $0.isSymbol) } ?? !characters[index].wrappers.isEmpty
            case "`": true
            case "*": !isLoose
            case "_": !isLoose && !isInWord
            case "$": dollars > 1
            case "~", "=": before == plain[index] || after == plain[index]
            case "<": after.map { $0.isLetter || "/!?".contains($0) } ?? false
            case "[": hasLinks
            case "|": isTableCell
            default: false
            }
            if changes { characters[index].text = "\\" + characters[index].text }
        }
        // What would turn the line into a heading, a list, or a quote.
        guard !isTableCell, let first = characters.first, !first.isKept else { return }
        if text.contains(/^(?:[-+*]|#{1,6}|=+|-+)(?:\s|$)|^>/), !first.text.hasPrefix("\\") {
            characters[0].text = "\\" + first.text
        } else if let match = text.prefixMatch(of: /(\d{1,9})[.)](?:\s|$)/) {
            characters[match.1.count].text = "\\" + characters[match.1.count].text
        }
    }

    /// Leaves out spaces at either end, and punctuation that would stop emphasis from counting, as in `**词：**词`.
    private static func tidy(_ wrapper: Wrapper, in characters: inout [Styled]) {
        func isWrapped(_ index: Int) -> Bool {
            characters.indices.contains(index) && characters[index].wrappers.contains(wrapper)
        }
        func blocks(_ index: Int, beside neighbor: Int) -> Bool {
            if characters[index].isSpace { return true }
            guard wrapper.isEmphasis, characters.indices.contains(neighbor) else { return false }
            return characters[index].isPunctuation && !characters[neighbor].isSpace && !characters[neighbor].isPunctuation
        }
        var start = 0
        while start < characters.count {
            guard isWrapped(start) else { start += 1; continue }
            var end = start
            while isWrapped(end + 1) { end += 1 }
            var first = start, last = end
            while first <= last, blocks(first, beside: first - 1) {
                characters[first].wrappers.removeAll { $0 == wrapper }
                first += 1
            }
            while last >= first, blocks(last, beside: last + 1) {
                characters[last].wrappers.removeAll { $0 == wrapper }
                last -= 1
            }
            start = end + 1
        }
    }

    /// The text, and how many times emphasis was opened.
    private static func write(_ characters: [Styled]) -> (text: String, emphasis: Int) {
        var text = "", count = 0
        var open: [Wrapper] = []
        for character in characters {
            let shared = zip(open, character.wrappers).prefix { $0 == $1 }.count
            let closing = open[shared...], opening = character.wrappers[shared...]
            for wrapper in closing.reversed() { text += wrapper.close }
            if closing.contains(where: \.isEmphasis), opening.contains(where: \.isEmphasis) { text += " " }
            for wrapper in opening { text += wrapper.open }
            count += opening.count(where: \.isEmphasis)
            open = character.wrappers
            text += character.text
        }
        for wrapper in open.reversed() { text += wrapper.close }
        return (text, count)
    }

    // MARK: - Reading

    private struct Reader {
        let source: String
        let text: NSString
        var segments: [TranslationSegment] = []
        var details: [Details] = []

        /// Lines with nothing to translate, such as a code block.
        private var blocked = IndexSet()
        private var inline: [Inline] = []
        private var references: Set<String> = []

        private struct Inline {
            var range: NSRange
            /// `nil` for something that stays as it is.
            var wrapper: Wrapper?
            /// The words inside the wrapper.
            var inner = NSRange(location: 0, length: 0)
            var isEscape = false
            /// A picture or an HTML tag, which can stand on a line of its own.
            var isObject = false
            /// A bare web or email address, which only a space or a bracket ends.
            var isAddress = false
        }

        init(_ source: String) {
            self.source = source
            text = source as NSString
        }

        private struct Line {
            let range: NSRange
            /// Without the marks before it and the spaces around it.
            let content: NSRange
            let marks: String
            var isBlocked = false
            var isTable = false
            var isHeading = false
        }

        private static func pattern(_ pattern: String) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
        }
        private static let marks = pattern(
            #"^(?:[ \t]*(?:>|[-*+](?=[ \t])|\d{1,9}[.)](?=[ \t])|#{1,6}(?=[ \t])|\[[ xX]\](?=[ \t])|\[\^[^\]\n]+\]:|\[![A-Za-z][\w-]*\][+-]?))*[ \t]*"#
        )
        private static let lineOfMarks = pattern(#"^[ \t>]*(?:([-*_])(?:[ \t]*\1){2,}|=+|-+)[ \t]*$"#)
        private static let tableLine = pattern(#"^[ \t>]*(?=.*\|)\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$"#)
        private static let definition = pattern(#"^[ \t>]*\[(?!\^)([^\]\n]+)\]:[ \t]*\S.*$"#)
        /// A closing `##`, a line break written as a backslash, or the name of a block, at the end of a line.
        private static let ending = pattern(#"(?:[ \t]+#+|\\|[ \t]+\^[A-Za-z0-9-]+)[ \t]*$"#)
        private static let kept = pattern(
            #"\[!\[[^\]\n]*\]\([^)\n]*\)\]\([^)\n]*\)|<(?:[A-Za-z][A-Za-z0-9+.-]*:[^<>\s]*|[^<>\s@]+@[^<>\s]+)>|\#(TranslationAddress.pattern)|&(?:#\d+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);"#
        )
        private static let reference = pattern(#"(?<![!\]\\])\[(?!\^)([^\[\]\n]+)\](?:\[([^\[\]\n]*)\])?(?![(:\[])"#)
        private static let bar = pattern(#"(?<!\\)(?:\\\\)*\|"#)

        mutating func read() {
            guard text.length > 0 else { return }
            findBlocksAndFormatting()
            let lines = lines()
            let wrapped = WrappedLines(allLines: lines.lazy.filter { !$0.isBlocked && !$0.isTable && !$0.isHeading }.map { [text] in
                Substring(text.substring(with: $0.range))
            })
            var block: [Line] = []
            for line in lines {
                if line.isBlocked || line.content.length == 0 {
                    add(block, wrapped)
                    block = []
                } else if line.isTable || line.isHeading {
                    add(block, wrapped)
                    block = []
                    if line.isTable { cells(of: line).forEach { add([$0], isTableCell: true) } } else { add([line.content]) }
                } else {
                    // A bullet, a number, or a deeper quote starts something new.
                    let startsNew = line.marks.contains { !$0.isWhitespace && $0 != ">" }
                        || line.marks.count { $0 == ">" } != block.last?.marks.count { $0 == ">" }
                    let continuesItem = !line.marks.contains { !$0.isWhitespace }
                    if startsNew && !(continuesItem && !block.isEmpty) || block.isEmpty {
                        add(block, wrapped)
                        block = []
                    }
                    block.append(line)
                }
            }
            add(block, wrapped)
        }

        private mutating func findBlocksAndFormatting() {
            let whole = NSRange(location: 0, length: text.length)
            func block(_ range: NSRange) { blocked.insert(integersIn: Range(text.lineRange(for: range))!) }
            if let properties = MarkdownFrontMatter.range(in: source) { block(properties) }
            for html in MarkdownStructure.parse(source).htmlBlocks
            where text.substring(with: html).prefix(20).lowercased().contains(/^\s*<(?:script|style|pre|svg|math|!--|!|\?)/) {
                block(html)
            }
            for match in Self.definition.matches(in: source, range: whole) {
                block(match.range)
                references.insert(text.substring(with: match.range(at: 1)).lowercased())
            }

            // The editor's own scan takes the second paragraph of a list item for code, and misses code in a quote.
            let code = WorkspaceLinkParser.parse(markdown: source, outlineOnly: true).codeBlockRanges
            for token in MarkdownSyntaxHighlighter().tokenize(source, codeBlocks: code) {
                let range = token.range
                switch token.kind {
                case .fencedCodeBlock:
                    block(range)
                case .math, .htmlComment:
                    let spansLines = text.rangeOfCharacter(from: .newlines, range: range).location != NSNotFound
                    if spansLines { block(range) } else { inline.append(Inline(range: range)) }
                case .image, .htmlTag:
                    inline.append(Inline(range: range, isObject: true))
                case .inlineCode, .wikilink, .footnote, .tag:
                    inline.append(Inline(range: range))
                case .bold: wrap(range, "**", length: 2)
                case .italic: wrap(range, "*", length: 1)
                case .boldItalic: wrap(range, "***", length: 3)
                case .strikethrough: wrap(range, "~~", length: 2)
                case .highlight: wrap(range, "==", length: 2, isEmphasis: false)
                case .link: link(range)
                case .escape: inline.append(Inline(range: NSRange(location: range.location, length: 1), isEscape: true))
                default: break
                }
            }
            for match in Self.kept.matches(in: source, range: whole) {
                let first = Character(Unicode.Scalar(text.character(at: match.range.location)) ?? " ")
                inline.append(Inline(range: match.range, isAddress: !"[<&".contains(first)))
            }
            for match in Self.reference.matches(in: source, range: whole) {
                let label = match.range(at: 1), target = match.range(at: 2)
                let name = text.substring(with: target.location == NSNotFound || target.length == 0 ? label : target)
                guard references.contains(name.lowercased()) else { continue }
                inline.append(Inline(range: match.range, wrapper: Wrapper(open: "[", close: "][\(name)]"), inner: label))
            }
            // The outer one first.
            inline.sort { ($0.range.location, $1.range.length) < ($1.range.location, $0.range.length) }
        }

        private mutating func wrap(_ range: NSRange, _ mark: String, length: Int, isEmphasis: Bool = true) {
            guard range.length > length * 2 else { return }
            inline.append(Inline(
                range: range, wrapper: Wrapper(open: mark, close: mark, isEmphasis: isEmphasis),
                inner: NSRange(location: range.location + length, length: range.length - length * 2)
            ))
        }

        private mutating func link(_ range: NSRange) {
            var range = range
            let middle = text.range(of: "](", range: range)
            guard middle.location != NSNotFound else { return }
            // An address can hold brackets of its own, as Wikipedia's do.
            func count(_ character: Character) -> Int { text.substring(with: range).count { $0 == character } }
            while count("(") > count(")"), range.upperBound < text.length, text.character(at: range.upperBound) == 41 { range.length += 1 }
            let label = NSRange(location: range.location + 1, length: middle.location - range.location - 1)
            let end = NSRange(location: middle.location, length: range.upperBound - middle.location)
            inline.append(Inline(range: range, wrapper: Wrapper(open: "[", close: text.substring(with: end)), inner: label))
        }

        private func lines() -> [Line] {
            var lines: [Line] = []
            var offset = 0
            while offset < text.length {
                var end = 0, contentsEnd = 0
                text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
                let range = NSRange(location: offset, length: contentsEnd - offset)
                offset = end
                let marks = Self.marks.firstMatch(in: source, options: .anchored, range: range)?.range ?? NSRange(location: range.location, length: 0)
                var content = NSRange(location: marks.upperBound, length: range.upperBound - marks.upperBound)
                if let ending = Self.ending.firstMatch(in: source, range: content)?.range { content.length = ending.location - content.location }
                let written = text.substring(with: marks)
                var line = Line(range: range, content: content.trimmed(in: text), marks: written)
                line.isHeading = written.contains("#")
                line.isBlocked = blocked.contains(range.location) || Self.lineOfMarks.firstMatch(in: source, range: range) != nil
                    || holdsOnlyObjects(line.content)
                lines.append(line)
            }
            // A table is a line of dashes, the line above it, and the lines below it up to an empty one.
            var index = 1
            while index < lines.count {
                defer { index += 1 }
                guard !lines[index].isBlocked, !lines[index - 1].isBlocked, Self.tableLine.firstMatch(in: source, range: lines[index].range) != nil,
                      text.substring(with: lines[index - 1].range).contains("|") else { continue }
                lines[index].isBlocked = true
                lines[index - 1].isTable = true
                while index + 1 < lines.count, !lines[index + 1].isBlocked, text.substring(with: lines[index + 1].range).contains("|") {
                    index += 1
                    lines[index].isTable = true
                }
            }
            return lines
        }

        /// A line such as `</p>` or a picture is no part of the sentence above it.
        private func holdsOnlyObjects(_ range: NSRange) -> Bool {
            var end = range.location
            for item in overlapping(range) where item.isObject && item.range.upperBound > end && item.range.location >= range.location {
                let gap = NSRange(location: end, length: max(0, item.range.location - end))
                guard gap.trimmed(in: text).length == 0 else { return false }
                end = item.range.upperBound
            }
            return end > range.location && NSRange(location: end, length: max(0, range.upperBound - end)).trimmed(in: text).length == 0
        }

        private func cells(of line: Line) -> [NSRange] {
            var cells: [NSRange] = [], start = line.content.location
            for match in Self.bar.matches(in: source, range: line.content) {
                cells.append(NSRange(location: start, length: match.range.upperBound - 1 - start).trimmed(in: text))
                start = match.range.upperBound
            }
            cells.append(NSRange(location: start, length: line.content.upperBound - start).trimmed(in: text))
            return cells.filter { $0.length > 0 }
        }

        /// Lines that follow each other with nothing between them.
        private mutating func add(_ block: [Line], _ wrapped: WrappedLines) {
            let joins = wrapped.joins(block.map { Substring(text.substring(with: $0.range)) })
            var pieces: [NSRange] = []
            for (index, line) in block.enumerated() {
                pieces.append(line.content)
                guard index + 1 < block.count else { break }
                let end = line.content.upperBound, next = block[index + 1].content.location
                let breaks = text.substring(with: NSRange(location: end, length: line.range.upperBound - end)).contains(/^(?: {2,}|\\)$/)
                    || text.substring(with: line.content).contains(/<br\s*\/?>$/.ignoresCase())
                // Bold text that runs on into the next line can't be cut in two.
                let runsOn = overlapping(NSRange(location: line.range.location, length: next - line.range.location)).contains {
                    $0.range.location < end && $0.range.upperBound > next
                }
                if !runsOn, breaks || !joins[index] {
                    add(pieces)
                    pieces = []
                }
            }
            add(pieces)
        }

        private func overlapping(_ range: NSRange) -> ArraySlice<Inline> {
            // Sorted by where they start, and rarely longer than a paragraph.
            var low = 0, high = inline.count
            while low < high {
                let middle = (low + high) / 2
                if inline[middle].range.location < range.location - 4000 { low = middle + 1 } else { high = middle }
            }
            var end = low
            while end < inline.count, inline[end].range.location < range.upperBound { end += 1 }
            return inline[low..<end]
        }

        private mutating func add(_ pieces: [NSRange], isTableCell: Bool = false) {
            guard let first = pieces.first, let last = pieces.last, last.upperBound > first.location else { return }
            let range = NSRange(location: first.location, length: last.upperBound - first.location)
            var wrappers = [[Wrapper]](repeating: [], count: range.length)
            var keeper = [Int?](repeating: nil, count: range.length)
            var isHidden = [Bool](repeating: false, count: range.length)
            func local(_ other: NSRange) -> Range<Int> {
                let shared = NSIntersectionRange(range, other)
                return shared.length == 0 ? 0..<0 : shared.location - range.location..<shared.upperBound - range.location
            }
            var found = overlapping(range).filter { NSIntersectionRange($0.range, range).length > 0 }
            if isTableCell {
                // An address ends with its cell, even without a space there.
                found.removeAll { $0.isAddress && $0.range.location < range.location }
                found += Self.kept.matches(in: source, range: range).map { Inline(range: $0.range) }
            }
            for (number, item) in found.enumerated() where item.wrapper == nil && !item.isEscape {
                for index in local(item.range) where keeper[index] == nil { keeper[index] = number }
            }
            for item in found {
                let start = item.range.location - range.location
                if item.isEscape {
                    if keeper[start] == nil { isHidden[start] = true }
                } else if let wrapper = item.wrapper {
                    // A mark inside a link's address or a piece of code is not one.
                    let all = local(item.range), inner = local(item.inner)
                    guard all.count == item.range.length, !inner.isEmpty,
                          keeper[all.lowerBound] == nil, keeper[all.upperBound - 1] == nil || !wrapper.isEmphasis else { continue }
                    for index in all {
                        if inner.contains(index) {
                            wrappers[index].append(wrapper)
                        } else {
                            isHidden[index] = true
                            keeper[index] = nil
                        }
                    }
                }
            }

            var runs: [TranslationRun] = []
            var styles: [[Wrapper]] = []
            var previous: (style: Int?, keeper: Int?)?
            func append(_ string: String, _ style: Int?, _ keeper: Int?) {
                if let previous, previous.style == style, previous.keeper == keeper {
                    runs[runs.count - 1].text += string
                } else {
                    runs.append(TranslationRun(string, style: style, isKept: keeper != nil))
                }
                previous = (style, keeper)
            }
            for (number, piece) in pieces.enumerated() {
                if number > 0 {
                    let line = Substring(text.substring(with: pieces[number - 1])), next = Substring(text.substring(with: piece))
                    let space = WrappedLines.space(between: line, and: next)
                    if !space.isEmpty { append(space, previous?.style, nil) }
                }
                var index = piece.location - range.location
                let end = piece.upperBound - range.location
                while index < end {
                    if isHidden[index] { index += 1; continue }
                    var stop = index + 1
                    while stop < end, !isHidden[stop], keeper[stop] == keeper[index], wrappers[stop] == wrappers[index] { stop += 1 }
                    var style: Int?
                    if !wrappers[index].isEmpty {
                        style = styles.firstIndex(of: wrappers[index]) ?? styles.count
                        if style == styles.count { styles.append(wrappers[index]) }
                    }
                    append(text.substring(with: NSRange(location: range.location + index, length: stop - index)), style, keeper[index])
                    index = stop
                }
            }
            guard runs.hasWords else { return }
            let links = styles.indices.filter { styles[$0].contains { $0.open == "[" } }
            segments.append(.init(range: range, runs: runs, links: Set(links)))
            details.append(Details(styles: styles, isTableCell: isTableCell, hasReferences: !references.isEmpty))
        }
    }
}
