import Foundation
import UniformTypeIdentifiers

// MARK: - Parsed Elements

public struct MarkdownParsedImage: Equatable, Sendable {
    public let rawSyntax: String
    public let destination: String
    public let altText: String
    public let requestedWidthPt: Double?
    public let isWikilink: Bool
    public let isRemote: Bool
    public let lineNumber: Int
    public let rangeLocation: Int
    public let rangeLength: Int

    public init(
        rawSyntax: String,
        destination: String,
        altText: String,
        requestedWidthPt: Double? = nil,
        isWikilink: Bool,
        isRemote: Bool,
        lineNumber: Int,
        rangeLocation: Int,
        rangeLength: Int
    ) {
        self.rawSyntax = rawSyntax
        self.destination = destination
        self.altText = altText
        self.requestedWidthPt = requestedWidthPt
        self.isWikilink = isWikilink
        self.isRemote = isRemote
        self.lineNumber = lineNumber
        self.rangeLocation = rangeLocation
        self.rangeLength = rangeLength
    }
}

public struct MarkdownParsedLink: Codable, Equatable, Sendable {
    public let rawTarget: String
    public let targetPathPart: String
    public let headingAnchor: String?
    public let displayLabel: String
    public let isWikilink: Bool
    public let lineNumber: Int
    public let snippet: String
    public let rangeLocation: Int
    public let rangeLength: Int

    public init(
        rawTarget: String,
        targetPathPart: String,
        headingAnchor: String? = nil,
        displayLabel: String,
        isWikilink: Bool,
        lineNumber: Int,
        snippet: String,
        rangeLocation: Int,
        rangeLength: Int
    ) {
        self.rawTarget = rawTarget
        self.targetPathPart = targetPathPart
        self.headingAnchor = headingAnchor
        self.displayLabel = displayLabel
        self.isWikilink = isWikilink
        self.lineNumber = lineNumber
        self.snippet = snippet
        self.rangeLocation = rangeLocation
        self.rangeLength = rangeLength
    }
}

public struct MarkdownParsedTag: Codable, Equatable, Sendable {
    /// Without the leading `#`, as written.
    public let name: String
    public let lineNumber: Int
    public let snippet: String
    public let rangeLocation: Int
    public let rangeLength: Int
}

public struct MarkdownHeadingInfo: Codable, Equatable, Sendable {
    public let level: Int
    public let title: String
    public let slug: String
    public let lineNumber: Int
    public let characterLocation: Int

    public init(level: Int, title: String, slug: String, lineNumber: Int, characterLocation: Int) {
        self.level = level
        self.title = title
        self.slug = slug
        self.lineNumber = lineNumber
        self.characterLocation = characterLocation
    }
}

extension Array where Element == MarkdownHeadingInfo {
    /// The heading a link's anchor leads to. `Chapter#Section` is the Section inside that Chapter.
    public func index(ofAnchor anchor: String) -> Int? {
        func isNamed(_ index: Int, _ name: String) -> Bool {
            self[index].slug == WorkspaceLinkParser.headingSlug(name)
                || self[index].title.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        if let whole = indices.first(where: { isNamed($0, anchor) }) { return whole }
        var names = anchor.split(separator: "#").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = names.popLast() else { return nil }
        // A second “Section” has the slug `section-1`, so they are compared by title too.
        let matches = indices.filter { isNamed($0, last) }
        return matches.first { match in
            var wanted = names[...], level = self[match].level
            for index in indices[..<match].reversed() where self[index].level < level {
                level = self[index].level
                if let name = wanted.last, isNamed(index, name) { wanted.removeLast() }
            }
            return wanted.isEmpty
        } ?? matches.first
    }
}

public struct MarkdownTaskInfo: Sendable, Hashable {
    public let title: String
    public let marker: String
    public let markerLocation: Int
    public let lineNumber: Int
}

public struct MarkdownDocumentParseResult: Sendable {
    public let tasks: [MarkdownTaskInfo]
    public let links: [MarkdownParsedLink]
    public let images: [MarkdownParsedImage]
    public let headings: [MarkdownHeadingInfo]
    public let tags: [MarkdownParsedTag]
    /// Other names for the note, from `aliases` in its properties.
    public let aliases: [String]
    public let codeBlockRanges: [NSRange]
}

/// What comes before the text of a line and decides whether the line is code.
private struct MarkdownLineStart {
    /// How many `>` marks the line starts with.
    let quoteDepth: Int
    /// The column the text starts in, counted from the end of the quote marks.
    let column: Int
    /// The column the text of a list item starts in, or `nil` when the line is not one.
    let itemColumn: Int?
    /// Without quote marks and indentation.
    let text: Substring
    /// `text` without the list marker.
    let content: Substring
    /// A line across the page, such as `---` or `* * *`.
    let isRule: Bool

    init(_ line: String, maxQuoteDepth: Int) {
        var rest = line[...]
        var depth = 0
        while depth < maxQuoteDepth {
            let spaces = rest.prefix { $0 == " " }.count
            guard spaces < 4, rest.dropFirst(spaces).first == ">" else { break }
            rest = rest.dropFirst(spaces + 1)
            if rest.first == " " { rest.removeFirst() }
            depth += 1
        }
        quoteDepth = depth
        column = Self.skipSpaces(&rest, from: 0)
        text = rest
        let marks = rest.filter { $0 != " " && $0 != "\t" }
        isRule = marks.count >= 3 && "-*_".contains(marks.first ?? " ") && marks.allSatisfy { $0 == marks.first }
        guard !isRule else {
            (itemColumn, content) = (nil, rest)
            return
        }

        var marker = rest.prefix { $0.isASCII && $0.isNumber }.count
        let delimiter = rest.dropFirst(marker).first
        guard marker <= 9, delimiter.map({ marker == 0 ? "-*+".contains($0) : ".)".contains($0) }) == true else {
            (itemColumn, content) = (nil, rest)
            return
        }
        marker += 1
        rest = rest.dropFirst(marker)
        guard rest.first == " " || rest.first == "\t" else {
            (itemColumn, content) = (nil, text)
            return
        }
        let markerEnd = column + marker
        let textColumn = Self.skipSpaces(&rest, from: markerEnd)
        // With more space than this, the item starts with indented code.
        itemColumn = textColumn - markerEnd > 4 ? markerEnd + 1 : textColumn
        content = rest
    }

    private static func skipSpaces(_ rest: inout Substring, from column: Int) -> Int {
        var column = column
        while let first = rest.first, first == " " || first == "\t" {
            column += first == "\t" ? 4 - column % 4 : 1
            rest.removeFirst()
        }
        return column
    }
}

// MARK: - Link & Image Parser (Fenced/Indented/Inline Code Excluded)

public enum WorkspaceLinkParser {
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private static let wikiEmbedRegex = try! NSRegularExpression(pattern: #"!\[\[([^\[\]\n]+)\]\]"#)
    private static let wikiLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[\[([^\[\]\n]+)\]\]"#)
    private static let mdImageRegex = try! NSRegularExpression(pattern: #"!\[([^\[\]\n]*)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)(?:[ \t]+(?:"[^"\n]*"|'[^'\n]*'))?\)"#)
    /// The text may hold a picture, as in `[![logo](a.png)](Note.md)`, or brackets, but not another link.
    private static let mdLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[(?!\[)((?:[^\[\]\n]|(?<=!)\[\[[^\[\]\n]+\]\]|(?<=!)\[[^\[\]\n]*\]|(?<!!)\[[^\[\]\n]*\](?!\())++)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)(?:[ \t]+(?:"[^"\n]*"|'[^'\n]*'))?\)"#)

    /// `[name]: Note.md "Title"`, without the title. The address of `[Note]: this is text` has more words after it, so that is text.
    private static let definitionRegex = try! NSRegularExpression(pattern: #"^ {0,3}\[((?:[^\[\]\\^]|\\.)(?:[^\[\]\\]|\\.)*+)\]:[ \t]*(<[^<>\n]+>|[^\s<]\S*)(?=(?:[ \t]+(?:"[^"]*"|'[^']*'|\([^()]*\)))?[ \t]*$)"#)
    /// `<a href="Note.md">` and `<img src="chart.png">`.
    private static let htmlAddressRegex = try! NSRegularExpression(
        pattern: #"<(a|img)\b(?:[^<>"'\n]|"[^"\n]*"|'[^'\n]*')*?\s(?:href|src)\s*=\s*(?:"([^"\n]*)"|'([^'\n]*)'|([^\s"'<>]+))(?:[^<>"'\n]|"[^"\n]*"|'[^'\n]*')*>"#,
        options: .caseInsensitive)
    private static let schemeRegex = try! NSRegularExpression(pattern: #"^(?:[a-z][a-z0-9+.-]+:|//|#)"#, options: .caseInsensitive)

    /// Where the address is in an HTML tag.
    static func htmlAddress(of match: NSTextCheckingResult) -> NSRange {
        (2...4).map { match.range(at: $0) }.first { $0.location != NSNotFound } ?? NSRange(location: 0, length: 0)
    }

    static func htmlAddress(in tag: String) -> NSRange? {
        htmlAddressRegex.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)).map { htmlAddress(of: $0) }
    }

    /// Where the address is in a link or picture, or in the definition of a reference link. Includes its `<` and `>`.
    static func address(in syntax: String) -> Range<String.Index>? {
        let all = NSRange(location: 0, length: (syntax as NSString).length)
        if syntax.hasPrefix("<") { return htmlAddress(in: syntax).flatMap { Range($0, in: syntax) } }
        return [mdImageRegex, mdLinkRegex, definitionRegex].lazy.compactMap { $0.firstMatch(in: syntax, range: all) }
            .first { $0.range == all }.flatMap { Range($0.range(at: 2), in: syntax) }
    }

    /// The same pattern the editor styles, so every tag that looks like one can be found.
    /// `#0a0a0a` is a colour.
    public static let tagPattern = #"(?<!\S)#(?!\p{Nd}(?:[0-9A-Fa-f]{2,3}|[0-9A-Fa-f]{5}|[0-9A-Fa-f]{7})(?![\p{L}\p{M}\p{N}_/-]))((?=[\p{N}_/-]*\p{L})[\p{L}\p{M}\p{N}_/-]+)"#
    private static let tagRegex = try! NSRegularExpression(pattern: tagPattern)

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "svg", "tiff", "tif", "bmp"
    ]

    /// Splits `Note|label`. In a table the bar is written `\|`.
    private static func splitLabel(_ inner: String) -> (target: String, label: String?) {
        guard let bar = inner.firstIndex(of: "|") else { return (inner.trimmingCharacters(in: .whitespacesAndNewlines), nil) }
        let target = inner[..<bar]
        return (
            (target.last == "\\" ? target.dropLast() : target).trimmingCharacters(in: .whitespacesAndNewlines),
            inner[inner.index(after: bar)...].trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public static func isImageExtension(_ ext: String) -> Bool {
        imageExtensions.contains(ext.lowercased())
    }

    /// Whether a file dropped into a note is shown there. Others are linked to.
    public static func isEmbeddableFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "pdf" || isImageExtension(ext) || UTType(filenameExtension: ext)?.conforms(to: .image) == true
            || isMediaExtension(ext)
    }

    /// Sound and video, which play inside a note.
    public static func isMediaExtension(_ ext: String) -> Bool {
        // A `.ts` file is far more often TypeScript than a video.
        guard !ext.isEmpty, ext.lowercased() != "ts", let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }

    /// Documents that can be folders on disk. What is inside them is not a file of the workspace.
    static let folderDocuments: Set<String> = ["epub", "pages", "numbers", "key", "rtfd"]

    /// A file Preview++ has no view for but notes link to by name, such as a Word document or a recording.
    /// What macOS does not know, mostly build products, stays out of the index.
    static func isKnownAttachment(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty, ext != "command", ext != "tool", let type = UTType(filenameExtension: ext) else { return false }
        return type.isDeclared && !type.conforms(to: .executable) && !type.conforms(to: .application)
    }

    /// Without the closing marks of `## Title ##`.
    public static func headingTitle(_ text: String) -> String {
        let open = text.reversed().drop { $0 == "#" }
        guard open.count < text.count, open.first?.isWhitespace != false else { return text }
        return String(open.reversed()).trimmingCharacters(in: .whitespaces)
    }

    public static func headingSlug(_ text: String) -> String {
        let folded = text.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filtered = String(folded.unicodeScalars.filter { allowed.contains($0) })
        let collapsed = filtered.split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
        return collapsed.isEmpty ? folded : collapsed
    }

    /// Parses all links, images, and headings outside fenced/indented/inline code regions.
    public static func parse(markdown: String, outlineOnly: Bool = false) -> MarkdownDocumentParseResult {
        let ns = markdown as NSString
        let totalLength = ns.length
        guard totalLength > 0 else {
            return MarkdownDocumentParseResult(tasks: [], links: [], images: [], headings: [], tags: [], aliases: [], codeBlockRanges: [])
        }

        var codeRanges: [NSRange] = []
        var headings: [MarkdownHeadingInfo] = []
        var headingCounts: [String: Int] = [:]
        var tasks: [MarkdownTaskInfo] = []
        var candidateLines: [(lineNumber: Int, location: Int, text: String)] = []

        var fenceMarker: Character?
        var fenceLength = 0
        var fenceStartLocation: Int?
        var fenceQuoteDepth = 0
        var fenceItemColumn = 0

        var quoteDepth = 0
        // Where the text of each open list item starts, outermost first.
        var itemColumns: [Int] = []
        var followsText = false

        // The plain text so far that a line of `===` or `---` would turn into a heading.
        var paragraph: [String] = []
        var paragraphStart = (lineNumber: 0, location: 0)
        let propertiesEnd = MarkdownExcerpt.bodyStart(of: markdown)
        var isInFormula = false
        var isInHTML = false
        // Match the duplicate IDs emitted by the Markdown preview.
        func add(_ heading: MarkdownHeadingInfo) {
            let occurrence = headingCounts[heading.slug, default: 0]
            headingCounts[heading.slug] = occurrence + 1
            headings.append(occurrence == 0 ? heading : MarkdownHeadingInfo(
                level: heading.level, title: heading.title, slug: "\(heading.slug)-\(occurrence)",
                lineNumber: heading.lineNumber, characterLocation: heading.characterLocation
            ))
        }

        var offset = 0
        var lineNumber = 1
        while offset < totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: offset, length: 0))
            var contentRange = lineRange
            while contentRange.length > 0 {
                let last = ns.character(at: contentRange.location + contentRange.length - 1)
                if last == 10 || last == 13 { contentRange.length -= 1 } else { break }
            }
            let line = ns.substring(with: contentRange)
            var lineStart = MarkdownLineStart(line, maxQuoteDepth: fenceMarker == nil ? .max : fenceQuoteDepth)
            if fenceMarker != nil,
               lineStart.quoteDepth < fenceQuoteDepth || (!lineStart.text.isEmpty && lineStart.column < fenceItemColumn) {
                // A quote or list item that ends also ends the code block in it.
                if let start = fenceStartLocation {
                    codeRanges.append(NSRange(location: start, length: lineRange.location - start))
                }
                fenceMarker = nil
                fenceStartLocation = nil
                lineStart = MarkdownLineStart(line, maxQuoteDepth: .max)
            }
            if lineStart.quoteDepth != quoteDepth {
                quoteDepth = lineStart.quoteDepth
                itemColumns = []
                followsText = false
            }
            let trimmed = (fenceMarker == nil ? lineStart.content : lineStart.text).trimmingCharacters(in: .whitespaces)
            defer { if trimmed.isEmpty || fenceMarker != nil { followsText = false } }

            if !paragraph.isEmpty, lineStart.column < 4, quoteDepth == 0, let mark = trimmed.first, "=-".contains(mark),
               trimmed.allSatisfy({ $0 == mark }) {
                let title = paragraph.map(readableTitle).filter { !$0.isEmpty }.joined(separator: " ")
                if !title.isEmpty {
                    add(MarkdownHeadingInfo(
                        level: mark == "=" ? 1 : 2, title: title, slug: headingSlug(title),
                        lineNumber: paragraphStart.lineNumber, characterLocation: paragraphStart.location
                    ))
                }
                paragraph = []
                followsText = false
                offset = lineRange.upperBound
                lineNumber += 1
                continue
            }

            // A heading or rule ends the text before it, unless it is indented enough to continue that text.
            let isHeadingOrRule = lineStart.column < (itemColumns.last ?? 0) + 4
                && (lineStart.isRule || parseHeading(line: trimmed, lineNumber: lineNumber, location: 0) != nil)
            let isFence = trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            if fenceMarker == nil, !lineStart.text.isEmpty,
               !followsText || isHeadingOrRule || isFence || lineStart.itemColumn != nil {
                while let column = itemColumns.last, lineStart.column < column { itemColumns.removeLast() }
            }

            if let activeFence = fenceMarker {
                let runLength = trimmed.prefix { $0 == activeFence }.count
                if runLength >= fenceLength && trimmed.dropFirst(runLength).allSatisfy(\.isWhitespace) {
                    if let start = fenceStartLocation {
                        codeRanges.append(NSRange(location: start, length: lineRange.upperBound - start))
                    }
                    fenceMarker = nil
                    fenceLength = 0
                    fenceStartLocation = nil
                }
            } else if lineStart.column >= (itemColumns.last ?? 0) + 4, !followsText {
                codeRanges.append(contentRange)
            } else if isFence, let first = trimmed.first {
                let runLength = trimmed.prefix { $0 == first }.count
                let rest = trimmed.dropFirst(runLength)
                if runLength >= 3 && (first != "`" || !rest.contains("`")) {
                    fenceMarker = first
                    fenceLength = runLength
                    fenceStartLocation = lineRange.location
                    fenceQuoteDepth = lineStart.quoteDepth
                    // The preview lets the code of a fence on its own line start further left than the list.
                    fenceItemColumn = lineStart.itemColumn ?? 0
                } else {
                    if !outlineOnly { candidateLines.append((lineNumber, contentRange.location, line)) }
                    followsText = true
                }
                if let column = lineStart.itemColumn { itemColumns.append(column) }
            } else {
                if !outlineOnly { candidateLines.append((lineNumber, contentRange.location, line)) }
                if let column = lineStart.itemColumn { itemColumns.append(column) }
                followsText = !isHeadingOrRule
                if lineStart.column >= 4 {
                    // Nested list items and wrapped lines have links, but are not part of the outline.
                } else if let heading = parseHeading(line: line, lineNumber: lineNumber, location: contentRange.location) {
                    add(heading)
                } else if let task = parseTask(line, lineNumber: lineNumber, location: contentRange.location) {
                    tasks.append(task)
                }
            }

            if trimmed.hasPrefix("$$"), fenceMarker == nil {
                isInFormula = isInFormula ? false : !trimmed.dropFirst(2).contains("$$")
                paragraph = []
            } else if trimmed.isEmpty || trimmed.hasPrefix("<") {
                isInHTML = !trimmed.isEmpty
                paragraph = []
            } else if followsText, !isInFormula, !isInHTML, quoteDepth == 0, itemColumns.isEmpty,
                      lineRange.location >= propertiesEnd, !trimmed.hasPrefix("|"),
                      !paragraph.isEmpty || trimmed.range(of: #"^\[[^\]]+\]:"#, options: .regularExpression) == nil {
                if paragraph.isEmpty { paragraphStart = (lineNumber, contentRange.location) }
                paragraph.append(trimmed)
            } else {
                paragraph = []
            }

            offset = lineRange.upperBound
            lineNumber += 1
        }
        if let start = fenceStartLocation {
            codeRanges.append(NSRange(location: start, length: totalLength - start))
        }

        if outlineOnly {
            return MarkdownDocumentParseResult(tasks: tasks, links: [], images: [], headings: headings, tags: [], aliases: [], codeBlockRanges: codeRanges)
        }

        // Inline backtick code spans per candidate line
        var inlineCodeRanges: [NSRange] = []
        for item in candidateLines {
            let lineNS = item.text as NSString
            let matches = inlineCodeRegex.matches(in: item.text, range: NSRange(location: 0, length: lineNS.length))
            for match in matches {
                let r = NSRange(location: item.location + match.range.location, length: match.range.length)
                inlineCodeRanges.append(r)
                codeRanges.append(r)
            }
        }

        let allIgnored = codeRanges
        func isInsideCode(_ range: NSRange) -> Bool {
            allIgnored.contains { NSIntersectionRange($0, range).length > 0 }
        }


        var links: [MarkdownParsedLink] = []
        var images: [MarkdownParsedImage] = []
        var tags: [MarkdownParsedTag] = []

        for item in candidateLines {
            let lineNS = item.text as NSString
            let lineLen = lineNS.length
            let fullLineRange = NSRange(location: 0, length: lineLen)
            let snippet = item.text.trimmingCharacters(in: .whitespacesAndNewlines)

            // A `#word` on an indented line is not a tag, also in a nested list.
            let isIndented = item.text.hasPrefix("    ") || item.text.hasPrefix("\t")
            for match in isIndented ? [] : tagRegex.matches(in: item.text, range: fullLineRange) {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                guard !isInsideCode(globalRange) else { continue }
                tags.append(MarkdownParsedTag(
                    name: lineNS.substring(with: match.range(at: 1)), lineNumber: item.lineNumber, snippet: snippet,
                    rangeLocation: globalRange.location, rangeLength: globalRange.length
                ))
            }

            // 1. Wikilink images `![[img.png|300]]`
            for match in wikiEmbedRegex.matches(in: item.text, range: fullLineRange) {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                guard !isInsideCode(globalRange) else { continue }
                let inner = lineNS.substring(with: match.range(at: 1))
                let (rawTarget, label) = splitLabel(inner)
                guard !rawTarget.isEmpty else { continue }
                let (pathPart, anchor) = splitTargetAndHeading(rawTarget)
                if !isImageExtension((pathPart as NSString).pathExtension) {
                    // A PDF or another note shown in a note is a link to it. The editor finds and draws these separately.
                    links.append(MarkdownParsedLink(
                        rawTarget: rawTarget, targetPathPart: pathPart, headingAnchor: anchor, displayLabel: label ?? rawTarget,
                        isWikilink: true, lineNumber: item.lineNumber, snippet: snippet,
                        rangeLocation: globalRange.location, rangeLength: globalRange.length
                    ))
                    continue
                }
                let widthPt = label.flatMap(parseWidth)
                let alt = widthPt == nil
                    ? label ?? URL(fileURLWithPath: rawTarget).deletingPathExtension().lastPathComponent
                    : URL(fileURLWithPath: rawTarget).deletingPathExtension().lastPathComponent
                images.append(MarkdownParsedImage(
                    rawSyntax: lineNS.substring(with: match.range),
                    destination: rawTarget,
                    altText: alt,
                    requestedWidthPt: widthPt,
                    isWikilink: true,
                    isRemote: false,
                    lineNumber: item.lineNumber,
                    rangeLocation: globalRange.location,
                    rangeLength: globalRange.length
                ))
            }

            // 2. Standard Markdown images `![alt|300](dest)`
            for match in mdImageRegex.matches(in: item.text, range: fullLineRange) {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                guard !isInsideCode(globalRange) else { continue }
                let rawAlt = lineNS.substring(with: match.range(at: 1))
                let (altText, widthPt) = parseAltAndWidth(rawAlt)
                var dest = lineNS.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if dest.hasPrefix("<"), dest.hasSuffix(">"), dest.count >= 2 {
                    dest = String(dest.dropFirst().dropLast())
                }
                guard !dest.isEmpty else { continue }
                let lower = dest.lowercased()
                let isRemote = lower.hasPrefix("https://") || lower.hasPrefix("http://")
                images.append(MarkdownParsedImage(
                    rawSyntax: lineNS.substring(with: match.range),
                    destination: dest,
                    altText: altText,
                    requestedWidthPt: widthPt,
                    isWikilink: false,
                    isRemote: isRemote,
                    lineNumber: item.lineNumber,
                    rangeLocation: globalRange.location,
                    rangeLength: globalRange.length
                ))
            }

            // 3. Wikilinks `[[Note#Heading|Alias]]`
            for match in wikiLinkRegex.matches(in: item.text, range: fullLineRange) {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                guard !isInsideCode(globalRange) else { continue }
                let inner = lineNS.substring(with: match.range(at: 1))
                let (rawTarget, label) = splitLabel(inner)
                guard !rawTarget.isEmpty else { continue }
                let (pathPart, heading) = splitTargetAndHeading(rawTarget)
                guard !pathPart.isEmpty || heading != nil else { continue }
                links.append(MarkdownParsedLink(
                    rawTarget: rawTarget,
                    targetPathPart: pathPart,
                    headingAnchor: heading,
                    displayLabel: label ?? rawTarget,
                    isWikilink: true,
                    lineNumber: item.lineNumber,
                    snippet: snippet,
                    rangeLocation: globalRange.location,
                    rangeLength: globalRange.length
                ))
            }

            // 4. Standard Markdown links `[text](Note.md#heading)`
            for match in mdLinkRegex.matches(in: item.text, range: fullLineRange) {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                let labelRange = NSRange(location: item.location + match.range(at: 1).location, length: match.range(at: 1).length)
                // Code may be a part of the link's text.
                guard !allIgnored.contains(where: {
                    NSIntersectionRange($0, globalRange).length > 0 && NSIntersectionRange($0, labelRange) != $0
                }) else { continue }
                var label = lineNS.substring(with: match.range(at: 1))
                if label.contains("![") {
                    // A picture is listed by its description.
                    label = label.replacingOccurrences(of: #"!\[([^\[\]]*)\](?:\((?:[^()]|\([^()]*\))*\)|\[[^\[\]]*\])?"#, with: "$1", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                }
                var dest = lineNS.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if dest.hasPrefix("<"), dest.hasSuffix(">"), dest.count >= 2 {
                    dest = String(dest.dropFirst().dropLast())
                }
                if label.isEmpty { label = dest }
                let lower = dest.lowercased()
                if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") || dest.hasPrefix("#") {
                    continue
                }
                let (pathPart, heading) = splitMarkdownDestination(dest)
                guard !pathPart.isEmpty else { continue }
                links.append(MarkdownParsedLink(
                    rawTarget: dest,
                    targetPathPart: pathPart,
                    headingAnchor: heading,
                    displayLabel: label,
                    isWikilink: false,
                    lineNumber: item.lineNumber,
                    snippet: snippet,
                    rangeLocation: globalRange.location,
                    rangeLength: globalRange.length
                ))
            }

            // 5. The address of a reference link, and links and pictures written in HTML
            func add(_ dest: String, label: String, range: NSRange) {
                guard schemeRegex.firstMatch(in: dest, range: NSRange(location: 0, length: (dest as NSString).length)) == nil else { return }
                let (pathPart, heading) = splitMarkdownDestination(dest)
                guard !pathPart.isEmpty else { return }
                links.append(MarkdownParsedLink(
                    rawTarget: dest, targetPathPart: pathPart, headingAnchor: heading, displayLabel: label, isWikilink: false,
                    lineNumber: item.lineNumber, snippet: snippet, rangeLocation: item.location + range.location, rangeLength: range.length
                ))
            }
            if let match = definitionRegex.firstMatch(in: item.text, range: fullLineRange) {
                let written = lineNS.substring(with: match.range(at: 2)), isAngled = written.hasPrefix("<")
                // `[TODO]: fix` is more likely a remark than the address of a note.
                if isAngled || written.contains(".") || written.contains("/") {
                    add(isAngled ? String(written.dropFirst().dropLast()) : written, label: lineNS.substring(with: match.range(at: 1)), range: match.range)
                }
            }
            for match in item.text.contains("<") ? htmlAddressRegex.matches(in: item.text, range: fullLineRange) : [] {
                let globalRange = NSRange(location: item.location + match.range.location, length: match.range.length)
                guard !isInsideCode(globalRange) else { continue }
                let dest = lineNS.substring(with: htmlAddress(of: match)).replacingOccurrences(of: "&amp;", with: "&")
                    .trimmingCharacters(in: .whitespaces)
                if lineNS.substring(with: match.range(at: 1)).lowercased() == "a" {
                    let rest = lineNS.substring(from: match.range.upperBound)
                    let text = rest.range(of: "</a>", options: .caseInsensitive).map { rest[..<$0.lowerBound] } ?? ""
                    let label = text.replacingOccurrences(of: "<[^<>]*>", with: "", options: .regularExpression)
                    add(dest, label: label.isEmpty ? dest : label, range: match.range)
                } else if !dest.isEmpty, schemeRegex.firstMatch(in: dest, range: NSRange(location: 0, length: (dest as NSString).length)) == nil {
                    images.append(MarkdownParsedImage(
                        rawSyntax: lineNS.substring(with: match.range), destination: dest, altText: "", isWikilink: false, isRemote: false,
                        lineNumber: item.lineNumber, rangeLocation: globalRange.location, rangeLength: globalRange.length
                    ))
                }
            }
        }

        return MarkdownDocumentParseResult(
            tasks: tasks,
            links: links,
            images: images,
            headings: headings,
            tags: frontMatterValues(["tags", "tag"], in: candidateLines) + tags,
            aliases: frontMatterValues(["aliases", "alias"], in: candidateLines).map(\.name),
            codeBlockRanges: allIgnored
        )
    }

    /// `tags: [a, b]`, `tags: a, b` and the one-per-line form at the very top of a note.
    private static func frontMatterValues(_ keys: Set<String>, in lines: [(lineNumber: Int, location: Int, text: String)]) -> [MarkdownParsedTag] {
        guard let first = lines.first, first.lineNumber == 1, first.text.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.text.trimmingCharacters(in: .whitespaces) == "---" }) else { return [] }
        var tags: [MarkdownParsedTag] = []
        var inList = false
        for line in lines[1..<end] {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            var values: [Substring] = []
            if inList, trimmed.hasPrefix("- ") {
                values = [trimmed.dropFirst(2)]
            } else if let colon = trimmed.firstIndex(of: ":"), keys.contains(trimmed[..<colon].lowercased()) {
                let rest = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                values = rest.split(separator: ",")[...].map { $0 }
                inList = rest.isEmpty
            } else {
                inList = false
            }
            for value in values {
                let name = value.trimmingCharacters(in: CharacterSet(charactersIn: " \"'#"))
                guard !name.isEmpty else { continue }
                let found = (line.text as NSString).range(of: name)
                tags.append(MarkdownParsedTag(
                    name: name, lineNumber: line.lineNumber, snippet: trimmed,
                    rangeLocation: line.location + found.location, rangeLength: found.length
                ))
            }
        }
        return tags
    }

    private static func parseTask(_ line: String, lineNumber: Int, location: Int) -> MarkdownTaskInfo? {
        let start = line.drop(while: \.isWhitespace)
        guard start.hasPrefix("- [") || start.hasPrefix("* [") || start.hasPrefix("+ ["),
              let first = start.dropFirst(3).first else { return nil }
        // `- []` is a box too, with nothing between its brackets yet.
        let marker = first == "]" ? "" : String(first)
        guard ["", " ", "x", "X"].contains(marker), start.dropFirst(3 + marker.count).hasPrefix("] ") else { return nil }
        return MarkdownTaskInfo(
            title: start.dropFirst(5 + marker.count).trimmingCharacters(in: .whitespaces), marker: marker,
            markerLocation: location + start.startIndex.utf16Offset(in: line) + 3, lineNumber: lineNumber
        )
    }

    /// Without what the reading view hides: `%%comments%%` and the `^id` that names a block.
    private static func readableTitle(_ text: String) -> String {
        guard text.contains("^") || text.contains("%%") else { return text }
        return text.replacingOccurrences(of: "%%.*?%%", with: "", options: .regularExpression)
            .replacingOccurrences(of: MarkdownExcerpt.blockIDPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func parseHeading(line: String, lineNumber: Int, location: Int) -> MarkdownHeadingInfo? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first?.isWhitespace == true else { return nil }
        let title = headingTitle(readableTitle(rest.trimmingCharacters(in: .whitespaces)))
        guard !title.isEmpty else { return nil }
        return MarkdownHeadingInfo(
            level: hashes,
            title: title,
            slug: headingSlug(title),
            lineNumber: lineNumber,
            characterLocation: location
        )
    }

    private static func splitTargetAndHeading(_ raw: String) -> (String, String?) {
        if let hashIndex = raw.firstIndex(of: "#") {
            let path = String(raw[..<hashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = String(raw[raw.index(after: hashIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (path, heading.isEmpty ? nil : heading)
        }
        return (raw, nil)
    }

    private static func parseAltAndWidth(_ rawAlt: String) -> (String, Double?) {
        if let pipeIndex = rawAlt.lastIndex(of: "|") {
            let suffix = String(rawAlt[rawAlt.index(after: pipeIndex)...])
            if let width = parseWidth(suffix) {
                let alt = String(rawAlt[..<pipeIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                return (alt, width)
            }
        }
        return (rawAlt, nil)
    }

    private static func parseWidth(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value > 0, value <= 10_000 else { return nil }
        return value
    }
}

public extension WorkspaceLinkParser {
    // Split before decoding so %23 in a filename cannot become a fragment delimiter.
    static func splitMarkdownDestination(_ target: String) -> (pathPart: String, anchor: String?) {
        let (path, anchor) = splitTargetAndAnchor(target)
        return (path.removingPercentEncoding ?? path, anchor?.removingPercentEncoding ?? anchor)
    }

    static func splitTargetAndAnchor(_ rawTarget: String) -> (pathPart: String, anchor: String?) {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = trimmed.firstIndex(of: "#") {
            let p = String(trimmed[..<hash]).trimmingCharacters(in: .whitespacesAndNewlines)
            let h = String(trimmed[trimmed.index(after: hash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (p, h.isEmpty ? nil : h)
        }
        return (trimmed, nil)
    }
}
