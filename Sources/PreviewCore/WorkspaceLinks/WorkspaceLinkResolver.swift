import Foundation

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
    public let tags: [MarkdownParsedTag]
    public let aliases: [String]

    /// The same file at another path. Its links and headings are kept.
    func moved(to path: String, relativePath: String) -> IndexedFileEntry {
        let url = URL(fileURLWithPath: path)
        return IndexedFileEntry(
            path: path, relativePath: relativePath, fileName: url.lastPathComponent,
            stem: url.deletingPathExtension().lastPathComponent, kind: DocumentKind.detect(for: url), mtime: mtime,
            outgoingLinks: outgoingLinks, embeddedImageDestinations: embeddedImageDestinations, headings: headings, tags: tags, aliases: aliases
        )
    }

    /// Every use of `tag` in this file. Case is ignored, and `#project` also finds `#project/app`.
    public func mentions(ofTag tag: String) -> [BacklinkMention] {
        Self.mentions(ofTag: tag, in: tags, path: path, relativePath: relativePath)
    }

    public static func mentions(
        ofTag tag: String, in tags: [MarkdownParsedTag], path: String, relativePath: String
    ) -> [BacklinkMention] {
        let wanted = tag.lowercased()
        let source = URL(fileURLWithPath: path)
        var lines = Set<Int>()
        return tags.compactMap { found in
            let name = found.name.lowercased()
            // Twice on one line is still one place to go.
            guard name == wanted || name.hasPrefix(wanted + "/"), lines.insert(found.lineNumber).inserted else { return nil }
            return BacklinkMention(
                sourceURL: source, sourceTitle: source.deletingPathExtension().lastPathComponent, relativePath: relativePath,
                lineNumber: found.lineNumber, snippet: found.snippet, headingAnchor: nil, rangeLocation: found.rangeLocation
            )
        }
    }
}

/// Thread-safe immutable snapshot used for off-main-thread Markdown link & image rendering.
public struct WorkspaceLinkResolverSnapshot: Sendable {
    public let rootURL: URL
    public let entriesByPath: [String: IndexedFileEntry]
    /// Added by the session, because workspaces that share a folder share an index but not their Pods.
    public var pods: [WorkspacePod] = []

    private let entriesByFilename: [String: [IndexedFileEntry]]
    private let entriesByExtensionlessTarget: [String: [IndexedFileEntry]]
    private let entriesByUntaggedFilename: [String: [IndexedFileEntry]]
    private let entriesByUntaggedStem: [String: [IndexedFileEntry]]
    private let entriesByFoldedPath: [String: IndexedFileEntry]
    private let entriesByAlias: [String: [IndexedFileEntry]]
    /// Files are looked up as if these moves had not happened. Empty except while links are updated.
    private let undoneMoves: WorkspaceMoveHistory

    public init(rootURL: URL, entriesByPath: [String: IndexedFileEntry]) {
        self.init(rootURL: rootURL, entriesByPath: entriesByPath, undoneMoves: WorkspaceMoveHistory())
    }

    private init(rootURL: URL, entriesByPath: [String: IndexedFileEntry], undoneMoves: WorkspaceMoveHistory) {
        self.undoneMoves = undoneMoves
        self.rootURL = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        self.entriesByPath = entriesByPath

        var filenames: [String: [IndexedFileEntry]] = [:]
        var extensionlessTargets: [String: [IndexedFileEntry]] = [:]
        var untaggedFilenames: [String: [IndexedFileEntry]] = [:]
        var untaggedStems: [String: [IndexedFileEntry]] = [:]
        var foldedPaths: [String: IndexedFileEntry] = [:]
        var aliases: [String: [IndexedFileEntry]] = [:]
        for entry in entriesByPath.values {
            let pathKey = Self.lookupKey(entry.path)
            if foldedPaths[pathKey] == nil { foldedPaths[pathKey] = entry }

            guard entry.kind != .graph else { continue }
            for alias in Set(entry.aliases.map(Self.lookupKey)) { aliases[alias, default: []].append(entry) }
            let filenameKey = Self.lookupKey(entry.fileName)
            filenames[filenameKey, default: []].append(entry)
            let extensionlessKey = entry.kind == .markdown ? Self.lookupKey(entry.stem) : filenameKey
            extensionlessTargets[extensionlessKey, default: []].append(entry)

            let untagged = DocumentTag.removingSuffix(fromFileName: entry.fileName)
            guard untagged != entry.fileName else { continue }
            untaggedFilenames[Self.lookupKey(untagged), default: []].append(entry)
            if entry.kind == .markdown {
                untaggedStems[Self.lookupKey((untagged as NSString).deletingPathExtension), default: []].append(entry)
            }
        }
        entriesByFilename = filenames
        entriesByExtensionlessTarget = extensionlessTargets
        entriesByUntaggedFilename = untaggedFilenames
        entriesByUntaggedStem = untaggedStems
        entriesByFoldedPath = foldedPaths
        entriesByAlias = aliases
    }

    private static func lookupKey(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The workspace as it was before `history`, for finding what a link used to open.
    func undoing(_ history: WorkspaceMoveHistory) -> WorkspaceLinkResolverSnapshot {
        var entries: [String: IndexedFileEntry] = [:]
        for (path, entry) in entriesByPath {
            let original = history.original(path)
            entries[original] = original == path ? entry : entry.moved(to: original, relativePath: Self.relativePath(original, in: rootURL))
        }
        return WorkspaceLinkResolverSnapshot(rootURL: rootURL, entriesByPath: entries, undoneMoves: history)
    }

    /// Whether another file could be meant by a link that gives only this file's name.
    func sharesName(_ entry: IndexedFileEntry) -> Bool {
        let name = DocumentTag.removingSuffix(fromFileName: entry.fileName)
        let short = entry.kind == .markdown ? (name as NSString).deletingPathExtension : name
        return [entry.fileName, name].contains { matches($0, hasExtension: true).count > 1 }
            || [entry.stem, short].contains { matches($0, hasExtension: false).count > 1 }
    }

    /// An exact name wins. Otherwise `[[Note]]` also finds `Note #todo.md`, because tagging renames the file.
    private func matches(_ name: String, hasExtension: Bool) -> [IndexedFileEntry] {
        let key = Self.lookupKey(name)
        // `[[Node.js]]` and `[[Release 1.2]]` can be notes with a dot in their name.
        return (hasExtension ? entriesByFilename[key] : nil) ?? entriesByExtensionlessTarget[key]
            ?? (hasExtension ? entriesByUntaggedFilename[key] : nil) ?? entriesByUntaggedStem[key] ?? []
    }

    private func fileExists(_ path: String, allowsFolder: Bool = true) -> Bool {
        let current = undoneMoves.current(path)
        if current == path, undoneMoves.original(path) != path { return false }
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: current, isDirectory: &isFolder) && (allowsFolder || !isFolder.boolValue)
    }

    static func relativePath(_ path: String, in root: URL) -> String {
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : (path as NSString).lastPathComponent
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
        return pods.lazy.compactMap { $0.path(for: fileURL) }.first ?? fileURL.lastPathComponent
    }

    public func resolveLink(rawTarget: String, isWikilink: Bool, from sourceURL: URL) -> LinkResolutionOutcome {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .unresolved(targetName: rawTarget, headingAnchor: nil)
        }

        let (pathPart, heading) = isWikilink
            ? WorkspaceLinkParser.splitTargetAndAnchor(trimmed)
            : WorkspaceLinkParser.splitMarkdownDestination(trimmed)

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

        // A root-relative citation must never fall back to a different file with the same name.
        if !isWikilink, normalizedQuery.hasPrefix("/") {
            let path = String(normalizedQuery.dropFirst())
            // The workspace's own file wins, so adding a Pod never changes where an existing link goes.
            guard let exact = resolveExactRelative(path, sourceDir: rootURL, allowWorkspaceRoot: false)
                ?? WorkspacePod.file(at: path, in: pods) else {
                return .unresolved(targetName: pathPart, headingAnchor: heading)
            }
            return .resolved(url: exact, headingAnchor: heading, isAmbiguous: false, ambiguousCandidates: [])
        }

        if let exact = resolveExactRelative(normalizedQuery, sourceDir: sourceDir, allowWorkspaceRoot: isWikilink) {
            return .resolved(url: exact, headingAnchor: heading, isAmbiguous: false, ambiguousCandidates: [])
        }

        let hasExtension = !(normalizedQuery as NSString).pathExtension.isEmpty
        // A cached target may have been replaced by a symlink since the previous scan.
        // A file's own name always wins over another note's alias.
        let named = matches(normalizedQuery, hasExtension: hasExtension)
        let matches = (named.isEmpty && isWikilink ? entriesByAlias[Self.lookupKey(normalizedQuery)] ?? [] : named).filter {
            WorkspaceScopeGate.isInsideWorkspace(fileURL: URL(fileURLWithPath: $0.path), workspaceRootURL: rootURL)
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
                  fileExists(candidate.path) else {
                return caseInsensitiveMatch(at: candidate)
            }
            return candidate
        }

        switch resolveLink(rawTarget: decoded, isWikilink: true, from: sourceURL) {
        case .resolved(let url, _, _, _):
            guard WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: rootURL),
                  fileExists(url.path) else { return nil }
            return url
        case .unresolved:
            return nil
        }
    }

    private func resolveExactRelative(_ query: String, sourceDir: URL, allowWorkspaceRoot: Bool) -> URL? {
        let candidatesBase: [URL] = allowWorkspaceRoot ? [sourceDir, rootURL] : [sourceDir]
        let queries = query.lowercased().hasSuffix(".md") ? [query] : [query, "\(query).md"]

        for base in candidatesBase {
            for candidateQuery in queries {
                let direct = WorkspaceScopeGate.resolveCanonicalURL(base.appendingPathComponent(candidateQuery))
                guard WorkspaceScopeGate.isInsideWorkspace(fileURL: direct, workspaceRootURL: rootURL) else { continue }
                // `[[Projects]]` means the note, also when a folder has the same name.
                if fileExists(direct.path, allowsFolder: !allowWorkspaceRoot) {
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
        let normalizedTarget = Self.lookupKey(candidate.path)
        if let entry = entriesByFoldedPath[normalizedTarget],
           fileExists(entry.path),
           WorkspaceScopeGate.isInsideWorkspace(fileURL: URL(fileURLWithPath: entry.path), workspaceRootURL: rootURL) {
            return URL(fileURLWithPath: entry.path)
        }
        return nil
    }
}
