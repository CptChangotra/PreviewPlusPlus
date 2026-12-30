import Foundation

public struct WorkspaceSearchResult: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let fileName: String
    public let relativePath: String
    public let kind: DocumentKind

    public init(url: URL, relativePath: String, kind: DocumentKind) {
        let standardized = url.standardizedFileURL
        self.id = standardized.path
        self.url = standardized
        self.fileName = standardized.lastPathComponent
        self.relativePath = relativePath
        self.kind = kind
    }

    public static func orderedByName(_ lhs: Self, _ rhs: Self) -> Bool {
        let comparison = lhs.fileName.localizedStandardCompare(rhs.fileName)
        if comparison != .orderedSame { return comparison == .orderedAscending }
        return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
    }
}

extension FileSystemService {
    /// Searches only files within the current workspace (its folder tree, its Pods, and any open workspace tabs).
    public func searchWorkspaceFiles(
        query: String,
        in rootURL: URL?,
        additionalURLs: [URL] = [],
        pods: [WorkspacePod] = [],
        indexedFiles: [WorkspaceSearchResult] = [],
        kinds: Set<DocumentKind> = Set(DocumentKind.searchableKinds),
        limit: Int = 24
    ) -> [WorkspaceSearchResult] {
        guard !kinds.isEmpty, limit > 0 else { return [] }
        var seenPaths = Set<String>()
        var candidates: [WorkspaceSearchResult] = []

        func addFiles(in folder: URL, labeled label: String) {
            let root = folder.standardizedFileURL
            let prefix = root.path + "/"
            visitSupportedFiles(in: root, remainingDepth: 8) { url, kind in
                let path = url.standardizedFileURL.path
                guard kinds.contains(kind), seenPaths.insert(path).inserted else { return }
                let relativePath = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent
                candidates.append(WorkspaceSearchResult(url: url, relativePath: label + relativePath, kind: kind))
            }
        }
        if let rootURL { addFiles(in: rootURL, labeled: "") }
        for pod in pods { addFiles(in: pod.folderURL, labeled: pod.name + "/") }
        for file in indexedFiles where kinds.contains(file.kind) && seenPaths.insert(file.url.standardizedFileURL.path).inserted {
            candidates.append(file)
        }

        for url in additionalURLs {
            let standardized = url.standardizedFileURL
            let kind = DocumentKind.detect(for: standardized)
            guard kind != .unsupported, kinds.contains(kind), seenPaths.insert(standardized.path).inserted else { continue }
            candidates.append(
                WorkspaceSearchResult(
                    url: standardized,
                    relativePath: standardized.lastPathComponent,
                    kind: kind
                )
            )
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            return Array(candidates.sorted(by: WorkspaceSearchResult.orderedByName).prefix(limit))
        }

        let scored = candidates.compactMap { item in
            searchScore(for: item, query: trimmed, includeRelativeSubsequence: true).map { (item, $0) }
        }
        return rankedResults(scored, limit: limit)
    }

    public static let skippedSearchFolderNames: Set<String> = [
        "node_modules", ".git", ".svn", ".hg", ".build", ".swiftpm",
        "DerivedData", "Library", "Applications", "Movies", "Music",
        "Pictures", "Public", "Sites", ".Trash", "Trash",
        "venv", ".venv", "__pycache__", "Pods", "Carthage", "target", "vendor",
        "Caches", "Cache", "dist", "build"
    ]

    /// Returns true if a URL should be skipped during Mac-wide search (hidden/system/build folders or deeper than `maxDepth`).
    public static func shouldSkipSearchPath(_ url: URL, relativeTo root: URL, maxDepth: Int = 4) -> Bool {
        let stdRoot = root.standardizedFileURL.pathComponents
        let stdPath = url.standardizedFileURL.pathComponents
        guard stdPath.starts(with: stdRoot) else { return true }
        let relative = Array(stdPath.dropFirst(stdRoot.count))
        guard !relative.isEmpty else { return true }
        // relative includes directories + filename; cap nested folder depth cleanly
        if relative.count > maxDepth + 1 {
            return true
        }
        for component in relative {
            if component.hasPrefix(".") || skippedSearchFolderNames.contains(component) {
                return true
            }
        }
        return false
    }

    /// Searches selected document formats across bounded home-folder scopes.
    public func searchFiles(
        query: String,
        in roots: [URL],
        kinds: Set<DocumentKind>,
        limit: Int = 36,
        maxDepth: Int = 4,
        maxEntriesPerRoot: Int = 3_000
    ) -> [WorkspaceSearchResult] {
        guard !kinds.isEmpty, limit > 0 else { return [] }
        var seen = Set<String>()
        var scored: [(WorkspaceSearchResult, Int)] = []
        var unqueriedByRoot: [[WorkspaceSearchResult]] = []
        let fm = FileManager.default
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for root in roots {
            let stdRoot = root.standardizedFileURL
            guard let enumerator = fm.enumerator(
                at: stdRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            var rootUnqueried: [WorkspaceSearchResult] = []
            var scannedInRoot = 0
            for case let url as URL in enumerator {
                scannedInRoot += 1
                if scannedInRoot > maxEntriesPerRoot || Task.isCancelled { break }

                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let name = url.lastPathComponent
                if Self.skippedSearchFolderNames.contains(name) || name.hasPrefix(".") {
                    if isDirectory { enumerator.skipDescendants() }
                    continue
                }
                if isDirectory && enumerator.level >= maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                if enumerator.level > maxDepth {
                    continue
                }
                if isDirectory { continue }

                let kind = DocumentKind.detect(for: url)
                guard kind != .unsupported, kinds.contains(kind) else { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }

                let item = WorkspaceSearchResult(
                    url: url,
                    relativePath: url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent,
                    kind: kind
                )

                if trimmed.isEmpty {
                    rootUnqueried.append(item)
                    if rootUnqueried.count >= limit { break }
                } else {
                    if let score = searchScore(for: item, query: trimmed, includeRelativeSubsequence: false) {
                        scored.append((item, score))
                    }
                    if scored.count >= 240 { break }
                }
            }
            if trimmed.isEmpty && !rootUnqueried.isEmpty {
                unqueriedByRoot.append(rootUnqueried)
            }
        }

        if trimmed.isEmpty {
            var interleaved: [WorkspaceSearchResult] = []
            interleaved.reserveCapacity(limit)
            var index = 0
            while interleaved.count < limit {
                var addedAny = false
                for bucket in unqueriedByRoot {
                    if index < bucket.count {
                        interleaved.append(bucket[index])
                        addedAny = true
                        if interleaved.count >= limit { break }
                    }
                }
                if !addedAny { break }
                index += 1
            }
            return interleaved.sorted(by: WorkspaceSearchResult.orderedByName)
        }

        return rankedResults(scored, limit: limit)
    }

    private func searchScore(for item: WorkspaceSearchResult, query: String, includeRelativeSubsequence: Bool) -> Int? {
        let name = item.fileName.lowercased()
        if name.hasPrefix(query) { return 300 - name.count }
        if name.contains(query) { return 200 - name.count }

        let relativePath = item.relativePath.lowercased()
        if relativePath.contains(query) { return 120 - relativePath.count }
        if isSubsequence(query, of: name) { return 70 - name.count }
        if includeRelativeSubsequence && isSubsequence(query, of: relativePath) { return 40 - relativePath.count }
        return nil
    }

    private func rankedResults(_ scored: [(item: WorkspaceSearchResult, score: Int)], limit: Int) -> [WorkspaceSearchResult] {
        scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return WorkspaceSearchResult.orderedByName(lhs.item, rhs.item)
        }
        .prefix(limit)
        .map(\.item)
        .sorted(by: WorkspaceSearchResult.orderedByName)
    }

    private func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var needleIdx = needle.startIndex
        for ch in haystack {
            if needleIdx < needle.endIndex && ch == needle[needleIdx] {
                needleIdx = needle.index(after: needleIdx)
            }
        }
        return needleIdx == needle.endIndex
    }
}
