import Foundation

/// The `$…$` or `$$…$$` around the caret, and the places in it that still have to be filled in.
///
/// Everything is read from the text itself after each change. Undo, pasting and equations written by hand need no
/// bookkeeping that way.
struct MathEquation {
    /// Somewhere to write: an argument in braces, an exponent, a matrix cell, or what is between `\left(` and `\right)`.
    struct Slot {
        var range: NSRange
        /// Words such as those in `\text{…}`, where nothing should be read as a command.
        var isText: Bool
        fileprivate var node: Int
        fileprivate var isBlank: Bool
        fileprivate var hasSlots = false
    }
    /// A command, a matrix, or a letter with exponents.
    fileprivate struct Node {
        var range: NSRange
        var slots: [Int]
        /// The slot it was written in, or nil at the top level.
        var parent: Int?
    }

    /// In the document, with the dollar signs.
    let range: NSRange
    let isDisplay: Bool
    /// The text with the dollar signs.
    let source: String
    private(set) var slots: [Slot] = []
    fileprivate var nodes: [Node] = []
    private(set) var isBalanced = true

    var content: NSRange {
        let mark = isDisplay ? 2 : 1
        return NSRange(location: range.location + mark, length: range.length - 2 * mark)
    }
    var hasSlots: Bool { !slots.isEmpty }
    var emptySlots: [Slot] { slots.filter { $0.isBlank } }
    /// Everything that can be filled in is.
    var isFilled: Bool { hasSlots && !slots.contains { $0.isBlank } }

    /// Longer formulas are not rendered either.
    private static let longest = 5000

    init?(in text: NSString, caret: Int, excluding code: [NSRange] = []) {
        guard let found = Self.locate(in: text, caret: caret, excluding: code), found.range.length <= Self.longest else { return nil }
        range = found.range
        isDisplay = found.isDisplay
        source = text.substring(with: found.range)
        var parser = Parser(source as NSString, offset: found.range.location)
        parser.parse(content.location - range.location, content.upperBound - range.location, parent: nil, depth: 0)
        slots = parser.slots
        nodes = parser.nodes
        isBalanced = parser.isBalanced(content.location - range.location, content.upperBound - range.location)
    }

    // MARK: - Moving through it

    func slot(at caret: Int) -> Slot? { slotIndex(at: caret).map { slots[$0] } }

    private func slotIndex(at caret: Int) -> Int? {
        slots.indices.filter { slots[$0].range.location <= caret && caret <= slots[$0].range.upperBound }
            .max { (slots[$0].range.location, -slots[$0].range.length) < (slots[$1].range.location, -slots[$1].range.length) }
    }

    private func nodeIndex(at caret: Int) -> Int? {
        if let slot = slotIndex(at: caret) { return slots[slot].node }
        return nodes.indices.filter { nodes[$0].range.location < caret && caret < nodes[$0].range.upperBound }
            .min { nodes[$0].range.length < nodes[$1].range.length }
    }

    /// Where Tab goes. The nesting works as a stack: first the rest of the innermost command, then what is still empty
    /// around it, then the command it sits in, and so on. With nothing left to fill it steps out behind the command,
    /// and from there out of the equation. Nil when there is nothing to fill in to begin with.
    func nextStop(after caret: Int) -> Int? {
        guard hasSlots else { return nil }
        let current = slotIndex(at: caret)
        let empty = slots.indices.filter { slots[$0].isBlank && $0 != current }.sorted { slots[$0].range.location < slots[$1].range.location }
        var node = nodeIndex(at: caret), outermost: Int?
        while let index = node {
            outermost = index
            if let next = nodes[index].slots.first(where: { slots[$0].range.location > caret }) {
                // The way in leads to the first gap inside, if there is one.
                let range = slots[next].range
                let inside = empty.first { slots[$0].range.location >= range.location && slots[$0].range.upperBound <= range.upperBound }
                return stop(in: inside ?? next)
            }
            guard let parent = nodes[index].parent else { break }
            let around = slots[parent].range
            if let next = empty.first(where: { slots[$0].range.location >= nodes[index].range.upperBound && slots[$0].range.upperBound <= around.upperBound }) {
                return stop(in: next)
            }
            node = slots[parent].node
        }
        if let next = empty.first(where: { slots[$0].range.location > caret }) ?? empty.first { return stop(in: next) }
        return outermost.map { nodes[$0].range.upperBound } ?? range.upperBound
    }

    /// Where Shift-Tab goes: the same places backwards.
    func previousStop(before caret: Int) -> Int? {
        guard hasSlots else { return nil }
        let start = slot(at: caret).flatMap { $0.hasSlots ? nil : $0.range.location } ?? caret + 1
        return slots.indices.filter { !slots[$0].hasSlots && slots[$0].range.upperBound < start }
            .max { slots[$0].range.location < slots[$1].range.location }
            .map(stop) ?? caret
    }

    /// The caret position for writing in a slot: in the middle of its blanks, or behind what is there.
    private func stop(in index: Int) -> Int {
        let slot = slots[index].range
        if slots[index].isBlank { return slot.location + (slot.length + 1) / 2 }
        let text = (source as NSString).substring(with: NSRange(location: slot.location - range.location, length: slot.length))
        let trailing = text.reversed().prefix { $0 == " " || $0 == "\n" }.count
        return slot.upperBound - trailing
    }

    /// The end of the outermost command that began at or after `start` and holds `end`, or of the whole equation.
    /// Vim repeats what was typed in insert mode, and without this the closing braces would be missing.
    func closing(from start: Int, to end: Int) -> Int {
        if range.location >= start { return range.upperBound }
        return nodes.filter { $0.range.location >= start && $0.range.location < end && $0.range.upperBound >= end }.map(\.range.upperBound).max() ?? end
    }

    // MARK: - Finding it

    /// Reads the note the way it is rendered, but also accepts what can only occur while typing: `$|$` straight
    /// after the first dollar sign, and a space before the last one.
    private static func locate(in text: NSString, caret: Int, excluding code: [NSRange]) -> (range: NSRange, isDisplay: Bool)? {
        guard caret > 0, caret < text.length, !code.contains(where: { $0.location < caret && caret < $0.upperBound }) else { return nil }
        // Notes of this size are not styled. Start at a blank line close by.
        var start = 0
        if text.length > 200_000 {
            let window = NSRange(location: max(0, caret - longest), length: min(caret, longest))
            let gap = text.range(of: "\n\n", options: .backwards, range: window)
            start = gap.location == NSNotFound ? window.location : gap.upperBound
        }
        let end = min(text.length, caret + longest)
        var characters = [unichar](repeating: 0, count: end - start)
        text.getCharacters(&characters, range: NSRange(location: start, length: end - start))
        let skipped = code.filter { $0.upperBound > start && $0.location < end }.sorted { $0.location < $1.location }
        let dollar = unichar(36), backslash = unichar(92), newline = unichar(10), space = unichar(32), tab = unichar(9)
        let count = characters.count, caret = caret - start

        func isDollar(_ i: Int) -> Bool { i < count && characters[i] == dollar }
        var next = 0
        func codeEnd(at i: Int) -> Int? {
            while next < skipped.count, skipped[next].upperBound - start <= i { next += 1 }
            return next < skipped.count && skipped[next].location - start <= i ? skipped[next].upperBound - start : nil
        }
        /// The next dollar sign that isn't escaped.
        func closing(from first: Int, double: Bool) -> Int? {
            var i = first
            while i < count {
                // A backslash just typed starts a command. It doesn't escape the closing dollar sign behind the caret.
                if characters[i] == backslash { i += i + 1 == caret && isDollar(i + 1) ? 1 : 2; continue }
                if characters[i] == newline && !double { return nil }
                if isDollar(i), !double || isDollar(i + 1) { return i }
                i += 1
            }
            return nil
        }

        var i = 0
        while i < caret {
            if let end = codeEnd(at: i) { i = max(end, i + 1); continue }
            if characters[i] == backslash { i += 2; continue }
            guard characters[i] == dollar else { i += 1; continue }
            if isDollar(i + 1) {
                if caret == i + 1 { return (NSRange(location: start + i, length: 2), false) }
                guard let close = closing(from: i + 2, double: true) else { i += 2; continue }
                if caret <= close { return caret >= i + 2 ? (NSRange(location: start + i, length: close + 2 - i), true) : nil }
                i = close + 2
                continue
            }
            guard let close = closing(from: i + 1, double: false), characters[i + 1] != space, characters[i + 1] != tab else { i += 1; continue }
            let endsInSpace = characters[close - 1] == space || characters[close - 1] == tab
            // "$5 and $10" is money. A space at the end belongs to a formula only while it is being written.
            let isBeingWritten = endsInSpace && caret > i && caret <= close && (caret == close || characters[i..<close].contains(backslash))
                && !(close + 1 < count && isWordCharacter(characters[close + 1]))
            guard !endsInSpace || isBeingWritten else { i += 1; continue }
            if caret <= close { return (NSRange(location: start + i, length: close + 1 - i), false) }
            i = close + 1
        }
        return nil
    }

    static func isLetter(_ c: unichar) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
    private static func isWordCharacter(_ c: unichar) -> Bool { isLetter(c) || (48...57).contains(c) }
}

// MARK: - Reading the LaTeX

private struct Parser {
    private let text: [unichar]
    private let offset: Int
    var slots: [MathEquation.Slot] = []
    var nodes: [MathEquation.Node] = []
    private let counts = LaTeXCatalogue.shared.argumentCounts

    private let open = unichar(123), close = unichar(125), backslash = unichar(92), caret = unichar(94), underscore = unichar(95)
    private let ampersand = unichar(38), leftBracket = unichar(91), rightBracket = unichar(93), star = unichar(42), equals = unichar(61)

    init(_ source: NSString, offset: Int) {
        var characters = [unichar](repeating: 0, count: source.length)
        source.getCharacters(&characters, range: NSRange(location: 0, length: source.length))
        text = characters
        self.offset = offset
    }

    private typealias Part = (range: Range<Int>, isText: Bool)

    mutating func parse(_ start: Int, _ end: Int, parent: Int?, depth: Int) {
        guard depth < 40 else { return }
        var i = start
        while i < end {
            if isSpace(text[i]) || text[i] == close || text[i] == ampersand { i += 1; continue }
            let first = i
            var parts: [Part] = []
            switch text[i] {
            case backslash:
                let name = commandName(at: i, end)
                i = min(end, i + max(2, 1 + name.count))
                switch name {
                case "": continue
                case "begin": environment(&i, end, &parts)
                case "left": fence(&i, end, &parts)
                default: arguments(of: name, &i, end, &parts)
                }
            case open:
                let last = closingBrace(from: i, end)
                parse(i + 1, last, parent: parent, depth: depth + 1)
                i = min(end, last + 1)
            case caret, underscore:
                break
            default:
                i += 1
            }
            scripts(&i, end, &parts)
            if i == first { i += 1 }
            guard !parts.isEmpty else { continue }
            let node = nodes.count
            nodes.append(.init(range: NSRange(location: offset + first, length: i - first), slots: [], parent: parent))
            for part in parts {
                let slot = slots.count
                slots.append(.init(range: NSRange(location: offset + part.range.lowerBound, length: part.range.count), isText: part.isText,
                                   node: node, isBlank: text[part.range].allSatisfy(isSpace)))
                nodes[node].slots.append(slot)
                let before = slots.count
                parse(part.range.lowerBound, part.range.upperBound, parent: slot, depth: depth + 1)
                slots[slot].hasSlots = slots.count > before
            }
        }
    }

    /// `{a}{b}` behind a command, and the `[n]` of a root.
    private func arguments(of name: String, _ i: inout Int, _ end: Int, _ parts: inout [Part]) {
        if i < end, text[i] == star { i += 1 }
        let isText = name.hasPrefix("text") && name != "textstyle" || name.hasPrefix("math") || ["operatorname", "mbox", "hbox", "fbox", "tag", "label"].contains(name)
        if name == "sqrt" || name.hasPrefix("x"), let bracket = skipSpaces(i, end), text[bracket] == leftBracket {
            var last = bracket + 1
            while last < end, text[last] != rightBracket { last = text[last] == open ? closingBrace(from: last, end) + 1 : text[last] == backslash ? last + 2 : last + 1 }
            last = min(last, end)
            parts.append((bracket + 1..<last, false))
            i = min(end, last + 1)
        }
        let count = counts[name] ?? 0
        guard count < 5 else { return }
        for argument in 0..<count {
            guard let next = skipSpaces(i, end) else { return }
            if text[next] == open {
                let last = closingBrace(from: next, end)
                // The first argument of these is the name of a color.
                parts.append((next + 1..<last, isText && name != "textcolor" || argument == 0 && name.contains("color")))
                i = min(end, last + 1)
            } else if text[next] == backslash || text[next] == close || text[next] == ampersand {
                return
            } else {
                i = next + 1
            }
        }
    }

    /// `_{…}` and `^{…}`. A single letter, as in `x^2`, is not a place to fill in.
    private func scripts(_ i: inout Int, _ end: Int, _ parts: inout [Part]) {
        while let mark = skipSpaces(i, end), text[mark] == caret || text[mark] == underscore {
            guard let next = skipSpaces(mark + 1, end), text[next] != close, text[next] != ampersand else { i = mark + 1; return }
            if text[next] == open {
                let last = closingBrace(from: next, end)
                parts.append((next + 1..<last, false))
                i = min(end, last + 1)
            } else {
                i = text[next] == backslash ? min(end, next + max(2, 1 + commandName(at: next, end).count)) : next + 1
            }
        }
    }

    /// The cells of `\begin{pmatrix} a & b \\ c & d \end{pmatrix}`.
    private func environment(_ i: inout Int, _ end: Int, _ parts: inout [Part]) {
        guard i < end, text[i] == open else { return }
        var last = closingBrace(from: i, end)
        let name = String(utf16CodeUnits: Array(text[i + 1..<last]), count: last - i - 1)
        i = min(end, last + 1)
        if ["array", "alignedat", "alignat", "alignat*", "subarray"].contains(name), i < end, text[i] == open {
            last = closingBrace(from: i, end)
            i = min(end, last + 1)
        }
        let isAligned = name.contains("align") || name == "split"
        var cell = i, depth = 0, cellsInRow = 0, hasColumns = false
        func add(upTo limit: Int, isLast: Bool, to parts: inout [Part]) {
            var start = cell
            // `&= b`: the equals sign is already there.
            if isAligned, cellsInRow > 0, let sign = skipSpaces(cell, limit), text[sign] == equals { start = sign + 1 }
            // A `\\` after the last row doesn't start another one. In a single column only the two spaces of
            // a fresh template tell an empty row from that.
            if isLast, cellsInRow == 0, !parts.isEmpty, text[start..<limit].allSatisfy(isSpace),
               hasColumns || limit - start < 2 || text[start..<limit].contains(10) { return }
            parts.append((start..<limit, false))
        }
        while i < end {
            if text[i] == open { i = min(end, closingBrace(from: i, end) + 1); continue }
            if text[i] == ampersand, depth == 0 {
                add(upTo: i, isLast: false, to: &parts)
                cellsInRow += 1
                hasColumns = true
                i += 1
                cell = i
                continue
            }
            guard text[i] == backslash else { i += 1; continue }
            let command = commandName(at: i, end)
            if command == "begin" {
                depth += 1
            } else if command == "end" {
                if depth == 0 {
                    add(upTo: i, isLast: true, to: &parts)
                    i = min(end, i + 4)
                    if i < end, text[i] == open { i = min(end, closingBrace(from: i, end) + 1) }
                    return
                }
                depth -= 1
            } else if command.isEmpty, depth == 0, i + 1 < end, text[i + 1] == backslash {
                add(upTo: i, isLast: false, to: &parts)
                cellsInRow = 0
                i += 2
                cell = i
                continue
            }
            i = min(end, i + max(2, 1 + command.count))
        }
        add(upTo: end, isLast: true, to: &parts)
    }

    /// What stands between `\left(` and `\right)`.
    private func fence(_ i: inout Int, _ end: Int, _ parts: inout [Part]) {
        func skipDelimiter(_ i: inout Int) {
            guard let next = skipSpaces(i, end) else { return }
            i = text[next] == backslash ? min(end, next + max(2, 1 + commandName(at: next, end).count)) : next + 1
        }
        skipDelimiter(&i)
        let start = i
        var depth = 0
        while i < end {
            guard text[i] == backslash else { i += 1; continue }
            let command = commandName(at: i, end)
            if command == "left" { depth += 1 }
            if command == "right" {
                if depth == 0 {
                    parts.append((start..<i, false))
                    i += 6
                    skipDelimiter(&i)
                    return
                }
                depth -= 1
            }
            i = min(end, i + max(2, 1 + command.count))
        }
        parts.append((start..<end, false))
    }

    private func isSpace(_ c: unichar) -> Bool { c == 32 || c == 10 || c == 9 || c == 13 }

    private func skipSpaces(_ start: Int, _ end: Int) -> Int? {
        var i = start
        while i < end, isSpace(text[i]) { i += 1 }
        return i < end ? i : nil
    }

    private func commandName(at backslash: Int, _ end: Int) -> String {
        var i = backslash + 1
        while i < end, MathEquation.isLetter(text[i]) { i += 1 }
        return String(utf16CodeUnits: Array(text[min(backslash + 1, i)..<i]), count: max(0, i - backslash - 1))
    }

    /// The brace that closes the one at `start`, or `end`.
    private func closingBrace(from start: Int, _ end: Int) -> Int {
        var depth = 0, i = start
        while i < end {
            switch text[i] {
            case backslash: i += 1
            case open: depth += 1
            case close:
                depth -= 1
                if depth == 0 { return i }
            default: break
            }
            i += 1
        }
        return end
    }

    func isBalanced(_ start: Int, _ end: Int) -> Bool {
        var depth = 0, i = start
        while i < end {
            switch text[i] {
            case backslash: i += 1
            case open: depth += 1
            case close:
                depth -= 1
                if depth < 0 { return false }
            default: break
            }
            i += 1
        }
        return depth == 0
    }
}

// MARK: - What is being typed

/// The command being typed in front of the caret.
struct MathQuery: Equatable {
    /// What accepting a suggestion replaces, with the `\` or `/`.
    let range: NSRange
    let text: String
    /// Began with `\` or `/`.
    let isExplicit: Bool
    /// The name in `\begin{…}`.
    var isEnvironment = false

    init?(in equation: MathEquation, caret: Int) {
        let source = equation.source as NSString
        let start = equation.content.location - equation.range.location, end = caret - equation.range.location
        guard end > start else { return nil }
        func character(_ i: Int) -> unichar { source.character(at: i) }
        func make(_ from: Int, _ textStart: Int, explicit: Bool) -> MathQuery {
            MathQuery(range: NSRange(location: equation.range.location + from, length: end - from),
                      text: source.substring(with: NSRange(location: textStart, length: end - textStart)), isExplicit: explicit)
        }

        var word = end
        while word > start, MathEquation.isLetter(character(word - 1)) { word -= 1 }

        let begin = #"\begin{"# as NSString
        var name = word
        if name == end, name > start, character(name - 1) == 42 { name -= 1; while name > start, MathEquation.isLetter(character(name - 1)) { name -= 1 } }
        if name - begin.length >= start, source.substring(with: NSRange(location: name - begin.length, length: begin.length)) == begin as String {
            // The brace after it may already be there.
            let after = source.length > end && character(end) == 125 ? 1 : 0
            let name = make(name - begin.length, name, explicit: true)
            self = MathQuery(range: NSRange(location: name.range.location, length: name.range.length + after), text: name.text,
                             isExplicit: true, isEnvironment: true)
            return
        }

        let isText = equation.slot(at: caret)?.isText == true
        if word > start, Self.isEscaping(source, word - 1, from: start) {
            self = make(word - 1, word, explicit: true)
            return
        }
        // In the middle of a word nothing new is being typed.
        if end < source.length, MathEquation.isLetter(character(end)) { return nil }
        if word < end, word > start, Self.isSlash(source, word - 1, from: start) {
            self = make(word - 1, word, explicit: true)
            return
        }

        // `\belongs to`: letters and single spaces back to a `\` or `/`.
        var i = end, spaces = 0
        while i > start, end - i < 40 {
            let c = character(i - 1)
            if c == 32 {
                if i < end, character(i) == 32 { break }
                spaces += 1
            } else if !MathEquation.isLetter(c) {
                if spaces > 0, i < end, character(i) != 32, Self.isEscaping(source, i - 1, from: start) || Self.isSlash(source, i - 1, from: start) {
                    let query = make(i - 1, i, explicit: true)
                    if LaTeXMatcher.startsPhrase(query.text) { self = query; return }
                }
                break
            }
            i -= 1
        }
        guard end - word >= 2, !isText else { return nil }
        self = make(word, word, explicit: false)
    }

    private init(range: NSRange, text: String, isExplicit: Bool, isEnvironment: Bool = false) {
        self.range = range
        self.text = text
        self.isExplicit = isExplicit
        self.isEnvironment = isEnvironment
    }

    var matches: [LaTeXMatch] {
        guard isEnvironment else { return LaTeXMatcher.matches(for: text, isExplicit: isExplicit) }
        let typed = text.lowercased()
        return LaTeXCatalogue.environments.filter { $0.name.lowercased().hasPrefix(typed) }.map { LaTeXMatch(command: $0, phrase: nil) }
    }

    /// A backslash that starts a command, not the second one of a line break.
    private static func isEscaping(_ text: NSString, _ index: Int, from start: Int) -> Bool {
        var i = index
        while i >= start, text.character(at: i) == 92 { i -= 1 }
        return (index - i) % 2 == 1
    }

    /// Whether a character typed at `index` would be escaped by the backslash in front of it, as in `\$`.
    static func isEscaped(_ text: NSString, _ index: Int) -> Bool {
        index > 0 && index <= text.length && isEscaping(text, index - 1, from: 0)
    }

    /// A `/` that starts a word. After a letter or a number it divides.
    private static func isSlash(_ text: NSString, _ index: Int, from start: Int) -> Bool {
        guard index >= start, text.character(at: index) == 47 else { return false }
        return index == start || [32, 9, 10, 123, 40, 91, 38].contains(text.character(at: index - 1))
    }
}
