import Foundation

/// Lightweight, modular file tree scanner and note creator for workspace folders.
public struct FileSystemService: Sendable {
    public init() {}

    public func readMarkdown(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw DocumentFileError.invalidMarkdown
        }
        return text
    }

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

    /// Builds the sidebar tree, including files that Preview++ cannot open.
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
        guard depth < maxDepth, !Task.isCancelled else { return [] }

        var nodes: [FileTreeNode] = []
        for (item, isDirectory) in visibleContents(of: directoryURL) {
            if Task.isCancelled { return [] }
            if isDirectory && item.pathExtension.lowercased() != "epub" {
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
                if let filterTag, filterTag != .none {
                    guard tagMap[item.standardizedFileURL.path] == filterTag else { continue }
                }
                nodes.append(FileTreeNode(url: item, isDirectory: false, kind: kind))
            }
        }

        return nodes.sorted(by: FileTreeNode.orderedByName)
    }

    private func visibleContents(of directory: URL, searchRoot: URL? = nil) -> [(url: URL, isDirectory: Bool)] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isHiddenKey, .isSymbolicLinkKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        )) ?? []
        return contents.compactMap { url in
            guard !Task.isCancelled else { return nil }
            let properties = try? url.resourceValues(forKeys: keys)
            guard properties?.isHidden != true else { return nil }
            if let searchRoot, properties?.isSymbolicLink != false,
               !WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: searchRoot) { return nil }
            return (url, properties?.isDirectory ?? false)
        }
    }

    func visitSupportedFiles(in directory: URL, remainingDepth: Int, searchRoot: URL? = nil, visit: (URL, DocumentKind) -> Void) {
        guard remainingDepth > 0 else { return }
        let root = searchRoot ?? directory
        for (url, isDirectory) in visibleContents(of: directory, searchRoot: root) {
            if Task.isCancelled { return }
            if isDirectory && url.pathExtension.lowercased() != "epub" {
                visitSupportedFiles(in: url, remainingDepth: remainingDepth - 1, searchRoot: root, visit: visit)
            } else {
                let kind = DocumentKind.detect(for: url)
                if kind != .unsupported { visit(url, kind) }
            }
        }
    }

    public func createFolder(named name: String, in directory: URL) throws -> URL {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedName.hasPrefix("."),
              !trimmedName.contains("/"), !trimmedName.contains(":"), !trimmedName.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [NSLocalizedDescriptionKey:
                "Enter a visible folder name without a slash or colon."])
        }
        let folder = directory.appendingPathComponent(trimmedName, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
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
            } else if node.canOpen {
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

    public func createRTFDocument(named baseName: String = "Untitled", in directoryURL: URL) throws -> URL {
        let candidate = uniqueDocumentURL(named: baseName, extension: "rtf", in: directoryURL)
        try RTFDocument.emptyData().write(to: candidate, options: .withoutOverwriting)
        return candidate
    }

    /// Creates a new Markdown note in the given directory without overwriting existing files.
    public func createMarkdownNote(named baseName: String = "Untitled", in directoryURL: URL) throws -> URL {
        let candidate = uniqueDocumentURL(named: baseName, extension: "md", in: directoryURL)
        try Data().write(to: candidate, options: .withoutOverwriting)
        return candidate
    }
}
