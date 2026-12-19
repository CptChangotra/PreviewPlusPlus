import Foundation

public struct DocumentFindOptions: Hashable, Sendable {
    public var matchCase = false
    public var wholeWord = false
    public var regularExpression = false
    public var relaxed = false

    public init() {}
}

/// Matches on normalized text and maps back to the original UTF-16 offsets used by AppKit and PDFKit.
public struct DocumentSearchPattern: Sendable {
    private let regex: NSRegularExpression
    private let options: DocumentFindOptions

    public init?(_ query: String, options: DocumentFindOptions) throws {
        self.options = options
        let normalized = options.relaxed
            ? query.folding(options: .diacriticInsensitive, locale: nil)
            : query
        let needle = options.relaxed && !options.regularExpression && !options.wholeWord
            ? normalized.filter { !$0.isWhitespace }
            : normalized
        guard !needle.isEmpty else { return nil }

        var pattern = options.regularExpression ? needle : NSRegularExpression.escapedPattern(for: needle)
        if options.relaxed && options.wholeWord && !options.regularExpression {
            pattern = needle.filter { !$0.isWhitespace }
                .map { NSRegularExpression.escapedPattern(for: String($0)) }
                .joined(separator: #"\s*"#)
        }
        guard !pattern.isEmpty else { return nil }
        if options.wholeWord {
            pattern = #"(?<![\p{L}\p{M}\p{N}_])(?:"# + pattern + #")(?![\p{L}\p{M}\p{N}_])"#
        }
        regex = try NSRegularExpression(pattern: pattern, options: options.matchCase ? [] : [.caseInsensitive])
    }

    public func ranges(in text: String, limit: Int = .max) -> [NSRange] {
        guard limit > 0 else { return [] }
        if !options.relaxed { return matches(in: text, limit: limit) }
        var normalized = ""
        var offsets: [NSRange] = []
        var originalOffset = 0
        for character in text {
            if Task.isCancelled { return [] }
            let original = String(character)
            let source = NSRange(location: originalOffset, length: original.utf16.count)
            originalOffset = source.upperBound
            if !options.regularExpression && !options.wholeWord && character.isWhitespace { continue }
            let folded = original.folding(options: .diacriticInsensitive, locale: nil)
            normalized += folded
            offsets.append(contentsOf: repeatElement(source, count: folded.utf16.count))
        }
        return matches(in: normalized, limit: limit).map { NSUnionRange(offsets[$0.location], offsets[$0.upperBound - 1]) }
    }

    private func matches(in text: String, limit: Int) -> [NSRange] {
        var ranges: [NSRange] = []
        regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: text.utf16.count)) { result, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let range = result?.range, range.length > 0 else { return }
            ranges.append(range)
            if ranges.count >= limit { stop.pointee = true }
        }
        return ranges
    }
}
