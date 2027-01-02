import AppKit
import Foundation
import PreviewCore

extension NSAttributedString.Key {
    static let markdownCodeBlock = Self("PreviewPlusPlus.MarkdownCodeBlock")
    static let markdownCodeLanguage = Self("PreviewPlusPlus.MarkdownCodeLanguage")
    static let markdownMathBlock = Self("PreviewPlusPlus.MarkdownMathBlock")
    static let markdownBlockquote = Self("PreviewPlusPlus.MarkdownBlockquote")
    static let markdownInlineBackground = Self("PreviewPlusPlus.MarkdownInlineBackground")
    static let markdownHorizontalRule = Self("PreviewPlusPlus.MarkdownHorizontalRule")
}

/// Spacing shared by every filled block in the editor. The fill is inset by `margin`
/// from the block's line fragments, leaving `padding` between its edge and the text.
enum MarkdownBlockMetrics {
    static let margin: CGFloat = 8
    static let padding: CGFloat = 14
    static let inset: CGFloat = 18
    static let quoteIndent: CGFloat = 20
    static func quoteInset(_ indent: String, size: CGFloat) -> CGFloat {
        CGFloat(indent.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2) * size * 1.5
    }
    static let chipPadding: CGFloat = 3
    /// Padding inside a chip's trailing edge plus the gap after it.
    static let chipGap: CGFloat = 5

    static func fence(_ height: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = height + margin
        style.maximumLineHeight = height + margin
        return style
    }

    @MainActor
    static func pad(_ storage: NSTextStorage, range: NSRange, lineHeight: CGFloat, collapsedFences: Bool) {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.firstLineHeadIndent = inset
        style.headIndent = inset
        style.tailIndent = -inset
        storage.addAttribute(.paragraphStyle, value: style, range: range)
        guard !collapsedFences else { return }
        let ns = storage.string as NSString
        let first = NSIntersectionRange(ns.lineRange(for: NSRange(location: range.location, length: 0)), range)
        let last = NSIntersectionRange(ns.lineRange(for: NSRange(location: max(range.location, range.upperBound - 1), length: 0)), range)
        let top = style.mutableCopy() as! NSMutableParagraphStyle
        top.paragraphSpacingBefore = margin + padding
        if NSEqualRanges(first, last) { top.paragraphSpacing = margin + padding }
        storage.addAttribute(.paragraphStyle, value: top, range: first)
        guard !NSEqualRanges(first, last) else { return }
        let bottom = style.mutableCopy() as! NSMutableParagraphStyle
        bottom.paragraphSpacing = margin + padding
        storage.addAttribute(.paragraphStyle, value: bottom, range: last)
    }
}

/// Controls how `MarkdownSyntaxHighlighter` renders syntax markers and styling.
public enum MarkdownEditorHighlightMode: String, Sendable, Equatable {
    /// Editor-only live preview: hides Markdown syntax markers when the cursor is outside
    /// each element and reveals them when the cursor enters or overlaps it.
    case livePreview
    /// Split-pane raw source mode: keeps all Markdown syntax visible in monospace with
    /// VS Code-inspired syntax coloring.
    case rawSource
}

public enum MarkdownTokenKind: String, Sendable {
    case heading1
    case heading2
    case heading3OrMore
    case boldItalic
    case bold
    case italic
    case strikethrough
    case inlineCode
    case fencedCodeBlock
    case blockquote
    case listMarker
    case checkbox
    case link
    case image
    case wikilink
    case highlight
    case tag
    case callout
    case horizontalRule
    case math
    case footnote
    case htmlTag
    case htmlComment
    /// `%%text%%`, which only the writer sees.
    case comment
    /// `^id` at the end of a block, which links can lead to.
    case blockID
    case escape
    /// A heading with a line of `===` or `---` below it.
    case underlinedHeading
    /// `[text][name]` or `[name]`, whose address is in a definition.
    case referenceLink
    /// `[name]: address`
    case definition
    /// Text between two tags, such as `<sub>2</sub>`.
    case htmlElement
    /// `<https://…>`, or a web address in the text.
    case address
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
        let isLineLevel: Bool
    }

    private let rules: [CompiledRule]
    private let inlineCodeRegex: NSRegularExpression?

    public init() {
        let specs: [(MarkdownTokenKind, String, NSRegularExpression.Options, Bool)] = [
            (.heading1, #"#(?<=^ {0,3}#)[ \t]+.*$"#, [.anchorsMatchLines], true),
            (.heading2, #"##(?<=^ {0,3}##)[ \t]+.*$"#, [.anchorsMatchLines], true),
            (.heading3OrMore, #"#{3,6}(?<=^ {0,3}#{3,6})[ \t]+.*$"#, [.anchorsMatchLines], true),
            (.horizontalRule, #"^\#(MarkdownInlinePattern.rule)"#, [.anchorsMatchLines], true),
            (.blockquote, #">(?<=^[ \t]{0,16}>)[ \t]?.*$"#, [.anchorsMatchLines], true),
            (.callout, #">(?<=^[ \t]{0,16}>)[ \t]*\#(MarkdownInlinePattern.calloutType).*$"#, [.anchorsMatchLines], true),
            (.checkbox, #"^[ \t]*(?:[-*+]|\d+[.)])[ \t]+(\[[ xX]\]|\[\](?=[ \t]))"#, [.anchorsMatchLines], true),
            (.listMarker, #"^(?!\#(MarkdownInlinePattern.rule))[ \t]*(?:[-*+]|\d+[.)])[ \t]+"#, [.anchorsMatchLines], true),
            (.highlight, MarkdownInlinePattern.highlight, [], false),
            (.image, #"!\[[^\]\n]*\]\#(MarkdownInlinePattern.destination)|!\[\[[^\]\n]+\]\]"#, [], false),
            (.wikilink, #"(?<!\!)\[\[[^\]\n]+\]\]"#, [], false),
            (.tag, WorkspaceLinkParser.tagPattern, [], false),
            // The label may hold a picture or brackets in pairs. A lone `[[` in code before it is not part of it.
            (.link, #"(?<!\!)\[(?:!\[[^\[\]\n]*\]\#(MarkdownInlinePattern.destination)|[^\[\]\n]|\#(MarkdownInlinePattern.softBreak)|\[[^\[\]\n]*\])+\]\#(MarkdownInlinePattern.destination)"#, [], false),
            (.footnote, #"\[\^[^\]\n]+\]|\^\[[^\[\]\n]+\]"#, [], false),
            (.math, #"\#(MarkdownInlinePattern.escape)|\$\$[\s\S]*?\$\$|\#(MarkdownInlinePattern.math)"#, [], false),
            (.htmlTag, #"</?[A-Za-z][A-Za-z0-9:-]*(?:\s+[^>\n]*|/)?>"#, [], false),
            (.htmlComment, #"<!--[\s\S]*?-->"#, [], false),
            (.comment, #"%%[\s\S]*?%%"#, [], false),
            (.blockID, MarkdownExcerpt.blockIDPattern, [.anchorsMatchLines], false)
        ]

        self.inlineCodeRegex = try? NSRegularExpression(pattern: #"\#(MarkdownInlinePattern.escape)|(?<!`)(`+)(?!`)((?:.|\#(MarkdownInlinePattern.softBreak))+?)(?<!`)\1(?!`)"#, options: [])
        self.rules = specs.compactMap { kind, pattern, options, isLineLevel in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
            return CompiledRule(kind: kind, regex: regex, isLineLevel: isLineLevel)
        }
    }

    private static let latexCommandRegex = try? NSRegularExpression(pattern: #"\\[A-Za-z@]+"#, options: [])
    private static let escapeRegex = try? NSRegularExpression(pattern: MarkdownInlinePattern.escape)
    /// At the end of a line it breaks the line there.
    private static let lineBreakRegex = try? NSRegularExpression(
        pattern: #"(?<!\\)(?:\\\\)*(\\)$(?=\r?\n[ \t]*\S)"#, options: .anchorsMatchLines)
    private static let identifiers = try? NSRegularExpression(
        pattern: #"[\p{L}\p{N}_]+(?:[./_-][\p{L}\p{N}_]+)+|[\p{L}]*\d[\p{L}\p{N}]*|\p{L}*\p{Ll}\p{Lu}\p{L}*"#
    )
    private static let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s\)\]>]+"#, options: [])

    /// Returns character ranges (LaTeX commands like `\chevron`, math blocks, code blocks, wikilinks, URLs)
    /// that native spell/grammar checking should ignore.
    public func ignoredSpellCheckRanges(in text: String) -> [NSRange] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return [] }

        var ranges = tokenize(text).compactMap { token -> NSRange? in
            switch token.kind {
            case .link:
                let link = (text as NSString).substring(with: token.range) as NSString
                let split = link.range(of: "](")
                guard split.location != NSNotFound else { return token.range }
                return NSRange(location: token.range.location + split.upperBound, length: link.length - split.upperBound)
            case .math, .inlineCode, .fencedCodeBlock, .wikilink, .blockID:
                return token.range
            default:
                return nil
            }
        }

        if let yaml = MarkdownFrontMatter.range(in: text) { ranges.append(yaml) }
        Self.identifiers?.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            if let match { ranges.append(match.range) }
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
    public func tokenize(_ text: String) -> [MarkdownToken] { tokenize(text, codeBlocks: scanCodeBlockRanges(in: text)) }

    func tokenize(_ text: String, codeBlocks codeBlockRanges: [NSRange]) -> [MarkdownToken] {
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return [] }

        var tokens = codeBlockRanges.map { MarkdownToken(kind: .fencedCodeBlock, range: $0) }

        var inlineCodeRanges: [NSRange] = []
        // The code and math patterns also match an escaped character, only to step over it: `\$` opens nothing.
        let source = text as NSString
        func isEscape(_ range: NSRange) -> Bool { source.character(at: range.location) == 92 }
        inlineCodeRegex?.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
            guard let match, !isEscape(match.range) else { return }
            let range = match.range
            if !codeBlockRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                inlineCodeRanges.append(range)
            }
        }

        var protectedInlineRanges = inlineCodeRanges
        var deferredInlineTokens: [MarkdownToken] = []

        for rule in rules {
            rule.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
                guard let match else { return }
                let range = match.range
                if codeBlockRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                    return
                }
                let isProtecting = [.math, .htmlComment, .comment].contains(rule.kind)
                if !rule.isLineLevel && !isProtecting {
                    if isBlockedByProtectedRange(range, protectedRanges: protectedInlineRanges) {
                        return
                    }
                }
                if rule.kind == .math && isEscape(range) { return }
                // `%` in a formula begins a comment of its own.
                if rule.kind == .comment, protectedInlineRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return }
                if isProtecting {
                    if inlineCodeRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                        return
                    }
                    protectedInlineRanges.append(range)
                    deferredInlineTokens.append(MarkdownToken(kind: rule.kind, range: range))
                } else {
                    tokens.append(MarkdownToken(kind: rule.kind, range: range))
                }
            }
        }

        func isPlain(_ range: NSRange) -> Bool {
            !isBlockedByProtectedRange(range, protectedRanges: protectedInlineRanges)
                && !codeBlockRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }
        let structure = MarkdownStructure.parse(text)
        let properties = MarkdownFrontMatter.range(in: text)?.upperBound ?? 0
        for heading in structure.underlinedHeadings where heading.location >= properties
            && !codeBlockRanges.contains(where: { NSIntersectionRange($0, heading).length > 0 }) {
            tokens.removeAll { [.horizontalRule, .listMarker].contains($0.kind) && NSLocationInRange($0.range.location, heading) }
            // Inline styles build on the font of the heading, so it comes before them.
            tokens.insert(MarkdownToken(kind: .underlinedHeading, range: heading), at: 0)
        }
        if text.contains("]:") {
            let references = MarkdownReferences(text)
            tokens += references.definitions.filter(isPlain).map { MarkdownToken(kind: .definition, range: $0) }
            tokens += references.links.map(\.range).filter(isPlain).map { MarkdownToken(kind: .referenceLink, range: $0) }
        }
        let tags = tokens.filter { $0.kind == .htmlTag }.map(\.range)
        tokens += MarkdownInlineHTML.elements(tags, in: source).map { MarkdownToken(kind: .htmlElement, range: $0) }

        if text.contains("://") || text.contains("<mailto:") {
            let taken = tokens.filter { [.link, .image, .wikilink, .referenceLink, .definition, .htmlTag].contains($0.kind) }.map(\.range)
            tokens += MarkdownAddress.ranges(in: source).filter { range in isPlain(range) && !taken.contains { NSIntersectionRange($0, range).length > 0 } }
                .map { MarkdownToken(kind: .address, range: $0) }
        }

        for token in structure.emphasis
            where !isBlockedByProtectedRange(token.range, protectedRanges: protectedInlineRanges)
                && !codeBlockRanges.contains(where: { NSIntersectionRange($0, token.range).length > 0 }) {
            tokens.append(token)
        }
        // A backslash that keeps a character literal, as in `A\*`.
        Self.escapeRegex?.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            guard let range = match?.range,
                  !isBlockedByProtectedRange(range, protectedRanges: protectedInlineRanges),
                  !codeBlockRanges.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { return }
            tokens.append(MarkdownToken(kind: .escape, range: range))
        }
        Self.lineBreakRegex?.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            guard let range = match?.range(at: 1), isPlain(range) else { return }
            tokens.append(MarkdownToken(kind: .escape, range: range))
        }
        tokens.append(contentsOf: deferredInlineTokens)
        tokens.append(contentsOf: inlineCodeRanges.map { MarkdownToken(kind: .inlineCode, range: $0) })
        return tokens
    }

    private func isBlockedByProtectedRange(_ range: NSRange, protectedRanges: [NSRange]) -> Bool {
        for protected in protectedRanges {
            guard NSIntersectionRange(protected, range).length > 0 else { continue }
            let rangeWrapsProtected = range.location < protected.location && range.upperBound > protected.upperBound
            if !rangeWrapsProtected {
                return true
            }
        }
        return false
    }

    @MainActor
    public func applyHighlighting(
        to textStorage: NSTextStorage,
        baseFont: NSFont = .monospacedSystemFont(ofSize: 14, weight: .regular),
        cursorLocation: Int? = nil,
        selectedRange: NSRange? = nil,
        otherSelections: [NSRange] = [],
        isDarkAppearance: Bool = true,
        roundedCodeBlocks: Bool = false,
        mode: MarkdownEditorHighlightMode = .livePreview,
        parsedTokens: [MarkdownToken]? = nil
    ) {
        let text = textStorage.string
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        guard fullRange.length > 0 else { return }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = baseFont.pointSize * 1.5

        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.87),
            .paragraphStyle: paragraphStyle
        ], range: fullRange)

        let tokens = parsedTokens ?? tokenize(text)
        switch mode {
        case .livePreview:
            applyLivePreviewHighlighting(
                tokens: tokens,
                to: textStorage,
                text: text,
                baseFont: baseFont,
                cursorLocation: cursorLocation,
                selectedRange: selectedRange,
                otherSelections: otherSelections,
                isDarkAppearance: isDarkAppearance,
                roundedCodeBlocks: roundedCodeBlocks
            )
        case .rawSource:
            applyRawSourceHighlighting(
                tokens: tokens,
                to: textStorage,
                text: text,
                baseFont: baseFont,
                isDarkAppearance: isDarkAppearance,
                roundedCodeBlocks: roundedCodeBlocks
            )
        }

        textStorage.endEditing()
    }

    private func isCursorInside(tokenRange: NSRange, cursorLocation: Int?, selectedRange: NSRange?) -> Bool {
        if let sel = selectedRange, sel.location != NSNotFound {
            return sel.location <= tokenRange.upperBound && sel.upperBound >= tokenRange.location
        }
        guard let loc = cursorLocation else { return true }
        return loc >= tokenRange.location && loc <= tokenRange.upperBound
    }

    @MainActor
    private func applyLivePreviewHighlighting(
        tokens: [MarkdownToken],
        to textStorage: NSTextStorage,
        text: String,
        baseFont: NSFont,
        cursorLocation: Int?,
        selectedRange: NSRange?,
        otherSelections: [NSRange],
        isDarkAppearance: Bool,
        roundedCodeBlocks: Bool
    ) {
        let ns = text as NSString
        let baseColor = NSColor.labelColor
        let mutedColor = NSColor.secondaryLabelColor
        let linkColor = MarkdownPalette.link
        let softUnderline = linkColor.withAlphaComponent(0.4)
        let codeColor = NSColor.labelColor
        let markerColor = NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.8 : 0.5)
        let commentColor = CodeSyntaxHighlighter.markdownColor(for: .comment)
        let codeBackground = roundedCodeBlocks
            ? NSColor(calibratedWhite: isDarkAppearance ? 1 : 0, alpha: 0.08)
            : NSColor.quaternaryLabelColor.withAlphaComponent(0.14)
        let inlineBackground: NSAttributedString.Key = roundedCodeBlocks ? .markdownInlineBackground : .backgroundColor
        let highlightBackground = linkColor.withAlphaComponent(0.22)

        let monoFont = NSFont.monospacedSystemFont(ofSize: baseFont.pointSize * 0.875, weight: .regular)
        let boldFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
        let italicDescriptor = baseFont.fontDescriptor.withSymbolicTraits(.italic)
        let italicFont = NSFont(descriptor: italicDescriptor, size: baseFont.pointSize) ?? baseFont
        let boldItalicDescriptor = boldFont.fontDescriptor.withSymbolicTraits(.italic)
        let boldItalicFont = NSFont(descriptor: boldItalicDescriptor, size: baseFont.pointSize) ?? boldFont
        let hiddenSyntaxFont = NSFont.systemFont(ofSize: 1)

        let collapsedLineStyle = NSMutableParagraphStyle()
        collapsedLineStyle.minimumLineHeight = 0
        collapsedLineStyle.maximumLineHeight = 1
        collapsedLineStyle.lineHeightMultiple = 1.0
        collapsedLineStyle.lineSpacing = 0
        collapsedLineStyle.paragraphSpacing = 0
        collapsedLineStyle.paragraphSpacingBefore = 0

        /// Bold in a heading keeps the size of the heading, and bold around italic stays bold.
        func emphasize(_ traits: NSFontDescriptor.SymbolicTraits, _ plain: NSFont, _ range: NSRange) {
            textStorage.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? NSFont, font != baseFont else { return textStorage.addAttribute(.font, value: plain, range: run) }
                guard font.pointSize > 1 else { return }
                let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
                textStorage.addAttribute(.font, value: NSFont(descriptor: descriptor, size: font.pointSize) ?? plain, range: run)
            }
        }

        // Consecutive `>` lines share one uninterrupted bar.
        var quoteStart = 0
        var quoteEnd = -2
        for token in tokens {
            let cursorInside = isCursorInside(tokenRange: token.range, cursorLocation: cursorLocation, selectedRange: selectedRange)
                || otherSelections.contains { isCursorInside(tokenRange: token.range, cursorLocation: nil, selectedRange: $0) }

            switch token.kind {
            case .heading1, .heading2, .heading3OrMore:
                let level = min(6, max(1, ns.substring(with: token.range).prefix { $0 == "#" }.count))
                let size = baseFont.pointSize * MarkdownStyle.headingScale[level - 1]
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = size * 1.25
                let followsBlank = token.range.location >= 2 && ns.character(at: token.range.location - 2) == 10
                paragraph.paragraphSpacingBefore = token.range.location == 0 ? 0 : max(0, size * 1.4 - (followsBlank ? baseFont.pointSize * 1.5 : 0))
                paragraph.paragraphSpacing = token.range.upperBound + 1 < ns.length && ns.character(at: token.range.upperBound + 1) == 10 ? 0 : size * 0.5
                textStorage.addAttributes([
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .foregroundColor: level == 6 ? mutedColor : baseColor,
                    .paragraphStyle: paragraph
                ], range: token.range)
                let start = ns.lineRange(for: token.range).location
                if start < token.range.location {
                    collapseRange(in: textStorage, range: NSRange(location: start, length: token.range.location - start), font: hiddenSyntaxFont)
                    textStorage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: 1))
                }
                styleHeadingPrefix(in: textStorage, ns: ns, range: token.range, cursorInside: cursorInside,
                                   hiddenFont: hiddenSyntaxFont, mutedColor: markerColor)
                // `## Title ##`
                let closing = ns.range(of: #"(?<=\S)[ \t]+#+[ \t]*$"#, options: .regularExpression, range: token.range)
                if closing.location != NSNotFound {
                    if cursorInside { textStorage.addAttribute(.foregroundColor, value: markerColor, range: closing) }
                    else { collapseRange(in: textStorage, range: closing, font: hiddenSyntaxFont) }
                }
            case .underlinedHeading:
                var underline = ns.lineRange(for: NSRange(location: token.range.upperBound - 1, length: 0))
                underline.length = token.range.upperBound - underline.location
                let text = NSRange(location: token.range.location, length: underline.location - token.range.location)
                // A single `-` below a line is mostly a list that is being typed.
                if cursorInside, underline.length < 2 { continue }
                let size = baseFont.pointSize * MarkdownStyle.headingScale[ns.character(at: underline.location) == 61 ? 0 : 1]
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = size * 1.25
                textStorage.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .bold), .paragraphStyle: paragraph], range: text)
                if cursorInside {
                    textStorage.addAttribute(.foregroundColor, value: markerColor, range: underline)
                } else {
                    collapseRange(in: textStorage, range: underline, font: hiddenSyntaxFont)
                    textStorage.addAttribute(.paragraphStyle, value: collapsedLineStyle, range: ns.lineRange(for: underline))
                }
            case .boldItalic:
                emphasize(.init([.bold, .italic]), boldItalicFont, token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 3, font: hiddenSyntaxFont)
                } else {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: 3, color: mutedColor)
                }
            case .bold:
                emphasize(.bold, boldFont, token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                } else {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: 2, color: mutedColor)
                }
            case .italic:
                emphasize(.italic, italicFont, token.range)
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 1, font: hiddenSyntaxFont)
                } else {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: 1, color: mutedColor)
                }
            case .highlight:
                textStorage.addAttribute(inlineBackground, value: highlightBackground, range: token.range)
                if roundedCodeBlocks { spaceChip(in: textStorage, ns: ns, range: token.range) }
                if !cursorInside {
                    dimDelimiters(in: textStorage, range: token.range, markerLength: 2, font: hiddenSyntaxFont)
                } else {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: 2, color: mutedColor)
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
                let span = ns.substring(with: token.range)
                let markerLength = span.prefix { $0 == "`" }.count
                let sampleLoc = min(token.range.location + markerLength, max(0, token.range.upperBound - 1))
                let outerFont = textStorage.attribute(.font, at: sampleLoc, effectiveRange: nil) as? NSFont
                let outerTraits = outerFont?.fontDescriptor.symbolicTraits ?? []
                // Code in a heading grows with it.
                let outerSize = outerFont.map(\.pointSize) ?? baseFont.pointSize
                let monoFont = outerSize > baseFont.pointSize ? NSFont.monospacedSystemFont(ofSize: outerSize * 0.875, weight: .regular) : monoFont
                let codeFont: NSFont
                if outerTraits.contains(.bold) && outerTraits.contains(.italic) {
                    let boldMono = NSFont.monospacedSystemFont(ofSize: monoFont.pointSize, weight: .bold)
                    codeFont = NSFont(descriptor: boldMono.fontDescriptor.withSymbolicTraits(.italic), size: monoFont.pointSize) ?? boldMono
                } else if outerTraits.contains(.bold) {
                    codeFont = NSFont.monospacedSystemFont(ofSize: monoFont.pointSize, weight: .bold)
                } else if outerTraits.contains(.italic) {
                    codeFont = NSFont(descriptor: monoFont.fontDescriptor.withSymbolicTraits(.italic), size: monoFont.pointSize) ?? monoFont
                } else {
                    codeFont = monoFont
                }
                textStorage.addAttributes([
                    .font: codeFont,
                    inlineBackground: codeBackground,
                    .foregroundColor: codeColor
                ], range: token.range)
                if roundedCodeBlocks { spaceChip(in: textStorage, ns: ns, range: token.range) }
                if markerLength > 0 && token.range.length > markerLength * 2 {
                    if !cursorInside {
                        dimDelimiters(in: textStorage, range: token.range, markerLength: markerLength, font: hiddenSyntaxFont)
                    } else {
                        tintDelimiters(in: textStorage, range: token.range, markerLength: markerLength,
                                       color: codeColor.withAlphaComponent(0.55))
                    }
                }
            case .fencedCodeBlock:
                let block = ns.substring(with: token.range)
                let lines = block.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                let opening = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
                let fenced = opening.hasPrefix("```") || opening.hasPrefix("~~~")
                let body = lines.dropLast(block.last?.isNewline == true ? 1 : 0)
                    .dropFirst(fenced ? 1 : 0).dropLast(fenced ? 1 : 0)
                let tooLong = body.count > 2000
                let empty = fenced && body.allSatisfy { $0.allSatisfy(\.isWhitespace) }
                if tooLong || empty {
                    textStorage.addAttribute(.font, value: monoFont, range: token.range)
                    if tooLong { textStorage.addAttribute(.toolTip, value: "Too large to render", range: token.range) }
                    continue
                }
                applyFencedCodeBlockHighlighting(
                    in: textStorage,
                    fullNSString: ns,
                    range: token.range,
                    monoFont: monoFont,
                    isDarkAppearance: isDarkAppearance,
                    rounded: roundedCodeBlocks,
                    collapseFences: !cursorInside,
                    hiddenFont: hiddenSyntaxFont,
                    collapsedLineStyle: collapsedLineStyle,
                    rawSourceStyle: false
                )
            case .blockquote:
                let line = ns.lineRange(for: token.range)
                let indent = NSRange(location: line.location, length: token.range.location - line.location)
                if line.location != quoteEnd + 1 { quoteStart = token.range.location }
                let lineStart = line.location == quoteEnd + 1 ? quoteEnd : token.range.location
                quoteEnd = token.range.upperBound
                let paragraph = NSMutableParagraphStyle()
                paragraph.minimumLineHeight = baseFont.pointSize * 1.5
                // A quote in a list starts where the text of the item does.
                let inset = MarkdownBlockMetrics.quoteInset(ns.substring(with: indent), size: baseFont.pointSize)
                if indent.length > 0 { collapseRange(in: textStorage, range: indent, font: hiddenSyntaxFont) }
                paragraph.headIndent = inset + MarkdownBlockMetrics.quoteIndent
                // The revealed marker hangs in the indent, so the text itself never shifts.
                let marker = ns.substring(with: leadingBlockquotePrefixRange(ns: ns, in: token.range) ?? NSRange())
                let hanging = cursorInside ? (marker as NSString).size(withAttributes: [.font: baseFont]).width : 0
                paragraph.firstLineHeadIndent = max(0, paragraph.headIndent - hanging)
                textStorage.addAttribute(.paragraphStyle, value: paragraph, range: line)
                textStorage.addAttribute(.foregroundColor, value: baseColor, range: token.range)
                textStorage.addAttribute(.markdownBlockquote, value: quoteStart,
                                         range: NSRange(location: lineStart, length: token.range.upperBound - lineStart))
                styleBlockquotePrefix(in: textStorage, ns: ns, range: token.range, cursorInside: cursorInside,
                                      hiddenFont: hiddenSyntaxFont, mutedColor: markerColor)
            case .callout:
                // The rendered box carries the color. Its source reads as ordinary quoted text.
                textStorage.addAttribute(.font, value: boldFont, range: token.range)
                styleCalloutSyntax(in: textStorage, ns: ns, range: token.range, cursorInside: cursorInside,
                                   hiddenFont: hiddenSyntaxFont, mutedColor: markerColor)
            case .horizontalRule:
                if !cursorInside && roundedCodeBlocks {
                    textStorage.addAttributes([
                        .font: hiddenSyntaxFont,
                        .foregroundColor: NSColor.clear,
                        .markdownHorizontalRule: token.range.location
                    ], range: token.range)
                } else {
                    textStorage.addAttribute(.foregroundColor, value: markerColor, range: token.range)
                }
            case .listMarker, .checkbox:
                let line = ns.lineRange(for: token.range)
                if let item = MarkdownList(ns.substring(with: line)) {
                    item.style(in: textStorage, line: line, font: baseFont, color: markerColor)
                }
            case .tag:
                textStorage.addAttributes([
                    .foregroundColor: linkColor,
                    inlineBackground: linkColor.withAlphaComponent(0.12)
                ], range: token.range)
                if roundedCodeBlocks { spaceChip(in: textStorage, ns: ns, range: token.range) }
            case .link:
                textStorage.addAttributes([
                    .foregroundColor: linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: softUnderline
                ], range: token.range)
                if !cursorInside {
                    collapseLinkDelimiters(in: textStorage, ns: ns, range: token.range, font: hiddenSyntaxFont)
                }
            case .referenceLink:
                textStorage.addAttributes([
                    .foregroundColor: linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: softUnderline
                ], range: token.range)
                if !cursorInside {
                    let label = ns.range(of: "]", range: token.range).location
                    collapseRange(in: textStorage, range: NSRange(location: token.range.location, length: 1), font: hiddenSyntaxFont)
                    collapseRange(in: textStorage, range: NSRange(location: label, length: token.range.upperBound - label), font: hiddenSyntaxFont)
                }
            case .htmlElement:
                guard let element = MarkdownInlineHTML(ns.substring(with: token.range)) else { continue }
                let content = NSRange(location: token.range.location + element.opening, length: token.range.length - element.opening - element.closing)
                if content.length == 0 {
                    if !cursorInside { collapseRange(in: textStorage, range: token.range, font: hiddenSyntaxFont) }
                    continue
                }
                let size = (textStorage.attribute(.font, at: content.location, effectiveRange: nil) as? NSFont)?.pointSize ?? baseFont.pointSize
                switch element.name {
                case "b", "strong": emphasize(.bold, boldFont, content)
                case "i", "em": emphasize(.italic, italicFont, content)
                case "u", "ins": textStorage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: content)
                case "s", "del", "strike": textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: content)
                case "mark": textStorage.addAttribute(inlineBackground, value: highlightBackground, range: content)
                case "kbd", "code":
                    textStorage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: size * 0.875, weight: .regular),
                                               inlineBackground: codeBackground], range: content)
                case "a":
                    guard let address = element.attribute("href", in: ns.substring(with: token.range)) else { break }
                    textStorage.addAttributes([.foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                               .underlineColor: softUnderline, .markdownAddress: address], range: content)
                case "span", "font":
                    let tag = ns.substring(with: token.range)
                    if let color = element.attribute("color", in: tag) ?? element.attribute("style", in: tag).flatMap(MarkdownInlineHTML.color(inStyle:)),
                       let value = MarkdownInlineHTML.color(named: color) {
                        textStorage.addAttribute(.foregroundColor, value: value, range: content)
                    }
                case "small", "sub", "sup":
                    textStorage.enumerateAttribute(.font, in: content) { value, run, _ in
                        guard let font = value as? NSFont, font.pointSize > 1 else { return }
                        textStorage.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor, size: font.pointSize * 0.75) ?? font, range: run)
                    }
                    if element.name != "small" {
                        textStorage.addAttribute(.baselineOffset, value: element.name == "sup" ? size * 0.35 : size * -0.15, range: content)
                    }
                default:
                    break
                }
                if roundedCodeBlocks, ["mark", "kbd", "code"].contains(element.name) {
                    textStorage.addAttribute(.kern, value: MarkdownBlockMetrics.chipGap, range: NSRange(location: content.upperBound - 1, length: 1))
                    if token.range.location > 0, ns.character(at: token.range.location - 1) != 10 {
                        textStorage.addAttribute(.kern, value: MarkdownBlockMetrics.chipPadding, range: NSRange(location: token.range.location - 1, length: 1))
                    }
                }
                if !cursorInside {
                    collapseRange(in: textStorage, range: NSRange(location: token.range.location, length: element.opening), font: hiddenSyntaxFont)
                    collapseRange(in: textStorage, range: NSRange(location: content.upperBound, length: element.closing), font: hiddenSyntaxFont)
                }
            case .image where !MarkdownFileEmbed.isShownAsLink(ns.substring(with: token.range)):
                textStorage.addAttribute(.foregroundColor, value: mutedColor, range: token.range)
            case .image, .wikilink:
                textStorage.addAttributes([
                    .foregroundColor: linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: softUnderline
                ], range: token.range)
                if !cursorInside {
                    var link = token.range
                    if token.kind == .image {
                        collapseRange(in: textStorage, range: NSRange(location: link.location, length: 1), font: hiddenSyntaxFont)
                        link = NSRange(location: link.location + 1, length: link.length - 1)
                    }
                    collapseWikilinkDelimiters(in: textStorage, ns: ns, range: link, font: hiddenSyntaxFont)
                }
            case .footnote where ns.character(at: token.range.location) == 94:
                // `^[The note itself]`
                textStorage.addAttributes([
                    .foregroundColor: mutedColor, .font: NSFont.systemFont(ofSize: (baseFont.pointSize * 0.85).rounded())
                ], range: token.range)
                if !cursorInside {
                    collapseRange(in: textStorage, range: NSRange(location: token.range.location, length: 2), font: hiddenSyntaxFont)
                    collapseRange(in: textStorage, range: NSRange(location: token.range.upperBound - 1, length: 1), font: hiddenSyntaxFont)
                }
            case .footnote:
                textStorage.addAttribute(.foregroundColor, value: linkColor, range: token.range)
                if !cursorInside && token.range.length > 3 {
                    textStorage.addAttribute(.superscript, value: 1, range: token.range)
                    collapseRange(in: textStorage, range: NSRange(location: token.range.location, length: 2), font: hiddenSyntaxFont)
                    collapseRange(in: textStorage, range: NSRange(location: token.range.upperBound - 1, length: 1), font: hiddenSyntaxFont)
                }
            case .math:
                let source = ns.substring(with: token.range)
                if source.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "$"))).isEmpty {
                    textStorage.addAttribute(.font, value: monoFont, range: token.range)
                    continue
                }
                let mathFG = Self.mathForeground(isDarkAppearance: isDarkAppearance)
                textStorage.addAttribute(.foregroundColor, value: mathFG, range: token.range)
                let isMultiline = ns.rangeOfCharacter(from: .newlines, options: [], range: token.range).location != NSNotFound
                if roundedCodeBlocks && isMultiline {
                    textStorage.addAttribute(.markdownMathBlock, value: token.range.location, range: token.range)
                } else {
                    textStorage.addAttribute(inlineBackground, value: Self.mathBackground(isDarkAppearance: isDarkAppearance), range: token.range)
                }
                styleMathDelimiters(in: textStorage, ns: ns, range: token.range, cursorInside: cursorInside,
                                    hiddenFont: hiddenSyntaxFont, collapsedLineStyle: collapsedLineStyle,
                                    mutedColor: mathFG.withAlphaComponent(0.55))
            case .escape:
                let slash = NSRange(location: token.range.location, length: 1)
                if cursorInside {
                    textStorage.addAttribute(.foregroundColor, value: markerColor, range: slash)
                } else {
                    collapseRange(in: textStorage, range: slash, font: hiddenSyntaxFont)
                }
            case .address:
                let isBracketed = ns.character(at: token.range.location) == 60
                let address = isBracketed ? NSRange(location: token.range.location + 1, length: token.range.length - 2) : token.range
                textStorage.addAttributes([.foregroundColor: linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                           .underlineColor: softUnderline, .markdownAddress: ns.substring(with: address)], range: address)
                if isBracketed, !cursorInside { dimDelimiters(in: textStorage, range: token.range, markerLength: 1, font: hiddenSyntaxFont) }
            case .htmlTag where !cursorInside && MarkdownInlineHTML.isLineBreak(ns.substring(with: token.range)):
                var end = token.range.upperBound
                while end < ns.length, [9, 32].contains(ns.character(at: end)) { end += 1 }
                let endsLine = end == ns.length || [10, 13].contains(ns.character(at: end))
                // The next line starts at its first word.
                let hidden = endsLine ? token.range : NSRange(location: token.range.location, length: end - token.range.location)
                collapseRange(in: textStorage, range: hidden, font: hiddenSyntaxFont)
                if !endsLine {
                    textStorage.addAttributes([.markdownLineBreak: true, .markdownLineStart: true], range: NSRange(location: hidden.location, length: 1))
                }
            case .htmlTag where cursorLocation == -1 && MarkdownInlineHTML.name(ns.substring(with: token.range)) != nil:
                // A tag without its counterpart shows nothing to a reader either.
                collapseRange(in: textStorage, range: token.range, font: hiddenSyntaxFont)
            case .htmlTag:
                textStorage.addAttribute(.foregroundColor,
                                         value: CodeSyntaxHighlighter.markdownColor(for: .property)
                                             .withAlphaComponent(cursorInside ? 1.0 : 0.6),
                                         range: token.range)
            case .htmlComment:
                textStorage.addAttributes([
                    .foregroundColor: commentColor.withAlphaComponent(cursorInside ? 1.0 : 0.45),
                    .font: italicFont
                ], range: token.range)
                if !cursorInside && token.range.length > 7 {
                    collapseRange(in: textStorage, range: NSRange(location: token.range.location, length: 4), font: hiddenSyntaxFont)
                    collapseRange(in: textStorage, range: NSRange(location: token.range.upperBound - 3, length: 3), font: hiddenSyntaxFont)
                }
            case .comment, .blockID, .definition:
                textStorage.addAttributes([
                    .foregroundColor: commentColor.withAlphaComponent(cursorInside ? 1.0 : 0.45),
                    .font: token.kind != .blockID ? italicFont : NSFont.systemFont(ofSize: (baseFont.pointSize * 0.8).rounded())
                ], range: token.range)
                // Neither is shown to a reader. The editor passes -1 for a note that can't be edited.
                if cursorLocation == -1 {
                    collapseRange(in: textStorage, range: token.range, font: hiddenSyntaxFont)
                    collapseWholeLines(in: textStorage, ns: ns, range: token.range)
                }
            }
        }
    }

    @MainActor
    private func applyRawSourceHighlighting(
        tokens: [MarkdownToken],
        to textStorage: NSTextStorage,
        text: String,
        baseFont: NSFont,
        isDarkAppearance: Bool,
        roundedCodeBlocks: Bool
    ) {
        let ns = text as NSString
        let punctuationColor = VSCodeMarkdownPalette.color(.punctuation, isDark: isDarkAppearance)
        let boldFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
        let semiboldFont = NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .semibold)
        let italicDescriptor = baseFont.fontDescriptor.withSymbolicTraits(.italic)
        let italicFont = NSFont(descriptor: italicDescriptor, size: baseFont.pointSize) ?? baseFont
        let boldItalicDescriptor = boldFont.fontDescriptor.withSymbolicTraits(.italic)
        let boldItalicFont = NSFont(descriptor: boldItalicDescriptor, size: baseFont.pointSize) ?? boldFont
        let inlineCodeBG = isDarkAppearance
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.06)
        let highlightBG = NSColor.systemYellow.withAlphaComponent(isDarkAppearance ? 0.24 : 0.30)

        for token in tokens {
            switch token.kind {
            case .heading1, .heading2, .heading3OrMore:
                let headingColor = VSCodeMarkdownPalette.color(.heading, isDark: isDarkAppearance)
                textStorage.addAttributes([
                    .font: boldFont,
                    .foregroundColor: headingColor
                ], range: token.range)
                if let prefix = leadingHeadingPrefixRange(ns: ns, in: token.range) {
                    textStorage.addAttribute(.foregroundColor, value: headingColor.withAlphaComponent(0.70), range: prefix)
                }
            case .boldItalic:
                textStorage.addAttributes([
                    .font: boldItalicFont,
                    .foregroundColor: VSCodeMarkdownPalette.color(.bold, isDark: isDarkAppearance)
                ], range: token.range)
                tintDelimiters(in: textStorage, range: token.range, markerLength: 3, color: punctuationColor)
            case .bold:
                textStorage.addAttributes([
                    .font: boldFont,
                    .foregroundColor: VSCodeMarkdownPalette.color(.bold, isDark: isDarkAppearance)
                ], range: token.range)
                tintDelimiters(in: textStorage, range: token.range, markerLength: 2, color: punctuationColor)
            case .italic:
                textStorage.addAttributes([
                    .font: italicFont,
                    .foregroundColor: VSCodeMarkdownPalette.color(.italic, isDark: isDarkAppearance)
                ], range: token.range)
                tintDelimiters(in: textStorage, range: token.range, markerLength: 1, color: punctuationColor)
            case .highlight:
                textStorage.addAttribute(.backgroundColor, value: highlightBG, range: token.range)
                tintDelimiters(in: textStorage, range: token.range, markerLength: 2, color: punctuationColor)
            case .strikethrough:
                textStorage.addAttributes([
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: punctuationColor
                ], range: token.range)
            case .inlineCode:
                let codeColor = VSCodeMarkdownPalette.color(.inlineCode, isDark: isDarkAppearance)
                let span = ns.substring(with: token.range)
                let markerLength = span.prefix { $0 == "`" }.count
                let sampleLoc = min(token.range.location + markerLength, max(0, token.range.upperBound - 1))
                let outerFont = textStorage.attribute(.font, at: sampleLoc, effectiveRange: nil) as? NSFont
                let outerTraits = outerFont?.fontDescriptor.symbolicTraits ?? []
                let codeFont: NSFont = outerTraits.contains(.bold)
                    ? NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .bold)
                    : baseFont
                textStorage.addAttributes([
                    .font: codeFont,
                    .foregroundColor: codeColor,
                    .backgroundColor: inlineCodeBG
                ], range: token.range)
                if markerLength > 0 && token.range.length > markerLength * 2 {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: markerLength, color: punctuationColor)
                }
            case .fencedCodeBlock:
                applyFencedCodeBlockHighlighting(
                    in: textStorage,
                    fullNSString: ns,
                    range: token.range,
                    monoFont: baseFont,
                    isDarkAppearance: isDarkAppearance,
                    rounded: false,
                    collapseFences: false,
                    hiddenFont: baseFont,
                    collapsedLineStyle: nil,
                    rawSourceStyle: true
                )
            case .blockquote:
                let quoteColor = VSCodeMarkdownPalette.color(.blockquote, isDark: isDarkAppearance)
                textStorage.addAttributes([
                    .foregroundColor: quoteColor,
                    .font: italicFont
                ], range: token.range)
                if let prefix = leadingBlockquotePrefixRange(ns: ns, in: token.range) {
                    textStorage.addAttribute(.foregroundColor,
                                             value: VSCodeMarkdownPalette.color(.listMarker, isDark: isDarkAppearance),
                                             range: prefix)
                }
            case .callout:
                let calloutColor = VSCodeMarkdownPalette.color(.tag, isDark: isDarkAppearance)
                textStorage.addAttributes([
                    .foregroundColor: VSCodeMarkdownPalette.color(.heading, isDark: isDarkAppearance),
                    .font: semiboldFont
                ], range: token.range)
                let raw = ns.substring(with: token.range) as NSString
                let markerRange = raw.range(of: MarkdownInlinePattern.calloutType, options: .regularExpression)
                if markerRange.location != NSNotFound {
                    textStorage.addAttribute(.foregroundColor, value: calloutColor,
                                             range: NSRange(location: token.range.location + markerRange.location, length: markerRange.length))
                }
                if let prefix = leadingBlockquotePrefixRange(ns: ns, in: token.range) {
                    textStorage.addAttribute(.foregroundColor, value: punctuationColor, range: prefix)
                }
            case .listMarker, .checkbox:
                textStorage.addAttribute(.foregroundColor,
                                         value: VSCodeMarkdownPalette.color(.listMarker, isDark: isDarkAppearance),
                                         range: token.range)
            case .horizontalRule:
                textStorage.addAttribute(.foregroundColor,
                                         value: VSCodeMarkdownPalette.color(.heading, isDark: isDarkAppearance),
                                         range: token.range)
            case .tag:
                textStorage.addAttribute(.foregroundColor,
                                         value: VSCodeMarkdownPalette.color(.tag, isDark: isDarkAppearance),
                                         range: token.range)
            case .link:
                colorLinkToken(in: textStorage, ns: ns, range: token.range, isImage: false, isDark: isDarkAppearance)
            case .image:
                let raw = ns.substring(with: token.range)
                if raw.hasPrefix("![[") {
                    colorWikilinkToken(in: textStorage, ns: ns, range: token.range, isEmbed: true, isDark: isDarkAppearance)
                } else {
                    colorLinkToken(in: textStorage, ns: ns, range: token.range, isImage: true, isDark: isDarkAppearance)
                }
            case .wikilink:
                colorWikilinkToken(in: textStorage, ns: ns, range: token.range, isEmbed: false, isDark: isDarkAppearance)
            case .footnote:
                textStorage.addAttribute(.foregroundColor,
                                         value: VSCodeMarkdownPalette.color(.language, isDark: isDarkAppearance),
                                         range: token.range)
            case .math:
                let mathColor = VSCodeMarkdownPalette.color(.math, isDark: isDarkAppearance)
                textStorage.addAttribute(.foregroundColor, value: mathColor, range: token.range)
                let raw = ns.substring(with: token.range)
                let delimLen = (raw.hasPrefix("$$") && raw.hasSuffix("$$") && token.range.length > 4) ? 2 : 1
                if token.range.length > delimLen * 2 {
                    tintDelimiters(in: textStorage, range: token.range, markerLength: delimLen, color: punctuationColor)
                }
            case .htmlTag:
                textStorage.addAttribute(.foregroundColor,
                                         value: VSCodeMarkdownPalette.color(.htmlTag, isDark: isDarkAppearance),
                                         range: token.range)
            case .htmlComment, .comment, .blockID, .definition:
                textStorage.addAttributes([
                    .foregroundColor: VSCodeMarkdownPalette.color(.blockquote, isDark: isDarkAppearance),
                    .font: italicFont
                ], range: token.range)
            case .underlinedHeading:
                textStorage.addAttributes([.font: boldFont, .foregroundColor: VSCodeMarkdownPalette.color(.heading, isDark: isDarkAppearance)],
                                          range: token.range)
            case .referenceLink, .address:
                textStorage.addAttribute(.foregroundColor, value: VSCodeMarkdownPalette.color(.linkURL, isDark: isDarkAppearance), range: token.range)
            case .htmlElement:
                break
            case .escape:
                textStorage.addAttribute(.foregroundColor, value: punctuationColor,
                                         range: NSRange(location: token.range.location, length: 1))
            }
        }
    }

    @MainActor static func mathForeground(isDarkAppearance: Bool) -> NSColor {
        MarkdownPalette.code(.number).resolved(isDark: isDarkAppearance)
    }

    @MainActor static func mathBackground(isDarkAppearance: Bool) -> NSColor {
        mathForeground(isDarkAppearance: isDarkAppearance).withAlphaComponent(isDarkAppearance ? 0.055 : 0.07)
    }

    @MainActor
    private func applyFencedCodeBlockHighlighting(
        in textStorage: NSTextStorage,
        fullNSString ns: NSString,
        range: NSRange,
        monoFont: NSFont,
        isDarkAppearance: Bool,
        rounded: Bool,
        collapseFences: Bool,
        hiddenFont: NSFont,
        collapsedLineStyle: NSParagraphStyle?,
        rawSourceStyle: Bool
    ) {
        let baseForeground = CodeSyntaxHighlighter.markdownColor(for: nil)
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
        if rounded {
            let first = rawBlock.drop { $0.isWhitespace }.first
            let fenced = first == "`" || first == "~"
            MarkdownBlockMetrics.pad(textStorage, range: range, lineHeight: monoFont.pointSize * 1.5,
                                     collapsedFences: fenced && collapseFences)
        }

        var language = ""
        var bodyStart = 0
        var bodyEnd = blockNS.length

        let firstLineRange = blockNS.lineRange(for: NSRange(location: 0, length: 0))
        let firstLine = blockNS.substring(with: firstLineRange)
        let firstTrimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenceChar = firstTrimmed.first
        let fenceLen = fenceChar.map { ch in firstTrimmed.prefix { $0 == ch }.count } ?? 0

        if let fenceChar, (fenceChar == "`" || fenceChar == "~"), fenceLen >= 3 {
            language = firstTrimmed.dropFirst(fenceLen).trimmingCharacters(in: .whitespaces)
            let opening = NSRange(location: range.location + firstLineRange.location, length: firstLineRange.length)
            bodyStart = NSMaxRange(firstLineRange)

            if collapseFences {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: hiddenFont,
                    .foregroundColor: NSColor.clear
                ]
                if rounded {
                    attrs[.paragraphStyle] = MarkdownBlockMetrics.fence(MarkdownBlockMetrics.padding)
                } else if let collapsedLineStyle { attrs[.paragraphStyle] = collapsedLineStyle }
                textStorage.addAttributes(attrs, range: opening)
                if rounded && !language.isEmpty {
                    textStorage.addAttribute(.markdownCodeLanguage, value: language, range: range)
                }
            } else {
                let mutedFence = rawSourceStyle
                    ? VSCodeMarkdownPalette.color(.punctuation, isDark: isDarkAppearance)
                    : CodeSyntaxHighlighter.markdownColor(for: .comment)
                textStorage.addAttribute(.foregroundColor, value: mutedFence, range: opening)
                if rawSourceStyle && !language.isEmpty {
                    let firstLineNS = firstLine as NSString
                    let langSearchStart = min(firstLineNS.length, firstLine.prefix { $0.isWhitespace }.count + fenceLen)
                    let langRange = firstLineNS.range(of: language, options: [], range: NSRange(location: langSearchStart, length: firstLineNS.length - langSearchStart))
                    if langRange.location != NSNotFound {
                        textStorage.addAttributes([
                            .foregroundColor: VSCodeMarkdownPalette.color(.language, isDark: isDarkAppearance),
                            .font: NSFont.monospacedSystemFont(ofSize: monoFont.pointSize, weight: .medium)
                        ], range: NSRange(location: opening.location + langRange.location, length: langRange.length))
                    }
                }
            }

            if bodyStart < blockNS.length {
                let lastCharIdx = max(bodyStart, blockNS.length - 1)
                let lastLineRange = blockNS.lineRange(for: NSRange(location: lastCharIdx, length: 0))
                if lastLineRange.location >= bodyStart {
                    let lastTrimmed = blockNS.substring(with: lastLineRange).trimmingCharacters(in: .whitespacesAndNewlines)
                    let closeLen = lastTrimmed.prefix { $0 == fenceChar }.count
                    if closeLen >= fenceLen && lastTrimmed.dropFirst(closeLen).allSatisfy(\.isWhitespace) {
                        bodyEnd = lastLineRange.location
                        let closing = NSRange(location: range.location + lastLineRange.location, length: lastLineRange.length)
                        if collapseFences {
                            var attrs: [NSAttributedString.Key: Any] = [
                                .font: hiddenFont,
                                .foregroundColor: NSColor.clear
                            ]
                            if rounded {
                                attrs[.paragraphStyle] = MarkdownBlockMetrics.fence(MarkdownBlockMetrics.padding)
                            } else if let collapsedLineStyle { attrs[.paragraphStyle] = collapsedLineStyle }
                            textStorage.addAttributes(attrs, range: closing)
                        } else {
                            let mutedFence = rawSourceStyle
                                ? VSCodeMarkdownPalette.color(.punctuation, isDark: isDarkAppearance)
                                : CodeSyntaxHighlighter.markdownColor(for: .comment)
                            textStorage.addAttribute(.foregroundColor, value: mutedFence, range: closing)
                        }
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
            let color = CodeSyntaxHighlighter.markdownColor(for: codeToken.kind)
            textStorage.addAttribute(.foregroundColor, value: color, range: docRange)
            if codeToken.kind == .keyword {
                textStorage.addAttribute(.font, value: keywordFont, range: docRange)
            } else if codeToken.kind == .comment {
                textStorage.addAttribute(.font, value: commentFont, range: docRange)
            }
        }
    }

    // MARK: - Delimiter & Prefix Helpers

    /// Leaves room beside an inline chip so its padding doesn't run into the words around it.
    private func spaceChip(in storage: NSTextStorage, ns: NSString, range: NSRange) {
        let source = ns.substring(with: range)
        let marker = source.hasPrefix("==") ? 2 : source.prefix { $0 == "`" }.count
        let last = range.upperBound - 1
        storage.addAttribute(.kern, value: MarkdownBlockMetrics.chipGap, range: NSRange(location: last, length: 1))
        if marker > 0, last - marker >= range.location {
            storage.addAttribute(.kern, value: MarkdownBlockMetrics.chipGap, range: NSRange(location: last - marker, length: 1))
        }
        if range.location > 0, ns.character(at: range.location - 1) != 10 {
            storage.addAttribute(.kern, value: MarkdownBlockMetrics.chipPadding, range: NSRange(location: range.location - 1, length: 1))
        }
    }

    private func leadingHeadingPrefixRange(ns: NSString, in range: NSRange) -> NSRange? {
        let raw = ns.substring(with: range)
        let hashCount = raw.prefix { $0 == "#" }.count
        guard hashCount > 0 else { return nil }
        let spaceCount = raw.dropFirst(hashCount).prefix { $0 == " " || $0 == "\t" }.count
        let len = min(range.length, hashCount + spaceCount)
        return len > 0 && len < range.length ? NSRange(location: range.location, length: len) : nil
    }

    private func leadingBlockquotePrefixRange(ns: NSString, in range: NSRange) -> NSRange? {
        let raw = ns.substring(with: range)
        guard raw.hasPrefix(">") else { return nil }
        let spaceCount = raw.dropFirst(1).prefix { $0 == " " || $0 == "\t" }.count
        let len = min(range.length, 1 + spaceCount)
        return len > 0 ? NSRange(location: range.location, length: len) : nil
    }

    @MainActor
    private func styleHeadingPrefix(
        in textStorage: NSTextStorage,
        ns: NSString,
        range: NSRange,
        cursorInside: Bool,
        hiddenFont: NSFont,
        mutedColor: NSColor
    ) {
        guard let prefix = leadingHeadingPrefixRange(ns: ns, in: range) else { return }
        if !cursorInside {
            collapseRange(in: textStorage, range: prefix, font: hiddenFont)
            // The heading keeps its space above whether or not the cursor shows its `#`.
            textStorage.addAttribute(.markdownLineStart, value: true, range: NSRange(location: prefix.location, length: 1))
        } else {
            textStorage.addAttribute(.foregroundColor, value: mutedColor, range: prefix)
        }
    }

    @MainActor
    private func styleBlockquotePrefix(
        in textStorage: NSTextStorage,
        ns: NSString,
        range: NSRange,
        cursorInside: Bool,
        hiddenFont: NSFont,
        mutedColor: NSColor
    ) {
        guard let prefix = leadingBlockquotePrefixRange(ns: ns, in: range) else { return }
        if !cursorInside {
            collapseRange(in: textStorage, range: prefix, font: hiddenFont)
        } else {
            textStorage.addAttribute(.foregroundColor, value: mutedColor, range: prefix)
        }
    }

    @MainActor
    private func styleCalloutSyntax(
        in textStorage: NSTextStorage,
        ns: NSString,
        range: NSRange,
        cursorInside: Bool,
        hiddenFont: NSFont,
        mutedColor: NSColor
    ) {
        if let prefix = leadingBlockquotePrefixRange(ns: ns, in: range) {
            if !cursorInside {
                collapseRange(in: textStorage, range: prefix, font: hiddenFont)
            } else {
                textStorage.addAttribute(.foregroundColor, value: mutedColor, range: prefix)
            }
        }
        let raw = ns.substring(with: range) as NSString
        let marker = raw.range(of: MarkdownInlinePattern.calloutType, options: .regularExpression)
        guard marker.location != NSNotFound, marker.length > 3 else { return }
        let openBracketBang = NSRange(location: range.location + marker.location, length: 2)
        let closeBracket = NSRange(location: range.location + marker.upperBound - 1, length: 1)
        if !cursorInside {
            collapseRange(in: textStorage, range: openBracketBang, font: hiddenFont)
            collapseRange(in: textStorage, range: closeBracket, font: hiddenFont)
        } else {
            textStorage.addAttribute(.foregroundColor, value: mutedColor, range: openBracketBang)
            textStorage.addAttribute(.foregroundColor, value: mutedColor, range: closeBracket)
        }
    }

    @MainActor
    private func styleMathDelimiters(
        in textStorage: NSTextStorage,
        ns: NSString,
        range: NSRange,
        cursorInside: Bool,
        hiddenFont: NSFont,
        collapsedLineStyle: NSParagraphStyle,
        mutedColor: NSColor
    ) {
        let raw = ns.substring(with: range)
        let rawNS = raw as NSString
        let isDisplay = raw.hasPrefix("$$") && raw.hasSuffix("$$") && rawNS.length > 4
        let delimLen = isDisplay ? 2 : 1
        guard range.length > delimLen * 2 else { return }

        if cursorInside {
            tintDelimiters(in: textStorage, range: range, markerLength: delimLen, color: mutedColor)
            return
        }

        if isDisplay && rawNS.rangeOfCharacter(from: .newlines).location != NSNotFound {
            let firstLine = rawNS.lineRange(for: NSRange(location: 0, length: 0))
            let firstTrimmed = rawNS.substring(with: firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if firstTrimmed == "$$" {
                textStorage.addAttributes([
                    .font: hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .paragraphStyle: collapsedLineStyle
                ], range: NSRange(location: range.location + firstLine.location, length: firstLine.length))
            } else {
                collapseRange(in: textStorage, range: NSRange(location: range.location, length: 2), font: hiddenFont)
            }

            let lastLine = rawNS.lineRange(for: NSRange(location: max(0, rawNS.length - 1), length: 0))
            let lastTrimmed = rawNS.substring(with: lastLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if lastLine.location > firstLine.location && lastTrimmed == "$$" {
                textStorage.addAttributes([
                    .font: hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .paragraphStyle: collapsedLineStyle
                ], range: NSRange(location: range.location + lastLine.location, length: lastLine.length))
            } else {
                collapseRange(in: textStorage, range: NSRange(location: range.upperBound - 2, length: 2), font: hiddenFont)
            }
        } else {
            dimDelimiters(in: textStorage, range: range, markerLength: delimLen, font: hiddenFont)
        }
    }

    @MainActor
    private func collapseLinkDelimiters(in textStorage: NSTextStorage, ns: NSString, range: NSRange, font: NSFont) {
        let raw = ns.substring(with: range) as NSString
        // The last one: a picture in the text of the link has an address of its own.
        let split = raw.range(of: #"\]\#(MarkdownInlinePattern.destination)$"#, options: .regularExpression)
        guard split.location != NSNotFound, split.location > 1 else { return }
        collapseRange(in: textStorage, range: NSRange(location: range.location, length: 1), font: font)
        let tailStart = range.location + split.location
        let tailLength = range.upperBound - tailStart
        if tailLength > 0 {
            collapseRange(in: textStorage, range: NSRange(location: tailStart, length: tailLength), font: font)
        }
    }

    @MainActor
    private func collapseWikilinkDelimiters(in textStorage: NSTextStorage, ns: NSString, range: NSRange, font: NSFont) {
        guard range.length > 4 else { return }
        let raw = ns.substring(with: range) as NSString
        let pipe = raw.range(of: "|")
        if pipe.location != NSNotFound && pipe.location >= 2 && pipe.upperBound < raw.length - 2 {
            collapseRange(in: textStorage, range: NSRange(location: range.location, length: pipe.upperBound), font: font)
            collapseRange(in: textStorage, range: NSRange(location: range.upperBound - 2, length: 2), font: font)
        } else {
            dimDelimiters(in: textStorage, range: range, markerLength: 2, font: font)
        }
    }

    @MainActor
    private func colorLinkToken(in textStorage: NSTextStorage, ns: NSString, range: NSRange, isImage: Bool, isDark: Bool) {
        let punct = VSCodeMarkdownPalette.color(.punctuation, isDark: isDark)
        let labelColor = VSCodeMarkdownPalette.color(.inlineCode, isDark: isDark)
        let urlColor = VSCodeMarkdownPalette.color(.linkURL, isDark: isDark)
        let raw = ns.substring(with: range) as NSString
        let split = raw.range(of: "](")
        guard split.location != NSNotFound else {
            textStorage.addAttribute(.foregroundColor, value: urlColor, range: range)
            return
        }
        let openOffset = isImage ? 2 : 1
        if isImage {
            textStorage.addAttribute(.foregroundColor, value: VSCodeMarkdownPalette.color(.heading, isDark: isDark),
                                     range: NSRange(location: range.location, length: 1))
        }
        let openBracket = NSRange(location: range.location + (isImage ? 1 : 0), length: 1)
        textStorage.addAttribute(.foregroundColor, value: punct, range: openBracket)
        if split.location > openOffset {
            textStorage.addAttribute(.foregroundColor, value: labelColor,
                                     range: NSRange(location: range.location + openOffset, length: split.location - openOffset))
        }
        let closeBracketOpenParen = NSRange(location: range.location + split.location, length: 2)
        textStorage.addAttribute(.foregroundColor, value: punct, range: closeBracketOpenParen)
        let urlStart = range.location + split.upperBound
        let urlLen = max(0, range.upperBound - 1 - urlStart)
        if urlLen > 0 {
            textStorage.addAttributes([
                .foregroundColor: urlColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ], range: NSRange(location: urlStart, length: urlLen))
        }
        textStorage.addAttribute(.foregroundColor, value: punct, range: NSRange(location: range.upperBound - 1, length: 1))
    }

    @MainActor
    private func colorWikilinkToken(in textStorage: NSTextStorage, ns: NSString, range: NSRange, isEmbed: Bool, isDark: Bool) {
        let punct = VSCodeMarkdownPalette.color(.punctuation, isDark: isDark)
        let targetColor = VSCodeMarkdownPalette.color(.language, isDark: isDark)
        let aliasColor = VSCodeMarkdownPalette.color(.inlineCode, isDark: isDark)
        let openLen = isEmbed ? 3 : 2
        guard range.length > openLen + 2 else { return }
        if isEmbed {
            textStorage.addAttribute(.foregroundColor, value: VSCodeMarkdownPalette.color(.heading, isDark: isDark),
                                     range: NSRange(location: range.location, length: 1))
        }
        textStorage.addAttribute(.foregroundColor, value: punct,
                                 range: NSRange(location: range.location + (isEmbed ? 1 : 0), length: 2))
        textStorage.addAttribute(.foregroundColor, value: punct,
                                 range: NSRange(location: range.upperBound - 2, length: 2))
        let innerRange = NSRange(location: range.location + openLen, length: range.length - openLen - 2)
        let inner = ns.substring(with: innerRange) as NSString
        let pipe = inner.range(of: "|")
        if pipe.location != NSNotFound {
            if pipe.location > 0 {
                textStorage.addAttribute(.foregroundColor, value: targetColor,
                                         range: NSRange(location: innerRange.location, length: pipe.location))
            }
            textStorage.addAttribute(.foregroundColor, value: punct,
                                     range: NSRange(location: innerRange.location + pipe.location, length: 1))
            let aliasStart = innerRange.location + pipe.upperBound
            let aliasLen = max(0, innerRange.upperBound - aliasStart)
            if aliasLen > 0 {
                textStorage.addAttribute(.foregroundColor, value: aliasColor,
                                         range: NSRange(location: aliasStart, length: aliasLen))
            }
        } else {
            textStorage.addAttribute(.foregroundColor, value: targetColor, range: innerRange)
        }
    }

    @MainActor
    private func collapseRange(in textStorage: NSTextStorage, range: NSRange, font: NSFont) {
        guard range.length > 0 else { return }
        textStorage.addAttributes([
            .markdownHidden: true,
            .font: textStorage.layoutManagers.contains { $0.delegate is MarkdownEditorView.Coordinator } ? NSFont.systemFont(ofSize: 14) : font,
            .foregroundColor: NSColor.clear
        ], range: range)
    }

    /// Lines with nothing but hidden text take no room.
    @MainActor
    private func collapseWholeLines(in textStorage: NSTextStorage, ns: NSString, range: NSRange) {
        let style = NSMutableParagraphStyle()
        style.maximumLineHeight = 0.01
        var location = range.location
        while location < range.upperBound {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            let shown = NSMutableString(string: ns.substring(with: line))
            let hidden = NSIntersectionRange(line, range)
            shown.deleteCharacters(in: NSRange(location: hidden.location - line.location, length: hidden.length))
            if (shown as String).allSatisfy(\.isWhitespace) {
                textStorage.addAttributes([.paragraphStyle: style, .foregroundColor: NSColor.clear], range: line)
            }
            location = line.upperBound
        }
    }

    @MainActor
    private func dimDelimiters(in textStorage: NSTextStorage, range: NSRange, markerLength: Int, font: NSFont) {
        guard range.length > markerLength * 2 else { return }
        collapseRange(in: textStorage, range: NSRange(location: range.location, length: markerLength), font: font)
        collapseRange(in: textStorage, range: NSRange(location: range.upperBound - markerLength, length: markerLength), font: font)
    }

    @MainActor
    private func tintDelimiters(in textStorage: NSTextStorage, range: NSRange, markerLength: Int, color: NSColor) {
        guard range.length > markerLength * 2 else { return }
        textStorage.addAttribute(.foregroundColor, value: color,
                                 range: NSRange(location: range.location, length: markerLength))
        textStorage.addAttribute(.foregroundColor, value: color,
                                 range: NSRange(location: range.upperBound - markerLength, length: markerLength))
    }
}

/// VS Code Dark+ / Light+ inspired color palette for raw Markdown split-pane editing.
enum VSCodeMarkdownPalette {
    enum Role {
        case heading
        case bold
        case italic
        case inlineCode
        case math
        case blockquote
        case listMarker
        case linkURL
        case tag
        case language
        case htmlTag
        case punctuation
    }

    static func color(_ role: Role, isDark: Bool) -> NSColor {
        if isDark {
            switch role {
            case .heading: hex(0x569CD6)
            case .bold: hex(0x569CD6)
            case .italic: hex(0xD7BA7D)
            case .inlineCode: hex(0xCE9178)
            case .math: hex(0xC586C0)
            case .blockquote: hex(0x6A9955)
            case .listMarker: hex(0x6796E6)
            case .linkURL: hex(0x3794FF)
            case .tag: hex(0x4FC1FF)
            case .language: hex(0x4EC9B0)
            case .htmlTag: hex(0x569CD6)
            case .punctuation: hex(0x808080)
            }
        } else {
            switch role {
            case .heading: hex(0x0451A5)
            case .bold: hex(0x000080)
            case .italic: hex(0x795E26)
            case .inlineCode: hex(0xA31515)
            case .math: hex(0xAF00DB)
            case .blockquote: hex(0x008000)
            case .listMarker: hex(0x0451A5)
            case .linkURL: hex(0x0066BF)
            case .tag: hex(0x0070C1)
            case .language: hex(0x267F99)
            case .htmlTag: hex(0x800000)
            case .punctuation: hex(0x6E7781)
            }
        }
    }

    private static func hex(_ value: UInt32) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
