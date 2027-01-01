import Foundation

/// Where Vim motions and text objects lead, worked out on plain text in UTF-16 offsets.
struct VimText {
    let text: NSString
    var length: Int { text.length }

    init(_ string: String) { text = string as NSString }

    struct Motion: Equatable {
        var target: Int
        /// An operator takes the character at the target as well.
        var inclusive = false
        /// An operator takes whole lines.
        var linewise = false
    }

    // MARK: Lines

    func line(at location: Int) -> (start: Int, end: Int, next: Int) {
        var start = 0, next = 0, end = 0
        text.getLineStart(&start, end: &next, contentsEnd: &end, for: NSRange(location: min(max(0, location), length), length: 0))
        return (start, end, next)
    }

    /// The last place a block cursor can rest on a line.
    func lastColumn(of location: Int) -> Int {
        let line = line(at: location)
        return line.end > line.start ? before(line.end) : line.start
    }

    func clamp(_ location: Int) -> Int { min(max(0, location), lastColumn(of: location)) }

    func firstNonBlank(_ location: Int) -> Int {
        let line = line(at: location)
        var index = line.start
        while index < line.end, isSpace(index) { index += 1 }
        return index == line.end ? lastColumn(of: location) : index
    }

    func lineStart(byMoving delta: Int, from location: Int) -> Int? {
        var start = line(at: location).start
        for _ in 0..<abs(delta) {
            if delta > 0 {
                let current = line(at: start)
                guard current.next > current.end else { return start == line(at: location).start ? nil : start }
                start = current.next
            } else {
                guard start > 0 else { return start == line(at: location).start ? nil : start }
                start = line(at: start - 1).start
            }
        }
        return start
    }

    func column(_ location: Int) -> Int { location - line(at: location).start }

    func place(column: Int, onLineAt start: Int) -> Int {
        let target = min(start + column, lastColumn(of: start))
        return target < length ? text.rangeOfComposedCharacterSequence(at: target).location : target
    }

    /// The start of a line counted from 1.
    func start(ofLine number: Int) -> Int {
        var start = 0
        for _ in 1..<max(1, number) {
            let current = line(at: start)
            guard current.next > current.end, current.next <= length else { break }
            start = current.next
        }
        return start
    }

    // MARK: Characters

    func after(_ index: Int) -> Int { index < length ? text.rangeOfComposedCharacterSequence(at: index).upperBound : length }
    func before(_ index: Int) -> Int { index > 0 ? text.rangeOfComposedCharacterSequence(at: index - 1).location : 0 }

    private func isNewline(_ index: Int) -> Bool { [10, 13, 0x2028, 0x2029].contains(text.character(at: index)) }
    func isSpace(_ index: Int) -> Bool {
        guard let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
    private func isEmptyLine(_ index: Int) -> Bool {
        isNewline(index) && (index == 0 || isNewline(index - 1))
    }

    /// 0 for blanks, then words and punctuation. A big word is anything between blanks.
    private func kind(_ index: Int, big: Bool) -> Int {
        if isSpace(index) { return 0 }
        guard !big, let scalar = Unicode.Scalar(text.character(at: index)) else { return 1 }
        return scalar == "_" || CharacterSet.alphanumerics.contains(scalar) ? 1 : 2
    }

    // MARK: Words

    func nextWord(_ from: Int, big: Bool) -> Int {
        guard from < length else { return length }
        var index = from
        let start = kind(index, big: big)
        if start != 0 { while index < length, kind(index, big: big) == start { index += 1 } }
        else { index += 1 }
        while index < length, isSpace(index), !isEmptyLine(index) { index += 1 }
        return index
    }

    func wordEnd(_ from: Int, big: Bool) -> Int {
        var index = from + 1
        while index < length, isSpace(index) { index += 1 }
        guard index < length else { return max(from, length - 1) }
        let group = kind(index, big: big)
        while index + 1 < length, kind(index + 1, big: big) == group { index += 1 }
        return text.rangeOfComposedCharacterSequence(at: index).location
    }

    func previousWord(_ from: Int, big: Bool) -> Int {
        var index = from - 1
        while index > 0, isSpace(index), !isEmptyLine(index) { index -= 1 }
        guard index > 0 else { return 0 }
        let group = kind(index, big: big)
        guard group != 0 else { return index }
        while index > 0, kind(index - 1, big: big) == group { index -= 1 }
        return index
    }

    func previousWordEnd(_ from: Int, big: Bool) -> Int {
        var index = from
        guard index < length else { return before(length) }
        let group = kind(index, big: big)
        if group != 0 { while index > 0, kind(index, big: big) == group { index -= 1 } } else { index -= 1 }
        while index > 0, isSpace(index), !isEmptyLine(index) { index -= 1 }
        return max(0, index)
    }

    // MARK: Paragraphs, brackets and characters

    func paragraph(_ from: Int, forward: Bool) -> Int {
        var start = line(at: from).start
        var leftBlank = false
        while true {
            let current = line(at: start)
            let blank = current.start == current.end
            if blank, leftBlank { return start }
            if !blank { leftBlank = true }
            if forward {
                guard current.next > current.end else { return length }
                start = current.next
            } else {
                guard start > 0 else { return 0 }
                start = line(at: start - 1).start
            }
        }
    }

    func find(_ character: Character, from: Int, forward: Bool, until: Bool, count: Int) -> Int? {
        let line = line(at: from)
        var index = from, left = count
        // Repeating `t` would stay in front of the same character.
        while true {
            let next = forward ? after(index) : before(index)
            guard forward ? next < line.end : (index > line.start && next >= line.start), next != index else { return nil }
            index = next
            if text.substring(with: text.rangeOfComposedCharacterSequence(at: index)) == String(character) {
                left -= 1
                if left == 0 { return until ? (forward ? before(index) : after(index)) : index }
            }
        }
    }

    private static let pairs: [unichar: (other: unichar, forward: Bool)] = [
        40: (41, true), 41: (40, false), 91: (93, true), 93: (91, false), 123: (125, true), 125: (123, false)
    ]

    func matchingBracket(_ from: Int) -> Int? {
        let line = line(at: from)
        guard let start = (from..<max(from, line.end)).first(where: { Self.pairs[text.character(at: $0)] != nil }),
              let pair = Self.pairs[text.character(at: start)] else { return nil }
        return partner(of: start, open: text.character(at: start), close: pair.other, forward: pair.forward)
    }

    private func partner(of start: Int, open: unichar, close: unichar, forward: Bool) -> Int? {
        var depth = 0, index = start
        while index >= 0, index < length {
            let character = text.character(at: index)
            if character == open { depth += 1 } else if character == close { depth -= 1 }
            if depth == 0 { return index }
            index += forward ? 1 : -1
        }
        return nil
    }

    // MARK: Text objects

    func object(_ key: Character, at location: Int, around: Bool) -> (range: NSRange, linewise: Bool)? {
        func range(_ from: Int, _ to: Int) -> (NSRange, Bool) { (NSRange(location: from, length: max(0, to - from)), false) }
        switch key {
        case "w", "W":
            let line = line(at: location)
            guard location < line.end else { return line.start == line.end ? range(location, location) : nil }
            let big = key == "W", group = kind(location, big: big)
            var from = location, to = location
            while from > line.start, kind(from - 1, big: big) == group { from -= 1 }
            while to < line.end, kind(to, big: big) == group { to += 1 }
            guard around else { return range(from, to) }
            if group == 0 {
                if to < line.end { let next = kind(to, big: big); while to < line.end, kind(to, big: big) == next { to += 1 } }
            } else if to < line.end, isSpace(to) {
                while to < line.end, isSpace(to) { to += 1 }
            } else {
                while from > line.start, isSpace(from - 1) { from -= 1 }
            }
            return range(from, to)
        case "p":
            guard length > 0 else { return nil }
            func blank(_ start: Int) -> Bool { let line = line(at: start); return (line.start..<line.end).allSatisfy(isSpace) }
            var from = line(at: location).start, to = line(at: location).next
            let kind = blank(from)
            while from > 0 { let previous = line(at: from - 1).start; guard blank(previous) == kind else { break }; from = previous }
            func extend(_ wanted: Bool) {
                while to < length, blank(to) == wanted { let next = line(at: to).next; guard next > to else { break }; to = next }
            }
            extend(kind)
            if around {
                let end = to
                extend(!kind)
                // The last paragraph has no empty lines after it, so those before it go.
                while to == end, !kind, from > 0, blank(line(at: from - 1).start) { from = line(at: from - 1).start }
            }
            return (NSRange(location: from, length: to - from), true)
        case "\"", "'", "`", "*", "_", "$":
            // Quotes, and the marks that wrap text in Markdown.
            let line = line(at: location), mark = String(key).utf16.first!
            // `**bold**` is wrapped in two runs of two.
            let joins = "*_$".contains(key)
            var marks: [Range<Int>] = []
            for index in line.start..<line.end where text.character(at: index) == mark {
                if joins, let last = marks.last, last.upperBound == index { marks[marks.count - 1] = last.lowerBound..<index + 1 }
                else { marks.append(index..<index + 1) }
            }
            var index = 0
            while index + 1 < marks.count {
                let (open, close) = (marks[index], marks[index + 1])
                if location < close.upperBound {
                    guard around else { return range(open.upperBound, close.lowerBound) }
                    var from = open.lowerBound, to = close.upperBound
                    if !joins {
                        while to < line.end, isSpace(to) { to += 1 }
                        if to == close.upperBound { while from > line.start, isSpace(from - 1) { from -= 1 } }
                    }
                    return range(from, to)
                }
                index += 2
            }
            return nil
        case "(", ")", "b", "[", "]", "{", "}", "B":
            let (open, close): (unichar, unichar) = "[]".contains(key) ? (91, 93) : "{}B".contains(key) ? (123, 125) : (40, 41)
            var depth = 0, index = min(location, length - 1)
            while index >= 0 {
                let character = text.character(at: index)
                if character == close, index != location { depth += 1 }
                if character == open {
                    if depth == 0 { break }
                    depth -= 1
                }
                index -= 1
            }
            guard index >= 0, let end = partner(of: index, open: open, close: close, forward: true) else { return nil }
            if around { return range(index, end + 1) }
            // Brackets on lines of their own keep them.
            let first = line(at: index).next, last = line(at: end).start
            if line(at: index).end == index + 1, first < last, (last..<end).allSatisfy(isSpace) {
                return (NSRange(location: first, length: last - first), true)
            }
            return range(index + 1, end)
        default:
            return nil
        }
    }
}

/// A search typed with `/`, `?`, `n` or `N`, which starts at the cursor as in Vim.
public struct VimSearch: Equatable, Sendable {
    public var from: Int
    public var forward: Bool

    public init(from: Int, forward: Bool) {
        self.from = from
        self.forward = forward
    }

    /// The first match after the cursor, or the last one before it going up. Both wrap around the ends of the text.
    public func matchIndex(in matches: [NSRange]) -> Int? {
        guard !matches.isEmpty else { return nil }
        if forward { return matches.firstIndex { $0.location > from } ?? 0 }
        return matches.lastIndex { $0.location < from } ?? matches.count - 1
    }
}
