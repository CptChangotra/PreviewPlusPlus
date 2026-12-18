import Foundation
import Observation

private struct PersistedLinkIndexSnapshot: Codable, Sendable {
    let rootPath: String
    let entriesByPath: [String: IndexedFileEntry]
}

@MainActor
@Observable
public final class WorkspaceLinkIndex {
    public let rootURL: URL
    public private(set) var entriesByPath: [String: IndexedFileEntry] = [:] {
        didSet { cachedResolver = nil }
    }
    public private(set) var ambiguousLog: [String: [URL]] = [:]
    public private(set) var isIndexing = false
    public private(set) var indexedFileCount = 0
    public private(set) var totalFileCount = 0
    public private(set) var didClearCacheRebuild = false
    public private(set) var indexRevision = 0

    public var indexingProgress: Double {
        totalFileCount > 0 ? min(1.0, Double(indexedFileCount) / Double(totalFileCount)) : 0
    }

    private let cacheFileURL: URL
    @ObservationIgnored private var cachedResolver: WorkspaceLinkResolverSnapshot?
    @ObservationIgnored private var buildTask: Task<Void, Never>?
    @ObservationIgnored private var cacheLoadTask: Task<[String: IndexedFileEntry], Never>?

    public init(workspaceID: UUID, rootURL: URL, cacheDirectoryURL: URL? = nil) {
        let canonicalRoot = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        self.rootURL = canonicalRoot
        let baseCache = cacheDirectoryURL
            ?? WorkspaceStore.defaultDatabaseURL().deletingLastPathComponent().appendingPathComponent("LinkIndex", isDirectory: true)
        self.cacheFileURL = baseCache.appendingPathComponent("\(workspaceID.uuidString).json")
        let cacheURL = self.cacheFileURL
        let rootPath = canonicalRoot.path
        self.cacheLoadTask = Task.detached(priority: .utility) {
            Self.loadCache(at: cacheURL, matchingRootPath: rootPath)
        }
    }

    public func stop() {
        buildTask?.cancel()
        buildTask = nil
        cacheLoadTask?.cancel()
        cacheLoadTask = nil
    }

    /// Rebuilds/verifies the workspace index off the main thread without blocking UI.
    public func scheduleRebuild(ignoreExistingCache: Bool = false) {
        buildTask?.cancel()
        isIndexing = true
        indexedFileCount = 0
        totalFileCount = 0
        didClearCacheRebuild = ignoreExistingCache
        let root = rootURL
        let cacheURL = cacheFileURL
        let onProgress: @Sendable (Int, Int) -> Void = { [weak self] completed, total in
            Task { @MainActor in
                guard let self, self.isIndexing else { return }
                self.indexedFileCount = completed
                self.totalFileCount = total
            }
        }
        buildTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let cacheLoadTask = self.cacheLoadTask {
                let cachedEntries = await cacheLoadTask.value
                guard !Task.isCancelled else { return }
                self.cacheLoadTask = nil
                if !ignoreExistingCache, self.indexRevision == 0, self.entriesByPath.isEmpty {
                    self.entriesByPath = cachedEntries
                    self.recomputeAmbiguityLog()
                }
            }
            guard !Task.isCancelled else { return }
            let existing = ignoreExistingCache ? [:] : self.entriesByPath
            let rebuilt = await Task.detached(priority: .utility) {
                Self.scanWorkspace(root: root, existingCache: existing, cacheURL: cacheURL, onProgress: onProgress)
            }.value
            guard !Task.isCancelled else { return }
            self.entriesByPath = rebuilt
            self.recomputeAmbiguityLog()
            self.indexedFileCount = rebuilt.count
            self.totalFileCount = rebuilt.count
            self.isIndexing = false
            self.didClearCacheRebuild = false
            self.indexRevision += 1
        }
    }

    /// Detects if the persisted LinkIndex cache was deleted externally and triggers a fresh reindex,
    /// or schedules an incremental reconciliation scan otherwise.
    /// Returns `true` when a cleared cache triggered a full reindex.
    @discardableResult
    public func detectCacheClearedAndReindexIfNeeded() -> Bool {
        if !FileManager.default.fileExists(atPath: cacheFileURL.path) {
            entriesByPath = [:]
            ambiguousLog = [:]
            indexRevision += 1
            scheduleRebuild(ignoreExistingCache: true)
            return true
        } else {
            scheduleRebuild()
            return false
        }
    }

    /// Synchronously builds the workspace index (useful for deterministic unit tests).
    public func rebuildSynchronously() {
        buildTask?.cancel()
        buildTask = nil
        cacheLoadTask?.cancel()
        cacheLoadTask = nil
        let rebuilt = Self.scanWorkspace(root: rootURL, existingCache: entriesByPath, cacheURL: cacheFileURL)
        entriesByPath = rebuilt
        recomputeAmbiguityLog()
        indexedFileCount = rebuilt.count
        totalFileCount = rebuilt.count
        isIndexing = false
        didClearCacheRebuild = false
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
        // Observe the current entries even when the lookup tables can be reused.
        let entries = entriesByPath
        if let cachedResolver { return cachedResolver }
        let resolver = WorkspaceLinkResolverSnapshot(rootURL: rootURL, entriesByPath: entries)
        cachedResolver = resolver
        return resolver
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
        let resolver = resolverSnapshot()
        var mentions: [BacklinkMention] = []
        for entry in resolver.entriesByPath.values where entry.kind == .markdown {
            let sourceURL = URL(fileURLWithPath: entry.path)
            guard sourceURL != canonicalTarget else { continue }
            for link in entry.outgoingLinks {
                if case .resolved(let resolved, _, _, _) = resolver.resolveLink(rawTarget: link.rawTarget, isWikilink: link.isWikilink, from: sourceURL),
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

    nonisolated private static func loadCache(
        at cacheFileURL: URL,
        matchingRootPath rootPath: String
    ) -> [String: IndexedFileEntry] {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let snapshot = try? JSONDecoder().decode(PersistedLinkIndexSnapshot.self, from: data),
              snapshot.rootPath == rootPath else {
            return [:]
        }
        return snapshot.entriesByPath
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
        cacheURL: URL,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) -> [String: IndexedFileEntry] {
        let fm = FileManager.default
        let cacheExists = fm.fileExists(atPath: cacheURL.path)
        let effectiveCache = cacheExists ? existingCache : [:]
        var results: [String: IndexedFileEntry] = [:]
        var candidates: [(url: URL, mtime: TimeInterval)] = []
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
                if values?.isDirectory == true && canonical.pathExtension.lowercased() != "epub" {
                    if let resID = values?.fileResourceIdentifier as? NSObject,
                       let data = try? NSKeyedArchiver.archivedData(withRootObject: resID, requiringSecureCoding: false) {
                        guard visitedDirectories.insert(data).inserted else { continue }
                    }
                    walk(canonical)
                } else {
                    let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                    candidates.append((canonical, mtime))
                }
            }
        }

        walk(root)
        let total = candidates.count
        onProgress?(0, total)
        for (idx, candidate) in candidates.enumerated() {
            if let cached = effectiveCache[candidate.url.path], abs(cached.mtime - candidate.mtime) < 0.001 {
                results[candidate.url.path] = cached
            } else if let entry = indexSingleFile(candidate.url, relativeTo: root) {
                results[candidate.url.path] = entry
            }
            if (idx + 1).isMultiple(of: 16) || idx + 1 == total {
                onProgress?(idx + 1, total)
            }
        }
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
