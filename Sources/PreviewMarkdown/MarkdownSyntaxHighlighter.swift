import AppKit
import Foundation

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
            (.fencedCodeBlock, #"^```[\s\S]*?(?:^```[^\n]*|\z)"#, [.anchorsMatchLines]),
            (.heading1, #"^#\s+.*$"#, [.anchorsMatchLines]),
            (.heading2, #"^##\s+.*$"#, [.anchorsMatchLines]),
            (.heading3OrMore, #"^#{3,6}\s+.*$"#, [.anchorsMatchLines]),
            (.horizontalRule, #"^([-*_]){3,}\s*$"#, [.anchorsMatchLines]),
            (.blockquote, #"^>\s?.*$"#, [.anchorsMatchLines]),
            (.callout, #"^>\s?\[![A-Za-z]+\].*$"#, [.anchorsMatchLines]),
            (.checkbox, #"^\s*[-*]\s+\[[ xX]\]"#, [.anchorsMatchLines]),
            (.listMarker, #"^\s*(?:[-*]|\d+\.)\s+"#, [.anchorsMatchLines]),
            (.inlineCode, #"`[^`\n]+`"#, []),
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

    /// Pure-Swift tokenization for both `NSTextStorage` styling and unit tests.
    public func tokenize(_ text: String) -> [MarkdownToken] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return [] }

        var tokens: [MarkdownToken] = []
        var fencedRanges: [NSRange] = []

        for rule in rules {
            rule.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
                guard let match else { return }
                let range = match.range
                if rule.kind == .fencedCodeBlock {
                    fencedRanges.append(range)
                    tokens.append(MarkdownToken(kind: rule.kind, range: range))
                } else {
                    let insideCodeBlock = fencedRanges.contains { NSIntersectionRange($0, range).length > 0 }
                    if !insideCodeBlock {
                        tokens.append(MarkdownToken(kind: rule.kind, range: range))
                    }
                }
            }
        }
        return tokens
    }

    @MainActor
    public func applyHighlighting(
        to textStorage: NSTextStorage,
        baseFont: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular),
        cursorLocation: Int? = nil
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
        let codeBackground = NSColor.quaternaryLabelColor.withAlphaComponent(0.14)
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
                    .backgroundColor: codeBackground,
                    .foregroundColor: sageGreen
                ], range: token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 1, font: hiddenSyntaxFont)
                }
            case .fencedCodeBlock:
                textStorage.addAttributes([
                    .font: monoFont,
                    .backgroundColor: codeBackground,
                    .foregroundColor: sageGreen
                ], range: token.range)
            case .blockquote:
                textStorage.addAttributes([
                    .foregroundColor: mutedColor
                ], range: token.range)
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
                textStorage.addAttributes([
                    .foregroundColor: NSColor.systemPurple,
                    .backgroundColor: NSColor.systemPurple.withAlphaComponent(0.07)
                ], range: token.range)
            }
        }

        textStorage.endEditing()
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
