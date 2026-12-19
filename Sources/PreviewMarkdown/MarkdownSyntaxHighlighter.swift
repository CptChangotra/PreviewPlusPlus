import AppKit
import Foundation

extension NSAttributedString.Key {
    static let markdownCodeBlock = Self("PreviewPlusPlus.MarkdownCodeBlock")
    static let markdownMathBlock = Self("PreviewPlusPlus.MarkdownMathBlock")
    static let markdownBlockquote = Self("PreviewPlusPlus.MarkdownBlockquote")
    static let markdownInlineBackground = Self("PreviewPlusPlus.MarkdownInlineBackground")
}

public enum MarkdownTokenKind: String, Sendable {
    case heading1
    case heading2
    case heading3OrMore
    case bold
    case italic
    case strikethrough
    case inlineCode
    case fencedCodeBlock
    case blockquote
    case listMarker
    case checkbox
    case link
    case wikilink
    case highlight
    case tag
    case callout
    case horizontalRule
    case math
}

public struct MarkdownToken: Sendable, Equatable {
    public let kind: MarkdownTokenKind
    public let range: NSRange

    public init(kind: MarkdownTokenKind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Low-overhead native Markdown syntax highlighter with soothing macOS palette.
public final class MarkdownSyntaxHighlighter: @unchecked Sendable {
    private struct CompiledRule {
        let kind: MarkdownTokenKind
        let regex: NSRegularExpression
    }

    private let rules: [CompiledRule]

    public init() {
        let specs: [(MarkdownTokenKind, String, NSRegularExpression.Options)] = [
            (.heading1, #"^#\s+.*$"#, [.anchorsMatchLines]),
            (.heading2, #"^##\s+.*$"#, [.anchorsMatchLines]),
            (.heading3OrMore, #"^#{3,6}\s+.*$"#, [.anchorsMatchLines]),
            (.horizontalRule, #"^([-*_]){3,}\s*$"#, [.anchorsMatchLines]),
            (.blockquote, #"^>\s?.*$"#, [.anchorsMatchLines]),
            (.callout, #"^>\s?\[![A-Za-z]+\].*$"#, [.anchorsMatchLines]),
            (.checkbox, #"^\s*[-*]\s+\[[ xX]\]"#, [.anchorsMatchLines]),
            (.listMarker, #"^\s*(?:[-*]|\d+\.)\s+"#, [.anchorsMatchLines]),
            (.inlineCode, #"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#, []),
            (.bold, #"\*\*[^*\n]+\*\*|__[^_\n]+__"#, []),
            (.italic, #"(?<!\*)\*(?!\*)[^*\n]+(?<!\*)\*(?!\*)"#, []),
            (.highlight, "==[^=\\n]+==", []),
            (.strikethrough, #"~~[^~\n]+~~"#, []),
            (.wikilink, #"\[\[[^\]\n]+\]\]"#, []),
            (.tag, #"(?<!\S)#[A-Za-z][A-Za-z0-9_/-]*"#, []),
            (.link, #"\[[^\]\n]+\]\([^\)\n]+\)"#, []),
            (.math, #"\$\$[\s\S]*?\$\$|\$[^$\n]+\$"#, [])
        ]

        self.rules = specs.compactMap { kind, pattern, options in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return CompiledRule(kind: kind, regex: regex)
        }
    }

    private static let latexCommandRegex = try? NSRegularExpression(pattern: #"\\[A-Za-z@]+"#, options: [])
    private static let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s\)\]>]+"#, options: [])

    /// Returns character ranges (LaTeX commands like `\chevron`, math blocks, code blocks, wikilinks, URLs)
    /// that native spell/grammar checking should ignore.
    public func ignoredSpellCheckRanges(in text: String) -> [NSRange] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return [] }

        var ranges = tokenize(text).compactMap { token -> NSRange? in
            switch token.kind {
            case .math, .inlineCode, .fencedCodeBlock, .wikilink:
                return token.range
            default:
                return nil
            }
        }

        Self.latexCommandRegex?.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
            if let match { ranges.append(match.range) }
        }
        Self.urlRegex?.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
            if let match { ranges.append(match.range) }
        }
        return ranges
    }

    /// Scans fenced (` ``` ` and `~~~`, top-level or indented) and standalone indented (`4 spaces` / `\t`) code blocks.
    private func scanCodeBlockRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        let totalLength = ns.length
        guard totalLength > 0 else { return [] }

        var ranges: [NSRange] = []
        var fenceChar: Character?
        var fenceLength = 0
        var fenceStart = 0

        var indentedStart: Int?
        var indentedEnd = 0
        var prevWasBlankOrStart = true
        var inIndentedCode = false

        var offset = 0
        while offset < totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: offset, length: 0))
            var contentRange = lineRange
            while contentRange.length > 0 {
                let last = ns.character(at: contentRange.location + contentRange.length - 1)
                if last == 10 || last == 13 { contentRange.length -= 1 } else { break }
            }
            let line = ns.substring(with: contentRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let activeChar = fenceChar {
                let runLength = trimmed.prefix { $0 == activeChar }.count
                if runLength >= fenceLength && trimmed.dropFirst(runLength).allSatisfy(\.isWhitespace) {
                    ranges.append(NSRange(location: fenceStart, length: lineRange.upperBound - fenceStart))
                    fenceChar = nil
                    fenceLength = 0
                }
                prevWasBlankOrStart = false
                inIndentedCode = false
            } else if !trimmed.isEmpty,
                      let first = trimmed.first,
                      first == "`" || first == "~",
                      case let runLength = trimmed.prefix(while: { $0 == first }).count,
                      runLength >= 3,
                      first != "`" || !trimmed.dropFirst(runLength).contains("`") {
                if let start = indentedStart {
                    ranges.append(NSRange(location: start, length: indentedEnd - start))
                    indentedStart = nil
                }
                fenceChar = first
                fenceLength = runLength
                fenceStart = lineRange.location
                prevWasBlankOrStart = false
                inIndentedCode = false
            } else if trimmed.isEmpty {
                if inIndentedCode {
                    // Blank line continues indented code only if followed by more indented code; defer closing.
                }
                prevWasBlankOrStart = true
            } else if (line.hasPrefix("    ") || line.hasPrefix("\t")) && !Self.isListMarkerLine(trimmed) {
                if inIndentedCode || prevWasBlankOrStart {
                    if indentedStart == nil {
                        indentedStart = lineRange.location
                    }
                    indentedEnd = lineRange.upperBound
                    inIndentedCode = true
                }
                prevWasBlankOrStart = false
            } else {
                if let start = indentedStart {
                    ranges.append(NSRange(location: start, length: indentedEnd - start))
                    indentedStart = nil
                }
                inIndentedCode = false
                prevWasBlankOrStart = false
            }

            offset = lineRange.upperBound
        }

        if let start = indentedStart {
            ranges.append(NSRange(location: start, length: indentedEnd - start))
        }
        return ranges
    }

    private static func isListMarkerLine(_ trimmed: String) -> Bool {
        if let first = trimmed.first, (first == "-" || first == "*" || first == "+"),
           trimmed.dropFirst().first?.isWhitespace == true {
            return true
        }
        let digits = trimmed.prefix { $0.isNumber }
        if !digits.isEmpty {
            let rest = trimmed.dropFirst(digits.count)
            if let punct = rest.first, (punct == "." || punct == ")"),
               rest.dropFirst().first?.isWhitespace == true {
                return true
            }
        }
        return false
    }

    /// Pure-Swift tokenization for both `NSTextStorage` styling and unit tests.
    public func tokenize(_ text: String) -> [MarkdownToken] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return [] }

        let codeBlockRanges = scanCodeBlockRanges(in: text)
        var tokens = codeBlockRanges.map { MarkdownToken(kind: .fencedCodeBlock, range: $0) }

        for rule in rules {
            rule.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
                guard let match else { return }
                let range = match.range
                let insideCodeBlock = codeBlockRanges.contains { NSIntersectionRange($0, range).length > 0 }
                if !insideCodeBlock {
                    tokens.append(MarkdownToken(kind: rule.kind, range: range))
                }
            }
        }
        return tokens
    }

    @MainActor
    public func applyHighlighting(
        to textStorage: NSTextStorage,
        baseFont: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular),
        cursorLocation: Int? = nil,
        isDarkAppearance: Bool = true,
        roundedCodeBlocks: Bool = false
    ) {
        let text = textStorage.string
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 1.35

        let baseColor = NSColor.labelColor
        let mutedColor = NSColor.secondaryLabelColor
        let accentBlue = NSColor.systemBlue
        let sageGreen = NSColor(calibratedRed: 0.32, green: 0.58, blue: 0.44, alpha: 1.0)
        let warmAmber = NSColor(calibratedRed: 0.75, green: 0.52, blue: 0.24, alpha: 1.0)
        let codeBackground = roundedCodeBlocks
            ? NSColor(calibratedWhite: isDarkAppearance ? 1 : 0, alpha: 0.065)
            : NSColor.quaternaryLabelColor.withAlphaComponent(0.14)
        let inlineBackground: NSAttributedString.Key = roundedCodeBlocks ? .markdownInlineBackground : .backgroundColor
        let highlightBackground = NSColor.systemYellow.withAlphaComponent(0.30)

        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle
        ], range: fullRange)

        let monoFont = NSFont.monospacedSystemFont(ofSize: max(12, baseFont.pointSize - 0.5), weight: .regular)
        let hiddenSyntaxFont = NSFont.systemFont(ofSize: 1)
        let tokens = tokenize(text)

        for token in tokens {
            let cursorInside = cursorLocation.map { loc in
                loc >= token.range.location && loc <= token.range.upperBound
            } ?? true

            switch token.kind {
            case .heading1:
                textStorage.addAttributes([
                    .font: NSFont.systemFont(ofSize: baseFont.pointSize + 7, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ], range: token.range)
            case .heading2:
                textStorage.addAttributes([
                    .font: NSFont.systemFont(ofSize: baseFont.pointSize + 4, weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ], range: token.range)
            case .heading3OrMore:
                textStorage.addAttributes([
                    .font: NSFont.systemFont(ofSize: baseFont.pointSize + 1.5, weight: .semibold),
                    .foregroundColor: mutedColor
                ], range: token.range)
            case .bold:
                textStorage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .bold), range: token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                }
            case .italic:
                let italicDescriptor = baseFont.fontDescriptor.withSymbolicTraits(.italic)
                let italicFont = NSFont(descriptor: italicDescriptor, size: baseFont.pointSize) ?? baseFont
                textStorage.addAttribute(.font, value: italicFont, range: token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 1, font: hiddenSyntaxFont)
                }
            case .highlight:
                textStorage.addAttribute(.backgroundColor, value: highlightBackground, range: token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                }
            case .strikethrough:
                textStorage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: mutedColor
                ], range: token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                }
            case .inlineCode:
                textStorage.addAttributes([
                    .font: monoFont,
                    inlineBackground: codeBackground,
                    .foregroundColor: sageGreen
                ], range: token.range)
                // Keep opening and closing backtick runs visible (softly muted) so delimiters
                // never vanish or shift the line when moving away from inline code.
                let span = (text as NSString).substring(with: token.range)
                let markerLength = span.prefix { $0 == "`" }.count
                if markerLength > 0 && token.range.length > markerLength * 2 {
                    let mutedMarker = sageGreen.withAlphaComponent(0.55)
                    textStorage.addAttribute(.foregroundColor, value: mutedMarker,
                                             range: NSRange(location: token.range.location, length: markerLength))
                    textStorage.addAttribute(.foregroundColor, value: mutedMarker,
                                             range: NSRange(location: token.range.upperBound - markerLength, length: markerLength))
                }
            case .fencedCodeBlock:
                applyFencedCodeBlockHighlighting(
                    in: textStorage,
                    fullNSString: text as NSString,
                    range: token.range,
                    monoFont: monoFont,
                    isDarkAppearance: isDarkAppearance,
                    rounded: roundedCodeBlocks
                )
            case .blockquote:
                if roundedCodeBlocks {
                    textStorage.addAttributes([
                        .foregroundColor: baseColor,
                        .markdownBlockquote: token.range.location
                    ], range: token.range)
                } else {
                    textStorage.addAttributes([
                        .foregroundColor: baseColor,
                        .backgroundColor: Self.blockquoteBackground(isDarkAppearance: isDarkAppearance)
                    ], range: token.range)
                }
            case .callout:
                textStorage.addAttributes([
                    .foregroundColor: accentBlue,
                    .font: NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .semibold),
                    .backgroundColor: accentBlue.withAlphaComponent(0.08)
                ], range: token.range)
            case .listMarker, .checkbox, .horizontalRule:
                textStorage.addAttribute(.foregroundColor, value: warmAmber, range: token.range)
            case .tag:
                textStorage.addAttributes([
                    .foregroundColor: accentBlue,
                    .backgroundColor: accentBlue.withAlphaComponent(0.10)
                ], range: token.range)
            case .link, .wikilink:
                textStorage.addAttributes([
                    .foregroundColor: accentBlue,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: token.range)
                if token.kind == .wikilink && !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                }
            case .math:
                textStorage.addAttribute(.foregroundColor, value: Self.mathForeground(isDarkAppearance: isDarkAppearance), range: token.range)
                if roundedCodeBlocks,
                   (text as NSString).rangeOfCharacter(from: .newlines, options: [], range: token.range).location != NSNotFound {
                    textStorage.addAttribute(.markdownMathBlock, value: token.range.location, range: token.range)
                } else {
                    textStorage.addAttribute(inlineBackground, value: Self.mathBackground(isDarkAppearance: isDarkAppearance), range: token.range)
                }
            }
        }

        textStorage.endEditing()
    }

    @MainActor static func mathForeground(isDarkAppearance: Bool) -> NSColor {
        isDarkAppearance
            ? NSColor(srgbRed: 0.74, green: 0.67, blue: 0.86, alpha: 1.0)
            : .systemPurple
    }

    @MainActor static func mathBackground(isDarkAppearance: Bool) -> NSColor {
        isDarkAppearance
            ? NSColor(srgbRed: 0.74, green: 0.66, blue: 0.90, alpha: 0.055)
            : .systemPurple.withAlphaComponent(0.07)
    }

    @MainActor static func blockquoteBackground(isDarkAppearance: Bool) -> NSColor {
        isDarkAppearance
            ? NSColor(srgbRed: 0.31, green: 0.61, blue: 0.98, alpha: 0.17)
            : NSColor(srgbRed: 0.15, green: 0.39, blue: 0.92, alpha: 0.11)
    }

    @MainActor static func blockquoteAccentBar(isDarkAppearance: Bool) -> NSColor {
        isDarkAppearance
            ? NSColor(srgbRed: 0.31, green: 0.61, blue: 0.98, alpha: 1.0)
            : NSColor(srgbRed: 0.15, green: 0.39, blue: 0.92, alpha: 1.0)
    }

    @MainActor
    private func applyFencedCodeBlockHighlighting(
        in textStorage: NSTextStorage,
        fullNSString ns: NSString,
        range: NSRange,
        monoFont: NSFont,
        isDarkAppearance: Bool,
        rounded: Bool
    ) {
        let baseForeground = CodeSyntaxHighlighter.nsColor(for: nil, isDarkAppearance: isDarkAppearance)
        textStorage.addAttributes([
            .font: monoFont,
            .foregroundColor: baseForeground
        ], range: range)
        if rounded {
            textStorage.addAttribute(.markdownCodeBlock, value: range.location, range: range)
        } else {
            let background = CodeSyntaxHighlighter.codeBlockBackgroundNSColor(isDarkAppearance: isDarkAppearance)
            textStorage.addAttribute(.backgroundColor, value: background, range: range)
        }

        let rawBlock = ns.substring(with: range)
        let blockNS = rawBlock as NSString
        guard blockNS.length > 0 else { return }

        var language = ""
        var bodyStart = 0
        var bodyEnd = blockNS.length

        let firstLineRange = blockNS.lineRange(for: NSRange(location: 0, length: 0))
        let firstTrimmed = blockNS.substring(with: firstLineRange).trimmingCharacters(in: .whitespacesAndNewlines)
        let fenceChar = firstTrimmed.first
        let fenceLen = fenceChar.map { ch in firstTrimmed.prefix { $0 == ch }.count } ?? 0

        if let fenceChar, (fenceChar == "`" || fenceChar == "~"), fenceLen >= 3 {
            language = firstTrimmed.dropFirst(fenceLen).trimmingCharacters(in: .whitespaces)
            let mutedFence = CodeSyntaxHighlighter.nsColor(for: .comment, isDarkAppearance: isDarkAppearance)
            let openingDocRange = NSRange(location: range.location + firstLineRange.location, length: firstLineRange.length)
            textStorage.addAttribute(.foregroundColor, value: mutedFence, range: openingDocRange)
            bodyStart = NSMaxRange(firstLineRange)

            if bodyStart < blockNS.length {
                let lastCharIdx = max(bodyStart, blockNS.length - 1)
                let lastLineRange = blockNS.lineRange(for: NSRange(location: lastCharIdx, length: 0))
                if lastLineRange.location >= bodyStart {
                    let lastTrimmed = blockNS.substring(with: lastLineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                    let closeLen = lastTrimmed.prefix { $0 == fenceChar }.count
                    if closeLen >= fenceLen && lastTrimmed.dropFirst(closeLen).allSatisfy(\.isWhitespace) {
                        bodyEnd = lastLineRange.location
                        let closingDocRange = NSRange(location: range.location + lastLineRange.location, length: lastLineRange.length)
                        textStorage.addAttribute(.foregroundColor, value: mutedFence, range: closingDocRange)
                    }
                }
            }
        }

        let bodyLength = bodyEnd - bodyStart
        guard bodyLength > 0 else { return }
        let body = blockNS.substring(with: NSRange(location: bodyStart, length: bodyLength))
        let tokens = CodeSyntaxHighlighter.tokenize(body, language: language)
        guard !tokens.isEmpty else { return }

        let keywordFont = NSFont.monospacedSystemFont(ofSize: monoFont.pointSize, weight: .medium)
        let commentDescriptor = monoFont.fontDescriptor.withSymbolicTraits(.italic)
        let commentFont = NSFont(descriptor: commentDescriptor, size: monoFont.pointSize) ?? monoFont

        for codeToken in tokens {
            let docRange = NSRange(
                location: range.location + bodyStart + codeToken.range.location,
                length: codeToken.range.length
            )
            guard NSMaxRange(docRange) <= NSMaxRange(range) else { continue }
            let color = CodeSyntaxHighlighter.nsColor(for: codeToken.kind, isDarkAppearance: isDarkAppearance)
            textStorage.addAttribute(.foregroundColor, value: color, range: docRange)
            if codeToken.kind == .keyword {
                textStorage.addAttribute(.font, value: keywordFont, range: docRange)
            } else if codeToken.kind == .comment {
                textStorage.addAttribute(.font, value: commentFont, range: docRange)
            }
        }
    }

    @MainActor
    private func dimDelimiters(in textStorage: NSTextStorage, range: NSRange, markerLength: Int, font: NSFont) {
        guard range.length > markerLength * 2 else { return }
        let leading = NSRange(location: range.location, length: markerLength)
        let trailing = NSRange(location: range.upperBound - markerLength, length: markerLength)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.clear
        ]
        textStorage.addAttributes(attrs, range: leading)
        textStorage.addAttributes(attrs, range: trailing)
    }
}
