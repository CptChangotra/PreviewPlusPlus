import Foundation
import Observation

private struct PersistedLinkIndexSnapshot: Codable, Sendable {
    // 1 held decoded destinations and could include out-of-root symlinks. 2 had no tags.
    // 3 missed links in nested lists and tables, and PDFs shown in notes.
    // 4 had no aliases, block links or embedded notes, and only tags in plain English letters.
    // 5 missed links with a title, and kept the closing marks of `## Title ##`.
    // 6 missed the addresses of reference links, links and pictures written in HTML, and links with code or a picture in their text.
    static let currentFormat = 7
    var formatVersion = currentFormat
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
    @ObservationIgnored private var cacheSaveTask: Task<Void, Never>?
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
        isIndexing = false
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
                if !ignoreExistingCache, self.indexRevision == 0, self.entriesByPath.isEmpty, !cachedEntries.isEmpty {
                    self.entriesByPath = cachedEntries
                    self.recomputeAmbiguityLog()
                    self.indexRevision += 1
                }
            }
            guard !Task.isCancelled else { return }
            let existing = self.entriesByPath
            let startRevision = self.indexRevision
            let worker = Task.detached(priority: .utility) {
                Self.scanWorkspace(root: root, existingCache: existing, cacheURL: cacheURL,
                                   ignoreExistingCache: ignoreExistingCache, onProgress: onProgress)
            }
            let rebuilt = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            guard startRevision == self.indexRevision else {
                // A save landed during the scan. Verify against the newer snapshot.
                self.scheduleRebuild()
                return
            }
            self.finishScan(rebuilt)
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
        finishScan(rebuilt)
    }

    private func finishScan(_ changes: [String: IndexedFileEntry]?) {
        if let changes {
            entriesByPath = changes
            recomputeAmbiguityLog()
            indexRevision += 1
        }
        indexedFileCount = entriesByPath.count
        totalFileCount = entriesByPath.count
        isIndexing = false
        didClearCacheRebuild = false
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
            let previous = entriesByPath[canonical.path]
            guard previous != entry else { return }
            entriesByPath[canonical.path] = entry
            if previous?.stem != entry.stem || previous?.kind != entry.kind { recomputeAmbiguityLog() }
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
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: newURL.path, isDirectory: &isDirectory), isDirectory.boolValue,
           DocumentKind.detect(for: newURL) != .epub {
            renameFolder(from: oldURL, to: newURL)
            return
        }
        removeFile(at: oldURL)
        updateFile(at: newURL)
    }

    /// The files inside are unchanged, so only their paths need updating.
    private func renameFolder(from oldURL: URL, to newURL: URL) {
        let old = WorkspaceScopeGate.resolveCanonicalURL(oldURL).path
        let new = WorkspaceScopeGate.resolveCanonicalURL(newURL).path
        var entries: [String: IndexedFileEntry] = [:]
        var moved = false
        for (path, entry) in entriesByPath {
            let current = WorkspaceMoveHistory.replacing(old, with: new, in: path)
            guard current != path else { entries[path] = entry; continue }
            moved = true
            entries[current] = entry.moved(
                to: current, relativePath: WorkspaceLinkResolverSnapshot.relativePath(current, in: rootURL)
            )
        }
        if moved {
            entriesByPath = entries
            recomputeAmbiguityLog()
            indexRevision += 1
            saveCacheAsync()
        }
        // A scan that is still running may have listed the old folder.
        if isIndexing { scheduleRebuild() }
    }

    /// Returns once no scan is running.
    public func waitUntilIndexed() async {
        while isIndexing, let task = buildTask {
            await task.value
            if buildTask == task { return }
        }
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
        Self.resolveMentions(for: targetURL, using: resolverSnapshot())
    }

    // Both the inspector and the status bar read this snapshot. Only the mounted
    // document requests a refresh, keyed by its URL and the workspace revision.
    private var mentionsByTarget: [URL: [BacklinkMention]] = [:]

    public func cachedBacklinks(for url: URL) -> [BacklinkMention]? {
        mentionsByTarget[url]
    }

    public func refreshBacklinks(for url: URL) async {
        let revision = indexRevision
        let snapshot = resolverSnapshot()
        let worker = Task.detached(priority: .utility) {
            Self.resolveMentions(for: url, using: snapshot)
        }
        let mentions = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, indexRevision == revision, mentionsByTarget[url] != mentions else { return }
        if mentionsByTarget.count >= 32, mentionsByTarget[url] == nil, let oldest = mentionsByTarget.keys.first {
            mentionsByTarget.removeValue(forKey: oldest)
        }
        mentionsByTarget[url] = mentions
    }

    private nonisolated static func resolveMentions(
        for targetURL: URL, using resolver: WorkspaceLinkResolverSnapshot
    ) -> [BacklinkMention] {
        let canonicalTarget = WorkspaceScopeGate.resolveCanonicalURL(targetURL)
        var mentions: [BacklinkMention] = []
        for entry in resolver.entriesByPath.values where entry.kind == .markdown {
            let sourceURL = URL(fileURLWithPath: entry.path)
            guard sourceURL != canonicalTarget else { continue }
            for link in entry.outgoingLinks {
                if Task.isCancelled { return [] }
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
            let order = $0.sourceTitle.localizedStandardCompare($1.sourceTitle)
            if order != .orderedSame { return order == .orderedAscending }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.rangeLocation < $1.rangeLocation
        }
    }

    /// Every use of `tag` in the workspace, grouped by note. `live` is the open note's unsaved text,
    /// which replaces what was indexed for it.
    public func mentions(ofTag tag: String, live: (url: URL, text: String)? = nil) -> [BacklinkMention] {
        let livePath = live.map { WorkspaceScopeGate.resolveCanonicalURL($0.url).path }
        var mentions = entriesByPath.values.filter { $0.path != livePath }.flatMap { $0.mentions(ofTag: tag) }
        if let live, let livePath {
            mentions += IndexedFileEntry.mentions(
                ofTag: tag, in: WorkspaceLinkParser.parse(markdown: live.text).tags, path: livePath,
                relativePath: resolverSnapshot().relativePath(for: live.url)
            )
        }
        return mentions.sorted {
            let order = $0.sourceTitle.localizedStandardCompare($1.sourceTitle)
            if order != .orderedSame { return order == .orderedAscending }
            if $0.relativePath != $1.relativePath { return $0.relativePath < $1.relativePath }
            return $0.rangeLocation < $1.rangeLocation
        }
    }

    public func headingMatch(anchor: String, in noteURL: URL) -> MarkdownHeadingInfo? {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(noteURL)
        guard let headings = entriesByPath[canonical.path]?.headings else { return nil }
        return headings.index(ofAnchor: anchor).map { headings[$0] }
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
              snapshot.formatVersion == PersistedLinkIndexSnapshot.currentFormat, snapshot.rootPath == rootPath else {
            return [:]
        }
        return snapshot.entriesByPath
    }

    private func saveCacheAsync() {
        // File operations can update many entries in one turn. Encode only the final state.
        cacheSaveTask?.cancel()
        cacheSaveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let snapshot = PersistedLinkIndexSnapshot(rootPath: self.rootURL.path, entriesByPath: self.entriesByPath)
            let targetURL = self.cacheFileURL
            let writer = Task.detached(priority: .utility) {
                Self.writeCache(snapshot, to: targetURL)
            }
            await withTaskCancellationHandler {
                await writer.value
            } onCancel: { writer.cancel() }
        }
    }

    nonisolated private static func writeCache(_ snapshot: PersistedLinkIndexSnapshot, to url: URL) {
        guard !Task.isCancelled, let data = try? JSONEncoder().encode(snapshot), !Task.isCancelled else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    nonisolated private static func scanWorkspace(
        root: URL,
        existingCache: [String: IndexedFileEntry],
        cacheURL: URL,
        ignoreExistingCache: Bool = false,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) -> [String: IndexedFileEntry]? {
        let fm = FileManager.default
        let cacheExists = !ignoreExistingCache && fm.fileExists(atPath: cacheURL.path)
        let effectiveCache = cacheExists ? existingCache : [:]
        var results: [String: IndexedFileEntry] = [:]
        var candidates: [(url: URL, mtime: TimeInterval)] = []
        var visitedDirectories = Set<NSObject>()
        if let rootID = try? root.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject {
            visitedDirectories.insert(rootID)
        }

        let rootComponents = root.pathComponents
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        func walk(_ dir: URL) {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            ) else { return }

            let parentPath = dir.path == "/" ? "/" : dir.path + "/"
            for item in children {
                if Task.isCancelled { return }
                let name = item.lastPathComponent
                if name.hasPrefix(".") { continue }
                // Each parent is canonical. Reuse prefetched metadata for unchanged regular
                // files only. Resolve links, folders, and every file we will read as usual.
                let path = parentPath + name
                if let cached = effectiveCache[path],
                   let metadata = try? item.resourceValues(forKeys: keys),
                   metadata.isSymbolicLink == false, metadata.isDirectory == false,
                   let date = metadata.contentModificationDate, date.timeIntervalSince1970 == cached.mtime {
                    results[path] = cached
                    continue
                }
                let canonical = WorkspaceScopeGate.resolveCanonicalURL(item)
                guard canonical.pathComponents.starts(with: rootComponents) else { continue }
                let values = try? canonical.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileResourceIdentifierKey])
                if values?.isDirectory == true && !WorkspaceLinkParser.folderDocuments.contains(canonical.pathExtension.lowercased()) {
                    if let resID = values?.fileResourceIdentifier as? NSObject,
                       !visitedDirectories.insert(resID).inserted { continue }
                    walk(canonical)
                } else {
                    let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                    candidates.append((canonical, mtime))
                }
            }
        }

        // The workspace folder itself may have been replaced with a symlink.
        if WorkspaceScopeGate.resolveCanonicalURL(root).pathComponents == rootComponents {
            walk(root)
        }
        let reused = results.count
        let total = reused + candidates.count
        let progressStride = max(32, total / 40)
        onProgress?(reused, total)
        for (idx, candidate) in candidates.enumerated() {
            if Task.isCancelled { return nil }
            if let cached = effectiveCache[candidate.url.path], cached.mtime == candidate.mtime {
                results[candidate.url.path] = cached
            } else if let entry = indexSingleFile(candidate.url, relativeTo: root) {
                results[candidate.url.path] = entry
            }
            let completed = reused + idx + 1
            if completed.isMultiple(of: progressStride) || completed == total {
                onProgress?(completed, total)
            }
        }
        // A foreground activation or unrelated file event often finds nothing new.
        // Compare off the main actor and avoid invalidating Markdown, graph and disk cache.
        guard !Task.isCancelled, !cacheExists || results != existingCache else { return nil }
        writeCache(PersistedLinkIndexSnapshot(rootPath: root.path, entriesByPath: results), to: cacheURL)
        return results
    }

    nonisolated private static func indexSingleFile(
        _ fileURL: URL,
        relativeTo root: URL,
        overrideText: String? = nil
    ) -> IndexedFileEntry? {
        let kind = DocumentKind.detect(for: fileURL)
        guard kind != .graph, kind != .unsupported || WorkspaceLinkParser.isKnownAttachment(fileURL) else { return nil }
        let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let rootPath = root.path
        let rel = fileURL.path.hasPrefix(rootPath + "/")
            ? String(fileURL.path.dropFirst(rootPath.count + 1))
            : fileURL.lastPathComponent

        var links: [MarkdownParsedLink] = []
        var imageDestinations: [String] = []
        var headings: [MarkdownHeadingInfo] = []
        var tags: [MarkdownParsedTag] = []
        var aliases: [String] = []
        if kind == .markdown {
            if let text = overrideText ?? (try? String(contentsOf: fileURL, encoding: .utf8)) {
                let parsed = WorkspaceLinkParser.parse(markdown: text)
                links = parsed.links
                imageDestinations = parsed.images.filter { !$0.isRemote }.map(\.destination)
                headings = parsed.headings
                tags = parsed.tags
                aliases = parsed.aliases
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
            headings: headings,
            tags: tags,
            aliases: aliases
        )
    }
}
