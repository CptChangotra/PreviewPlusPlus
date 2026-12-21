import AppKit

/// Typing the second half of a pair the editor has already closed: `(a|)` and `*a|*`.
enum MarkdownPairs {
    /// Whether `typed` is already behind the caret and closes something in front of it, so the caret only has to step over it.
    static func isClosing(_ typed: String, in text: NSString, at caret: Int) -> Bool {
        guard ["*", ")", "]"].contains(typed), let mark = typed.utf16.first,
              caret > 0, caret < text.length, text.character(at: caret) == mark else { return false }
        let before = paragraph(in: text, before: caret)
        if mark == star { return starsClose(before) }
        let open = unichar(mark == 41 ? 40 : 91)
        var depth = 0
        for character in before {
            if character == open { depth += 1 } else if character == mark { depth = max(0, depth - 1) }
        }
        return depth > 0
    }

    /// `* item` and `2 * 3`: a space straight after an opening star means it was not for emphasis. Returns the stars
    /// that were added behind the caret.
    static func unusedStars(in text: NSString, at caret: Int) -> NSRange? {
        var start = caret, end = caret
        while start > 0, text.character(at: start - 1) == star { start -= 1 }
        while end < text.length, text.character(at: end) == star { end += 1 }
        guard end > caret, end - caret == caret - start, start == 0 || isSpace(text.character(at: start - 1)),
              end == text.length || isSpace(text.character(at: end)) else { return nil }
        return NSRange(location: caret, length: end - caret)
    }

    private static let star = unichar(42)

    /// Whether the text ends inside emphasis that a star would close. Straight after the opening stars, as in `*|*`,
    /// another one opens `**|**` instead.
    private static func starsClose(_ text: [unichar]) -> Bool {
        var open = 0, i = 0
        while i < text.count {
            guard text[i] == star else { i += text[i] == 92 ? 2 : 1; continue }
            let start = i
            while i < text.count, text[i] == star { i += 1 }
            let followsText = start > 0 && !isSpace(text[start - 1])
            if followsText, open > 0 {
                open = max(0, open - (i - start))
            } else if i == text.count {
                return false
            } else if !isSpace(text[i]) {
                open += i - start
            }
        }
        // A star behind a backslash is only a star.
        return open > 0 && i == text.count && text.last.map(isSpace) == false
    }

    /// From the last blank line, because emphasis and links end there.
    private static func paragraph(in text: NSString, before caret: Int) -> [unichar] {
        let window = NSRange(location: max(0, caret - 5000), length: min(caret, 5000))
        let gap = text.range(of: "\n\n", options: .backwards, range: window)
        let start = gap.location == NSNotFound ? window.location : gap.upperBound
        var characters = [unichar](repeating: 0, count: caret - start)
        text.getCharacters(&characters, range: NSRange(location: start, length: caret - start))
        return characters
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 32 || c == 10 || c == 9 || c == 13 }
}
