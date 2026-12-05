import Foundation

/// Lightweight, modular file tree scanner and note creator for workspace folders.
public struct FileSystemService: Sendable {
    public init() {}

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
