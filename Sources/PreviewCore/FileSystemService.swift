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
}

/// Lightweight, modular file tree scanner and note creator for workspace folders.
public struct FileSystemService: Sendable {
    public init() {}

    /// Returns `true` when an error indicates macOS TCC / filesystem permission denial (`EACCES`, `EPERM`, or Cocoa read/write no-permission).
    public static func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileReadNoPermissionError || nsError.code == NSFileWriteNoPermissionError {
                return true
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            if nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
                return true
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionDenied(underlying)
        }
        return false
    }

    /// Probes whether `directoryURL` can be listed under current macOS permissions.
    public func checkDirectoryAccess(at directoryURL: URL) -> Bool {
        do {
            _ = try FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            return true
        } catch {
            return !Self.isPermissionDenied(error)
        }
    }

    /// Probes whether `fileURL` can be opened for reading under current macOS permissions.
    public func checkFileReadAccess(at fileURL: URL) -> Bool {
        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            try? handle.close()
            return true
        } catch {
            return !Self.isPermissionDenied(error)
        }
    }

    /// Searches only files within the current workspace (its folder tree + any open workspace tabs).
    public func searchWorkspaceFiles(
        query: String,
        in rootURL: URL?,
        additionalURLs: [URL] = [],
        limit: Int = 24
    ) -> [WorkspaceSearchResult] {
        var seenPaths = Set<String>()
        var candidates: [WorkspaceSearchResult] = []

        if let rootURL {
            let rootPath = rootURL.standardizedFileURL.path
            for url in listSupportedFiles(at: rootURL) {
                let path = url.standardizedFileURL.path
                guard seenPaths.insert(path).inserted else { continue }
                let rel = path.hasPrefix(rootPath + "/")
                    ? String(path.dropFirst(rootPath.count + 1))
                    : url.lastPathComponent
                candidates.append(
                    WorkspaceSearchResult(
                        url: url,
                        relativePath: rel,
                        kind: DocumentKind.detect(for: url)
                    )
                )
            }
        }

        for url in additionalURLs {
            let standardized = url.standardizedFileURL
            let kind = DocumentKind.detect(for: standardized)
            guard kind != .unsupported, seenPaths.insert(standardized.path).inserted else { continue }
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
            return Array(candidates.prefix(limit))
        }

        let scored: [(WorkspaceSearchResult, Int)] = candidates.compactMap { item in
            let name = item.fileName.lowercased()
            let rel = item.relativePath.lowercased()
            if name.hasPrefix(trimmed) {
                return (item, 300 - name.count)
            }
            if name.contains(trimmed) {
                return (item, 200 - name.count)
            }
            if rel.contains(trimmed) {
                return (item, 120 - rel.count)
            }
            if isSubsequence(trimmed, of: name) {
                return (item, 70 - name.count)
            }
            if isSubsequence(trimmed, of: rel) {
                return (item, 40 - rel.count)
            }
            return nil
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.fileName.localizedStandardCompare(rhs.0.fileName) == .orderedAscending
            }
            .prefix(limit)
            .map(\.0)
    }

    /// Searches PDF and Markdown files across a list of root directories (used as a fast Mac-wide search & fallback).
    public func searchPDFAndMarkdownFiles(
        query: String,
        in roots: [URL],
        limit: Int = 36
    ) -> [WorkspaceSearchResult] {
        var seen = Set<String>()
        var candidates: [WorkspaceSearchResult] = []
        let fm = FileManager.default
        let skippedNames: Set<String> = ["node_modules", ".git", ".build", "DerivedData", "Library"]

        for root in roots {
            let stdRoot = root.standardizedFileURL
            guard let enumerator = fm.enumerator(
                at: stdRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator {
                if skippedNames.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                let kind = DocumentKind.detect(for: url)
                guard kind == .pdf || kind == .markdown else { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                candidates.append(
                    WorkspaceSearchResult(
                        url: url,
                        relativePath: url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent,
                        kind: kind
                    )
                )
                if candidates.count >= 400 { break }
            }
            if candidates.count >= 400 { break }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty {
            return Array(candidates.prefix(limit))
        }

        return candidates.compactMap { item -> (WorkspaceSearchResult, Int)? in
            let name = item.fileName.lowercased()
            let rel = item.relativePath.lowercased()
            if name.hasPrefix(trimmed) { return (item, 300 - name.count) }
            if name.contains(trimmed) { return (item, 200 - name.count) }
            if rel.contains(trimmed) { return (item, 120 - rel.count) }
            if isSubsequence(trimmed, of: name) { return (item, 70 - name.count) }
            return nil
        }
        .sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.fileName.localizedStandardCompare(rhs.0.fileName) == .orderedAscending
        }
        .prefix(limit)
        .map(\.0)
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

    /// Builds a sorted file tree of directories and supported documents (.pdf, .md, images).
    public func buildTree(
        at rootURL: URL,
        maxDepth: Int = 8,
        tagMap: [String: DocumentTag] = [:],
        filterTag: DocumentTag? = nil
    ) -> [FileTreeNode] {
        buildChildren(
            at: rootURL.standardizedFileURL,
            depth: 0,
            maxDepth: maxDepth,
            tagMap: tagMap,
            filterTag: filterTag
        )
    }

    private func buildChildren(
        at directoryURL: URL,
        depth: Int,
        maxDepth: Int,
        tagMap: [String: DocumentTag],
        filterTag: DocumentTag?
    ) -> [FileTreeNode] {
        guard depth < maxDepth else { return [] }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var nodes: [FileTreeNode] = []
        nodes.reserveCapacity(contents.count)

        for item in contents {
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isHidden == true { continue }

            let isDirectory = values?.isDirectory ?? false
            if isDirectory {
                let children = buildChildren(
                    at: item,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    tagMap: tagMap,
                    filterTag: filterTag
                )
                // When filtering by a tag, only show folders that contain matching files.
                if filterTag != nil && children.isEmpty {
                    continue
                }
                nodes.append(FileTreeNode(url: item, isDirectory: true, kind: .unsupported, children: children))
            } else {
                let kind = DocumentKind.detect(for: item)
                guard kind != .unsupported else { continue }
                let normalizedPath = item.standardizedFileURL.path
                if let filterTag, filterTag != .none {
                    guard tagMap[normalizedPath] == filterTag else { continue }
                }
                nodes.append(FileTreeNode(url: item, isDirectory: false, kind: kind))
            }
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Flattens supported document file URLs under a workspace root (for autocomplete / quick-open).
    public func listSupportedFiles(at rootURL: URL, maxDepth: Int = 8) -> [URL] {
        var result: [URL] = []
        collectFiles(in: buildTree(at: rootURL, maxDepth: maxDepth), into: &result)
        return result
    }

    private func collectFiles(in nodes: [FileTreeNode], into output: inout [URL]) {
        for node in nodes {
            if node.isDirectory {
                collectFiles(in: node.children, into: &output)
            } else {
                output.append(node.url)
            }
        }
    }

    /// Returns a collision-free file URL with the given extension inside `directoryURL`.
    public func uniqueDocumentURL(
        named baseName: String = "Untitled",
        extension fileExtension: String,
        in directoryURL: URL
    ) -> URL {
        let sanitized = baseName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let stem = sanitized.isEmpty ? "Untitled" : sanitized
        let extSuffix = ".\(fileExtension.lowercased())"
        let cleanStem = stem.lowercased().hasSuffix(extSuffix)
            ? String(stem.dropLast(extSuffix.count))
            : stem

        var candidate = directoryURL.appendingPathComponent("\(cleanStem).\(fileExtension)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directoryURL.appendingPathComponent("\(cleanStem) \(suffix).\(fileExtension)")
            suffix += 1
        }
        return candidate.standardizedFileURL
    }

    /// Creates a new Markdown note in the given directory without overwriting existing files.
    public func createMarkdownNote(named baseName: String = "Untitled", in directoryURL: URL) throws -> URL {
        let candidate = uniqueDocumentURL(named: baseName, extension: "md", in: directoryURL)
        let stem = candidate.deletingPathExtension().lastPathComponent
        let initialContent = "# \(stem)\n\n"
        try initialContent.write(to: candidate, atomically: true, encoding: .utf8)
        return candidate
    }
}
