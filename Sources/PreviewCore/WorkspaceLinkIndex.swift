import Foundation
import Observation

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

public struct MarkdownDocumentParseResult: Sendable {
    public let links: [MarkdownParsedLink]
    public let images: [MarkdownParsedImage]
    public let headings: [MarkdownHeadingInfo]
    public let codeBlockRanges: [NSRange]
}

// MARK: - Link & Image Parser (Fenced/Indented/Inline Code Excluded)

public enum WorkspaceLinkParser {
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
    public static func parse(markdown: String) -> MarkdownDocumentParseResult {
        let ns = markdown as NSString
        let totalLength = ns.length
        guard totalLength > 0 else {
            return MarkdownDocumentParseResult(links: [], images: [], headings: [], codeBlockRanges: [])
        }

        var codeRanges: [NSRange] = []
        var headings: [MarkdownHeadingInfo] = []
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
                    candidateLines.append((lineNumber, contentRange.location, line))
                }
            } else if line.hasPrefix("    ") || line.hasPrefix("\t") {
                codeRanges.append(contentRange)
            } else {
                candidateLines.append((lineNumber, contentRange.location, line))
                if let heading = parseHeading(line: line, lineNumber: lineNumber, location: contentRange.location) {
                    headings.append(heading)
                }
            }

            offset = lineRange.upperBound
            lineNumber += 1
        }
        if let start = fenceStartLocation {
            codeRanges.append(NSRange(location: start, length: totalLength - start))
        }

        // Inline backtick code spans per candidate line
        var inlineCodeRanges: [NSRange] = []
        let inlineCodeRegex = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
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

        let wikiEmbedRegex = try! NSRegularExpression(pattern: #"!\[\[([^\[\]\n]+)\]\]"#)
        let wikiLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[\[([^\[\]\n]+)\]\]"#)
        let mdImageRegex = try! NSRegularExpression(pattern: #"!\[([^\[\]\n]*)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)\)"#)
        let mdLinkRegex = try! NSRegularExpression(pattern: #"(?<!!)\[([^\[\]\n]+)\]\((<[^<>\n]+>|[^\s\(\)\n]+(?:\([^\s\(\)\n]*\)[^\s\(\)\n]*)*)\)"#)

        var links: [MarkdownParsedLink] = []
        var images: [MarkdownParsedImage] = []

        for item in candidateLines {
            let lineNS = item.text as NSString
            let lineLen = lineNS.length
            let fullLineRange = NSRange(location: 0, length: lineLen)
            let snippet = item.text.trimmingCharacters(in: .whitespacesAndNewlines)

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
                let decodedDest = dest.removingPercentEncoding ?? dest
                let (pathPart, heading) = splitTargetAndHeading(decodedDest)
                guard !pathPart.isEmpty else { continue }
                links.append(MarkdownParsedLink(
                    rawTarget: decodedDest,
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
            links: links,
            images: images,
            headings: headings,
            codeBlockRanges: allIgnored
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

// MARK: - Link Resolution & Index

public enum LinkResolutionOutcome: Equatable, Sendable {
    case resolved(url: URL, headingAnchor: String?, isAmbiguous: Bool, ambiguousCandidates: [URL])
    case unresolved(targetName: String, headingAnchor: String?)
}

public struct BacklinkMention: Identifiable, Equatable, Sendable {
    public var id: String { "\(sourceURL.path):\(lineNumber):\(rangeLocation)" }
    public let sourceURL: URL
    public let sourceTitle: String
    public let relativePath: String
    public let lineNumber: Int
    public let snippet: String
    public let headingAnchor: String?
    public let rangeLocation: Int

    public init(
        sourceURL: URL,
        sourceTitle: String,
        relativePath: String,
        lineNumber: Int,
        snippet: String,
        headingAnchor: String?,
        rangeLocation: Int
    ) {
        self.sourceURL = sourceURL
        self.sourceTitle = sourceTitle
        self.relativePath = relativePath
        self.lineNumber = lineNumber
        self.snippet = snippet
        self.headingAnchor = headingAnchor
        self.rangeLocation = rangeLocation
    }
}

public struct IndexedFileEntry: Codable, Equatable, Sendable {
    public let path: String
    public let relativePath: String
    public let fileName: String
    public let stem: String
    public let kind: DocumentKind
    public let mtime: TimeInterval
    public let outgoingLinks: [MarkdownParsedLink]
    public let embeddedImageDestinations: [String]
    public let headings: [MarkdownHeadingInfo]
}

private struct PersistedLinkIndexSnapshot: Codable, Sendable {
    let rootPath: String
    let entriesByPath: [String: IndexedFileEntry]
}

/// Thread-safe immutable snapshot used for off-main-thread Markdown link & image rendering.
public struct WorkspaceLinkResolverSnapshot: Sendable {
    public let rootURL: URL
    public let entriesByPath: [String: IndexedFileEntry]

    public init(rootURL: URL, entriesByPath: [String: IndexedFileEntry]) {
        self.rootURL = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        self.entriesByPath = entriesByPath
    }

    public func relativePath(for fileURL: URL) -> String {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(fileURL).path
        if let entry = entriesByPath[canonical] {
            return entry.relativePath
        }
        let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        if canonical.hasPrefix(prefix) {
            return String(canonical.dropFirst(prefix.count))
        }
        return fileURL.lastPathComponent
    }

    public func resolveLink(rawTarget: String, isWikilink: Bool, from sourceURL: URL) -> LinkResolutionOutcome {
        let decoded = isWikilink ? rawTarget : (rawTarget.removingPercentEncoding ?? rawTarget)
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .unresolved(targetName: rawTarget, headingAnchor: nil)
        }

        let (pathPart, heading) = WorkspaceLinkParser.splitTargetAndAnchor(trimmed)

        if pathPart.isEmpty {
            return .resolved(
                url: WorkspaceScopeGate.resolveCanonicalURL(sourceURL),
                headingAnchor: heading,
                isAmbiguous: false,
                ambiguousCandidates: []
            )
        }

        let sourceDir = WorkspaceScopeGate.resolveCanonicalURL(sourceURL.deletingLastPathComponent())
        let normalizedQuery = pathPart.precomposedStringWithCanonicalMapping

        if let exact = resolveExactRelative(normalizedQuery, sourceDir: sourceDir, allowWorkspaceRoot: isWikilink) {
            return .resolved(url: exact, headingAnchor: heading, isAmbiguous: false, ambiguousCandidates: [])
        }

        let targetKey = normalizedQuery.lowercased()
        let hasExtension = !((normalizedQuery as NSString).pathExtension.isEmpty)
        let matches = entriesByPath.values.filter { entry in
            guard entry.kind != .unsupported && entry.kind != .graph else { return false }
            if hasExtension {
                return entry.fileName.precomposedStringWithCanonicalMapping.lowercased() == targetKey
            } else {
                if entry.kind == .markdown {
                    return entry.stem.precomposedStringWithCanonicalMapping.lowercased() == targetKey
                }
                return entry.fileName.precomposedStringWithCanonicalMapping.lowercased() == targetKey
            }
        }

        guard !matches.isEmpty else {
            return .unresolved(targetName: pathPart, headingAnchor: heading)
        }

        if matches.count == 1, let single = matches.first {
            return .resolved(url: URL(fileURLWithPath: single.path), headingAnchor: heading, isAmbiguous: false, ambiguousCandidates: [])
        }

        let sourceDirPath = sourceDir.path
        let sorted = matches.sorted { lhs, rhs in
            let lhsInSameFolder = URL(fileURLWithPath: lhs.path).deletingLastPathComponent().path == sourceDirPath
            let rhsInSameFolder = URL(fileURLWithPath: rhs.path).deletingLastPathComponent().path == sourceDirPath
            if lhsInSameFolder != rhsInSameFolder { return lhsInSameFolder }
            if lhs.relativePath.count != rhs.relativePath.count {
                return lhs.relativePath.count < rhs.relativePath.count
            }
            return lhs.relativePath.localizedStandardCompare(rhs.relativePath) == .orderedAscending
        }
        let chosen = URL(fileURLWithPath: sorted[0].path)
        let candidates = sorted.map { URL(fileURLWithPath: $0.path) }
        return .resolved(url: chosen, headingAnchor: heading, isAmbiguous: true, ambiguousCandidates: candidates)
    }

    public func resolveImageURL(destination: String, isWikilink: Bool, from sourceURL: URL) -> URL? {
        let decoded = (destination.removingPercentEncoding ?? destination).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else { return nil }

        if !isWikilink {
            let sourceDir = WorkspaceScopeGate.resolveCanonicalURL(sourceURL.deletingLastPathComponent())
            let candidate = WorkspaceScopeGate.resolveCanonicalURL(URL(fileURLWithPath: decoded, relativeTo: sourceDir))
            guard WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: rootURL),
                  FileManager.default.fileExists(atPath: candidate.path) else {
                return caseInsensitiveMatch(at: candidate)
            }
            return candidate
        }

        switch resolveLink(rawTarget: decoded, isWikilink: true, from: sourceURL) {
        case .resolved(let url, _, _, _):
            guard WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: rootURL),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url
        case .unresolved:
            return nil
        }
    }

    private func resolveExactRelative(_ query: String, sourceDir: URL, allowWorkspaceRoot: Bool) -> URL? {
        let candidatesBase: [URL] = allowWorkspaceRoot ? [sourceDir, rootURL] : [sourceDir]
        let ext = (query as NSString).pathExtension
        let queries = ext.isEmpty ? [query, "\(query).md"] : [query]

        for base in candidatesBase {
            for candidateQuery in queries {
                let direct = WorkspaceScopeGate.resolveCanonicalURL(base.appendingPathComponent(candidateQuery))
                guard WorkspaceScopeGate.isInsideWorkspace(fileURL: direct, workspaceRootURL: rootURL) else { continue }
                if FileManager.default.fileExists(atPath: direct.path) {
                    return direct
                }
                if let ci = caseInsensitiveMatch(at: direct) {
                    return ci
                }
            }
        }
        return nil
    }

    private func caseInsensitiveMatch(at candidate: URL) -> URL? {
        let normalizedTarget = candidate.path.precomposedStringWithCanonicalMapping.lowercased()
        if let entry = entriesByPath.values.first(where: { $0.path.precomposedStringWithCanonicalMapping.lowercased() == normalizedTarget }),
           FileManager.default.fileExists(atPath: entry.path) {
            return URL(fileURLWithPath: entry.path)
        }
        return nil
    }
}

public extension WorkspaceLinkParser {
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

@MainActor
@Observable
public final class WorkspaceLinkIndex {
    public let rootURL: URL
    public private(set) var entriesByPath: [String: IndexedFileEntry] = [:]
    public private(set) var ambiguousLog: [String: [URL]] = [:]
    public private(set) var isIndexing = false
    public private(set) var indexRevision = 0

    private let cacheFileURL: URL
    @ObservationIgnored private var buildTask: Task<Void, Never>?

    public init(workspaceID: UUID, rootURL: URL, cacheDirectoryURL: URL? = nil) {
        let canonicalRoot = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        self.rootURL = canonicalRoot
        let baseCache = cacheDirectoryURL
            ?? WorkspaceStore.defaultDatabaseURL().deletingLastPathComponent().appendingPathComponent("LinkIndex", isDirectory: true)
        self.cacheFileURL = baseCache.appendingPathComponent("\(workspaceID.uuidString).json")
        loadCacheIfMatching()
    }

    public func stop() {
        buildTask?.cancel()
        buildTask = nil
    }

    /// Rebuilds/verifies the workspace index off the main thread without blocking UI.
    public func scheduleRebuild() {
        buildTask?.cancel()
        isIndexing = true
        let root = rootURL
        let existing = entriesByPath
        let cacheURL = cacheFileURL
        buildTask = Task { @MainActor [weak self] in
            let rebuilt = await Task.detached(priority: .utility) {
                Self.scanWorkspace(root: root, existingCache: existing, cacheURL: cacheURL)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.entriesByPath = rebuilt
            self.recomputeAmbiguityLog()
            self.isIndexing = false
            self.indexRevision += 1
        }
    }

    /// Synchronously builds the workspace index (useful for deterministic unit tests).
    public func rebuildSynchronously() {
        let rebuilt = Self.scanWorkspace(root: rootURL, existingCache: entriesByPath, cacheURL: cacheFileURL)
        entriesByPath = rebuilt
        recomputeAmbiguityLog()
        isIndexing = false
        indexRevision += 1
    }

    /// Incrementally parses and updates a single file (e.g., on save, edit, or FSEvent).
    public func updateFile(at fileURL: URL, overrideMarkdownText: String? = nil) {
        guard WorkspaceScopeGate.isInsideWorkspace(fileURL: fileURL, workspaceRootURL: rootURL) else {
            removeFile(at: fileURL)
            return
        }
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(fileURL)
        guard FileManager.default.fileExists(atPath: canonical.path) else {
            removeFile(at: canonical)
            return
        }
        if let entry = Self.indexSingleFile(canonical, relativeTo: rootURL, overrideText: overrideMarkdownText) {
            entriesByPath[canonical.path] = entry
            recomputeAmbiguityLog()
            indexRevision += 1
            saveCacheAsync()
        }
    }

    public func removeFile(at fileURL: URL) {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(fileURL)
        if entriesByPath.removeValue(forKey: canonical.path) != nil {
            recomputeAmbiguityLog()
            indexRevision += 1
            saveCacheAsync()
        }
    }

    public func renameFile(from oldURL: URL, to newURL: URL) {
        removeFile(at: oldURL)
        updateFile(at: newURL)
    }

    public func resolverSnapshot() -> WorkspaceLinkResolverSnapshot {
        WorkspaceLinkResolverSnapshot(rootURL: rootURL, entriesByPath: entriesByPath)
    }

    /// Resolves `[[Note#Heading]]` or `[text](Note.md#heading)` strictly within this workspace.
    public func resolveLink(rawTarget: String, isWikilink: Bool, from sourceURL: URL) -> LinkResolutionOutcome {
        resolverSnapshot().resolveLink(rawTarget: rawTarget, isWikilink: isWikilink, from: sourceURL)
    }

    /// Resolves an inline image path (`![alt](rel)` or `![[img.png]]`), returning `nil` if missing or outside workspace.
    public func resolveImageURL(destination: String, isWikilink: Bool, from sourceURL: URL) -> URL? {
        resolverSnapshot().resolveImageURL(destination: destination, isWikilink: isWikilink, from: sourceURL)
    }

    public func backlinks(for targetURL: URL) -> [BacklinkMention] {
        let canonicalTarget = WorkspaceScopeGate.resolveCanonicalURL(targetURL)
        var mentions: [BacklinkMention] = []
        for entry in entriesByPath.values where entry.kind == .markdown {
            let sourceURL = URL(fileURLWithPath: entry.path)
            guard sourceURL != canonicalTarget else { continue }
            for link in entry.outgoingLinks {
                if case .resolved(let resolved, _, _, _) = resolveLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, from: sourceURL),
                   WorkspaceScopeGate.resolveCanonicalURL(resolved) == canonicalTarget {
                    mentions.append(BacklinkMention(
                        sourceURL: sourceURL,
                        sourceTitle: entry.stem,
                        relativePath: entry.relativePath,
                        lineNumber: link.lineNumber,
                        snippet: link.snippet,
                        headingAnchor: link.headingAnchor,
                        rangeLocation: link.rangeLocation
                    ))
                }
            }
        }
        return mentions.sorted {
            if $0.sourceTitle != $1.sourceTitle {
                return $0.sourceTitle.localizedStandardCompare($1.sourceTitle) == .orderedAscending
            }
            return $0.lineNumber < $1.lineNumber
        }
    }

    public func headingMatch(anchor: String, in noteURL: URL) -> MarkdownHeadingInfo? {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(noteURL)
        guard let entry = entriesByPath[canonical.path] else { return nil }
        let wantedSlug = WorkspaceLinkParser.headingSlug(anchor)
        return entry.headings.first { $0.slug == wantedSlug }
            ?? entry.headings.first { $0.title.localizedCaseInsensitiveCompare(anchor) == .orderedSame }
    }

    // MARK: - Private Helpers

    private func recomputeAmbiguityLog() {
        var buckets: [String: [URL]] = [:]
        for entry in entriesByPath.values where entry.kind == .markdown {
            let key = entry.stem.precomposedStringWithCanonicalMapping.lowercased()
            buckets[key, default: []].append(URL(fileURLWithPath: entry.path))
        }
        ambiguousLog = buckets.filter { $0.value.count > 1 }
    }

    private func loadCacheIfMatching() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let snapshot = try? JSONDecoder().decode(PersistedLinkIndexSnapshot.self, from: data),
              snapshot.rootPath == rootURL.path else {
            return
        }
        self.entriesByPath = snapshot.entriesByPath
        recomputeAmbiguityLog()
    }

    private func saveCacheAsync() {
        let snapshot = PersistedLinkIndexSnapshot(rootPath: rootURL.path, entriesByPath: entriesByPath)
        let targetURL = cacheFileURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    nonisolated private static func scanWorkspace(
        root: URL,
        existingCache: [String: IndexedFileEntry],
        cacheURL: URL
    ) -> [String: IndexedFileEntry] {
        let fm = FileManager.default
        var results: [String: IndexedFileEntry] = [:]
        var visitedDirectories = Set<Data>()
        if let rootID = try? root.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject,
           let idData = try? NSKeyedArchiver.archivedData(withRootObject: rootID, requiringSecureCoding: false) {
            visitedDirectories.insert(idData)
        }

        func walk(_ dir: URL) {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileResourceIdentifierKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for item in children {
                let name = item.lastPathComponent
                if name.hasPrefix(".") { continue }
                let canonical = WorkspaceScopeGate.resolveCanonicalURL(item)
                let values = try? canonical.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileResourceIdentifierKey])
                if values?.isDirectory == true {
                    if let resID = values?.fileResourceIdentifier as? NSObject,
                       let data = try? NSKeyedArchiver.archivedData(withRootObject: resID, requiringSecureCoding: false) {
                        guard visitedDirectories.insert(data).inserted else { continue }
                    }
                    walk(canonical)
                } else {
                    let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                    if let cached = existingCache[canonical.path], abs(cached.mtime - mtime) < 0.001 {
                        results[canonical.path] = cached
                    } else if let entry = indexSingleFile(canonical, relativeTo: root) {
                        results[canonical.path] = entry
                    }
                }
            }
        }

        walk(root)
        try? fm.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(PersistedLinkIndexSnapshot(rootPath: root.path, entriesByPath: results)) {
            try? data.write(to: cacheURL, options: .atomic)
        }
        return results
    }

    nonisolated private static func indexSingleFile(
        _ fileURL: URL,
        relativeTo root: URL,
        overrideText: String? = nil
    ) -> IndexedFileEntry? {
        let kind = DocumentKind.detect(for: fileURL)
        guard kind != .unsupported && kind != .graph else { return nil }
        let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let rootPath = root.path
        let rel = fileURL.path.hasPrefix(rootPath + "/")
            ? String(fileURL.path.dropFirst(rootPath.count + 1))
            : fileURL.lastPathComponent

        var links: [MarkdownParsedLink] = []
        var imageDestinations: [String] = []
        var headings: [MarkdownHeadingInfo] = []
        if kind == .markdown {
            if let text = overrideText ?? (try? String(contentsOf: fileURL, encoding: .utf8)) {
                let parsed = WorkspaceLinkParser.parse(markdown: text)
                links = parsed.links
                imageDestinations = parsed.images.filter { !$0.isRemote }.map(\.destination)
                headings = parsed.headings
            }
        }
        return IndexedFileEntry(
            path: fileURL.path,
            relativePath: rel,
            fileName: fileURL.lastPathComponent,
            stem: fileURL.deletingPathExtension().lastPathComponent,
            kind: kind,
            mtime: mtime,
            outgoingLinks: links,
            embeddedImageDestinations: imageDestinations,
            headings: headings
        )
    }
}
