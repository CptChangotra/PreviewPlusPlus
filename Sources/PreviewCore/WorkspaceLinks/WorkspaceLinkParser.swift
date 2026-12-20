import Foundation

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
    public let codeBlockRanges: [NSRange]
}

// MARK: - Link & Image Parser (Fenced/Indented/Inline Code Excluded)

public enum WorkspaceLinkParser {
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private static let wikiEmbedRegex = try! NSRegularExpression(pattern: #"!\[\[([^\[\]\n]+)\]\]"#)
    private static let wikiLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[\[([^\[\]\n]+)\]\]"#)
    private static let mdImageRegex = try! NSRegularExpression(pattern: #"!\[([^\[\]\n]*)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)\)"#)
    private static let mdLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[([^\[\]\n]+)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)\)"#)

    /// The same pattern the editor styles, so every tag that looks like one can be found.
    public static let tagPattern = #"(?<!\S)#([A-Za-z][A-Za-z0-9_/-]*)"#
    private static let tagRegex = try! NSRegularExpression(pattern: tagPattern)

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "svg", "tiff", "tif", "bmp"
    ]

    public static func isImageExtension(_ ext: String) -> Bool {
        imageExtensions.contains(ext.lowercased())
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
            return MarkdownDocumentParseResult(tasks: [], links: [], images: [], headings: [], tags: [], codeBlockRanges: [])
        }

        var codeRanges: [NSRange] = []
        var headings: [MarkdownHeadingInfo] = []
        var headingCounts: [String: Int] = [:]
        var tasks: [MarkdownTaskInfo] = []
        var candidateLines: [(lineNumber: Int, location: Int, text: String)] = []

        var fenceMarker: Character?
        var fenceLength = 0
        var fenceStartLocation: Int?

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
            let trimmed = line.trimmingCharacters(in: .whitespaces)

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
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"),
                      let first = trimmed.first {
                let runLength = trimmed.prefix { $0 == first }.count
                let rest = trimmed.dropFirst(runLength)
                if runLength >= 3 && (first != "`" || !rest.contains("`")) {
                    fenceMarker = first
                    fenceLength = runLength
                    fenceStartLocation = lineRange.location
                } else {
                    if !outlineOnly { candidateLines.append((lineNumber, contentRange.location, line)) }
                }
            } else if line.hasPrefix("    ") || line.hasPrefix("\t") {
                codeRanges.append(contentRange)
            } else {
                if !outlineOnly { candidateLines.append((lineNumber, contentRange.location, line)) }
                if let heading = parseHeading(line: line, lineNumber: lineNumber, location: contentRange.location) {
                    // Match the duplicate IDs emitted by the Markdown preview.
                    let occurrence = headingCounts[heading.slug, default: 0]
                    headingCounts[heading.slug] = occurrence + 1
                    headings.append(occurrence == 0 ? heading : MarkdownHeadingInfo(
                        level: heading.level, title: heading.title, slug: "\(heading.slug)-\(occurrence)",
                        lineNumber: lineNumber, characterLocation: contentRange.location
                    ))
                } else if let task = parseTask(line, lineNumber: lineNumber, location: contentRange.location) {
                    tasks.append(task)
                }
            }

            offset = lineRange.upperBound
            lineNumber += 1
        }
        if let start = fenceStartLocation {
            codeRanges.append(NSRange(location: start, length: totalLength - start))
        }

        if outlineOnly {
            return MarkdownDocumentParseResult(tasks: tasks, links: [], images: [], headings: headings, tags: [], codeBlockRanges: codeRanges)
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

            for match in tagRegex.matches(in: item.text, range: fullLineRange) {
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
                let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                let rawTarget = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawTarget.isEmpty else { continue }
                let ext = (rawTarget as NSString).pathExtension.lowercased()
                guard isImageExtension(ext) else { continue }
                let widthPt = parts.count > 1 ? parseWidth(String(parts[1])) : nil
                let alt = parts.count > 1 && widthPt == nil
                    ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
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
                let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                let rawTarget = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawTarget.isEmpty else { continue }
                let (pathPart, heading) = splitTargetAndHeading(rawTarget)
                if let heading, heading.hasPrefix("^") { continue } // Block ref non-goal
                guard !pathPart.isEmpty || heading != nil else { continue }
                let label = parts.count > 1
                    ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                    : rawTarget
                links.append(MarkdownParsedLink(
                    rawTarget: rawTarget,
                    targetPathPart: pathPart,
                    headingAnchor: heading,
                    displayLabel: label,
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
                guard !isInsideCode(globalRange) else { continue }
                let label = lineNS.substring(with: match.range(at: 1))
                var dest = lineNS.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if dest.hasPrefix("<"), dest.hasSuffix(">"), dest.count >= 2 {
                    dest = String(dest.dropFirst().dropLast())
                }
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
        }

        return MarkdownDocumentParseResult(
            tasks: tasks,
            links: links,
            images: images,
            headings: headings,
            tags: frontMatterTags(in: candidateLines) + tags,
            codeBlockRanges: allIgnored
        )
    }

    /// `tags: [a, b]`, `tags: a, b` and the one-per-line form at the very top of a note.
    private static func frontMatterTags(in lines: [(lineNumber: Int, location: Int, text: String)]) -> [MarkdownParsedTag] {
        guard let first = lines.first, first.lineNumber == 1, first.text.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.text.trimmingCharacters(in: .whitespaces) == "---" }) else { return [] }
        var tags: [MarkdownParsedTag] = []
        var inList = false
        for line in lines[1..<end] {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            var values: [Substring] = []
            if inList, trimmed.hasPrefix("- ") {
                values = [trimmed.dropFirst(2)]
            } else if let colon = trimmed.firstIndex(of: ":"), ["tags", "tag"].contains(trimmed[..<colon].lowercased()) {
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
              let marker = start.dropFirst(3).first, marker == " " || marker == "x" || marker == "X",
              start.dropFirst(4).hasPrefix("] ") else { return nil }
        return MarkdownTaskInfo(
            title: start.dropFirst(6).trimmingCharacters(in: .whitespaces), marker: String(marker),
            markerLocation: location + start.startIndex.utf16Offset(in: line) + 3, lineNumber: lineNumber
        )
    }

    private static func parseHeading(line: String, lineNumber: Int, location: Int) -> MarkdownHeadingInfo? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first?.isWhitespace == true else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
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
