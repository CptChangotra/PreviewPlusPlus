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
            (.fencedCodeBlock, #"^```[\s\S]*?^```"#, [.anchorsMatchLines]),
            (.heading1, #"^#\s+.*$"#, [.anchorsMatchLines]),
            (.heading2, #"^##\s+.*$"#, [.anchorsMatchLines]),
            (.heading3OrMore, #"^#{3,6}\s+.*$"#, [.anchorsMatchLines]),
            (.horizontalRule, #"^([-*_]){3,}\s*$"#, [.anchorsMatchLines]),
            (.blockquote, #"^>\s?.*$"#, [.anchorsMatchLines]),
            (.checkbox, #"^\s*[-*]\s+\[[ xX]\]"#, [.anchorsMatchLines]),
            (.listMarker, #"^\s*(?:[-*]|\d+\.)\s+"#, [.anchorsMatchLines]),
            (.inlineCode, #"`[^`\n]+`"#, []),
            (.bold, #"\*\*[^*\n]+\*\*|__[^_\n]+__"#, []),
            (.italic, #"(?<!\*)\*(?!\*)[^*\n]+(?<!\*)\*(?!\*)"#, []),
            (.strikethrough, #"~~[^~\n]+~~"#, []),
            (.wikilink, #"\[\[[^\]\n]+\]\]"#, []),
            (.link, #"\[[^\]\n]+\]\([^\)\n]+\)"#, []),
            (.math, #"\$\$[\s\S]*?\$\$|\$[^$\n]+\$"#, [])
        ]

        self.rules = specs.compactMap { kind, pattern, options in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return CompiledRule(kind: kind, regex: regex)
        }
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
    public func applyHighlighting(to textStorage: NSTextStorage, baseFont: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular)) {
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

        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle
        ], range: fullRange)

        let monoFont = NSFont.monospacedSystemFont(ofSize: max(12, baseFont.pointSize - 0.5), weight: .regular)
        let tokens = tokenize(text)

        for token in tokens {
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
            case .italic:
                let italicDescriptor = baseFont.fontDescriptor.withSymbolicTraits(.italic)
                let italicFont = NSFont(descriptor: italicDescriptor, size: baseFont.pointSize) ?? baseFont
                textStorage.addAttribute(.font, value: italicFont, range: token.range)
            case .strikethrough:
                textStorage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: mutedColor
                ], range: token.range)
            case .inlineCode, .fencedCodeBlock:
                textStorage.addAttributes([
                    .font: monoFont,
                    .backgroundColor: codeBackground,
                    .foregroundColor: sageGreen
                ], range: token.range)
            case .blockquote:
                textStorage.addAttributes([
                    .foregroundColor: mutedColor
                ], range: token.range)
            case .listMarker, .checkbox, .horizontalRule:
                textStorage.addAttribute(.foregroundColor, value: warmAmber, range: token.range)
            case .link, .wikilink:
                textStorage.addAttributes([
                    .foregroundColor: accentBlue,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: token.range)
            case .math:
                textStorage.addAttribute(.foregroundColor, value: NSColor.systemPurple, range: token.range)
            }
        }

        textStorage.endEditing()
    }
}
