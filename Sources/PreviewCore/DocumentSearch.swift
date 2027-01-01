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
    /// Used for text with soft hyphens in it, as looking for them everywhere is slower.
    private let hyphenated: NSRegularExpression?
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

        var pattern = options.regularExpression ? needle : needle.map(Self.pattern(for:)).joined()
        if options.relaxed && options.wholeWord && !options.regularExpression {
            pattern = needle.filter { !$0.isWhitespace }
                .map(Self.pattern(for:))
                .joined(separator: #"\s*"#)
        }
        guard !pattern.isEmpty else { return nil }
        if options.wholeWord {
            pattern = #"(?<![\p{L}\p{M}\p{N}_])(?:"# + pattern + #")(?![\p{L}\p{M}\p{N}_])"#
        }
        regex = try NSRegularExpression(pattern: pattern, options: options.matchCase ? [] : [.caseInsensitive])
        if options.relaxed || options.regularExpression {
            hyphenated = nil
        } else {
            let literal = Self.literal(needle)
            hyphenated = try NSRegularExpression(
                pattern: options.wholeWord ? #"(?<![\p{L}\p{M}\p{N}_])(?:\#(literal))(?![\p{L}\p{M}\p{N}_])"# : literal, options: regex.options
            )
        }
    }

    /// A regular expression that finds `text` as it is written.
    /// Books hide soft hyphens in words, which show only where a line breaks.
    public static func literal(_ text: String) -> String { text.map(pattern(for:)).joined(separator: #"\x{AD}?"#) }

    /// PDFs and files from other systems may write `ü` as a `u` followed by its dots.
    private static func pattern(for character: Character) -> String {
        let composed = String(character).precomposedStringWithCanonicalMapping
        let decomposed = String(character).decomposedStringWithCanonicalMapping
        let pattern = NSRegularExpression.escapedPattern(for: composed)
        guard Array(composed.unicodeScalars) != Array(decomposed.unicodeScalars) else { return pattern }
        return "(?:\(pattern)|\(NSRegularExpression.escapedPattern(for: decomposed)))"
    }

    public func ranges(in text: String, limit: Int = .max) -> [NSRange] {
        guard limit > 0 else { return [] }
        guard options.relaxed else { return matches(in: text, limit: limit).map(\.range) }
        guard let (normalized, original) = relaxedText(text) else { return [] }
        return matches(in: normalized, limit: limit).map { original.range(of: $0.range) }
    }

    /// Every match, with the text that takes its place. In a regular expression, `$1` stands for its first group.
    public func replacements(in text: String, with template: String) -> [(range: NSRange, text: String)] {
        guard options.regularExpression else { return ranges(in: text).map { ($0, template) } }
        let results: [NSTextCheckingResult]
        if options.relaxed {
            guard let (normalized, original) = relaxedText(text) else { return [] }
            // The groups are read from the text as written, so accents survive.
            results = matches(in: normalized, limit: .max).map { result in
                var ranges = (0..<result.numberOfRanges).map { original.range(of: result.range(at: $0)) }
                return .regularExpressionCheckingResult(ranges: &ranges, count: ranges.count, regularExpression: regex)
            }
        } else {
            results = matches(in: text, limit: .max)
        }
        return results.map { ($0.range, regex.replacementString(for: $0, in: text, offset: 0, template: template)) }
    }

    /// Where each UTF-16 unit of the relaxed text comes from in the original.
    private struct Offsets {
        var sources: [NSRange] = []
        var end = 0

        func range(of range: NSRange) -> NSRange {
            guard range.location != NSNotFound else { return range }
            guard range.length > 0 else {
                return NSRange(location: range.location < sources.count ? sources[range.location].location : end, length: 0)
            }
            return NSUnionRange(sources[range.location], sources[range.upperBound - 1])
        }
    }

    private func relaxedText(_ text: String) -> (String, Offsets)? {
        var normalized = ""
        var offsets = Offsets()
        for character in text {
            if Task.isCancelled { return nil }
            let original = String(character)
            let isSoftHyphen = character == "\u{AD}" && !options.regularExpression
            let source = NSRange(location: offsets.end, length: original.utf16.count)
            offsets.end = source.upperBound
            if isSoftHyphen || !options.regularExpression && !options.wholeWord && character.isWhitespace { continue }
            let folded = original.folding(options: .diacriticInsensitive, locale: nil)
            normalized += folded
            offsets.sources.append(contentsOf: repeatElement(source, count: folded.utf16.count))
        }
        return (normalized, offsets)
    }

    private func matches(in text: String, limit: Int) -> [NSTextCheckingResult] {
        var results: [NSTextCheckingResult] = []
        let regex = hyphenated.flatMap { (text as NSString).range(of: "\u{AD}", options: .literal).location == NSNotFound ? nil : $0 } ?? regex
        regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: text.utf16.count)) { result, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let result, result.range.length > 0 else { return }
            results.append(result)
            if results.count >= limit { stop.pointee = true }
        }
        return results
    }
}
