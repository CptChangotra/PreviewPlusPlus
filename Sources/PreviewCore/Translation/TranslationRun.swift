import Foundation

/// Part of a passage that shares one format. Translators carry `style` over to the matching words.
public struct TranslationRun: Codable, Hashable, Sendable {
    public var text: String
    /// Which of the passage's formats the words have. `nil` is the plain one.
    public var style: Int?
    /// Code, formulas, and addresses stay as they are.
    public var isKept: Bool

    public init(_ text: String, style: Int? = nil, isKept: Bool = false) {
        self.text = text
        self.style = style
        self.isKept = isKept
    }
}

/// A passage translated in one go, such as a paragraph, a heading, or a table cell.
public struct TranslationSegment: Sendable {
    /// What its translation replaces, in UTF-16 units of the original.
    public let range: NSRange
    public let runs: [TranslationRun]
    /// The styles that are links. Losing one loses more than a look.
    public let links: Set<Int>

    public init(range: NSRange, runs: [TranslationRun], links: Set<Int> = []) {
        self.range = range
        self.runs = runs
        self.links = links
    }
}

extension [TranslationRun] {
    public var text: String { map(\.text).joined() }

    /// Has words to translate, not only numbers, code, or addresses.
    public var hasWords: Bool { contains { !$0.isKept && $0.text.contains(where: \.isLetter) } }

    /// Only words, in one format.
    public var isPlain: Bool { allSatisfy { $0.style == nil && !$0.isKept } }

    public var styles: Set<Int> { Set(compactMap(\.style)) }

    /// Fits a translation to these runs. Kept text is found by its own words, since a translator can misplace a
    /// format by a character or two. `nil` when some of it got lost.
    public func matched(with translation: [TranslationRun]) -> [TranslationRun]? {
        var characters: [(character: Character, style: Int?)] = []
        for run in translation { characters += run.text.map { ($0, run.style) } }
        let kept = indices.filter { self[$0].isKept }
        var owners = [Int?](repeating: nil, count: characters.count)

        // The longest first, so `a` isn't taken from inside `a.txt`.
        for (text, sources) in Dictionary(grouping: kept, by: { self[$0].text }).sorted(by: {
            ($0.key.count, $1.key) > ($1.key.count, $0.key)
        }) {
            let wanted = Array<Character>(text)
            var found = 0, start = 0
            while !wanted.isEmpty, start + wanted.count <= characters.count {
                let range = start..<start + wanted.count
                // Code named `a` is not the "a" in the middle of a word. Korean and others put endings of their own
                // script right after it, though.
                func splitsWord(_ inside: Int, _ outside: Int) -> Bool {
                    guard characters.indices.contains(outside) else { return false }
                    let pair = [characters[inside].character, characters[outside].character]
                    return pair.allSatisfy { $0.isLetter && !$0.isWide } && pair[0].isLatin == pair[1].isLatin
                }
                guard zip(range, wanted).allSatisfy({ characters[$0].character == $1 && owners[$0] == nil }),
                      !splitsWord(range.lowerBound, range.lowerBound - 1), !splitsWord(range.upperBound - 1, range.upperBound) else {
                    start += 1
                    continue
                }
                let source = sources[Swift.min(found, sources.count - 1)]
                for index in range { owners[index] = source }
                found += 1
                start = range.upperBound
            }
            if found < sources.count { return nil }
        }
        for index in characters.indices {
            if let owner = owners[index] { characters[index].style = self[owner].style }
        }
        // Apple's translator can write the first bracket of a kept `[^1]` twice.
        for index in characters.indices.reversed() where owners[index] == nil && "[]".contains(characters[index].character) {
            let bracket = characters[index].character
            let isExtra = !contains { !$0.isKept && $0.text.contains(bracket) } && [index - 1, index + 1].contains {
                owners.indices.contains($0) && owners[$0] != nil && characters[$0].character == bracket
            }
            if isExtra {
                characters.remove(at: index)
                owners.remove(at: index)
            }
        }
        Self.moveToWordEdges(&characters, fixed: owners.map { $0 != nil })

        var result: [TranslationRun] = []
        var last: (style: Int?, owner: Int?)?
        for (index, item) in characters.enumerated() {
            if let last, last.style == item.style, last.owner == owners[index] {
                result[result.count - 1].text.append(item.character)
            } else {
                result.append(TranslationRun(String(item.character), style: item.style, isKept: owners[index] != nil))
            }
            last = (item.style, owners[index])
        }
        return result
    }

    /// A format never starts or ends inside a word. Chinese and Japanese have no spaces to tell words by.
    private static func moveToWordEdges(_ characters: inout [(character: Character, style: Int?)], fixed: [Bool]) {
        func isInWord(_ index: Int) -> Bool {
            !fixed[index] && characters[index].character.isLetter && !characters[index].character.isWide
        }
        var index = 1
        while index < characters.count {
            defer { index += 1 }
            guard characters[index].style != characters[index - 1].style, isInWord(index), isInWord(index - 1) else { continue }
            var start = index - 1, end = index
            while start > 0, isInWord(start - 1) { start -= 1 }
            while end + 1 < characters.count, isInWord(end + 1) { end += 1 }
            // The whole word takes the format that most of it has.
            let half = (end - start + 1) / 2
            let style = index - start > half ? characters[index - 1].style : characters[index].style
            for position in start...end { characters[position].style = style }
            index = end
        }
    }
}

extension Character {
    fileprivate var isLatin: Bool {
        unicodeScalars.first.map { $0.value < 0x250 || (0x1E00...0x1EFF).contains($0.value) } ?? false
    }

    /// Written without spaces between words, and twice as wide as a Latin letter.
    public var isWide: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return (0x2E80...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value)
            || (0xFF00...0xFF60).contains(value) || (0x20000...0x3FFFF).contains(value)
    }
}
