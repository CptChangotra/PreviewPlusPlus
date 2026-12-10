import CryptoKit
import Darwin
import Foundation

/// The on-disk revision a document was loaded or last saved from.
public struct DocumentFileVersion: Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let contentDigest: Data?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.device == rhs.device,
           lhs.inode == rhs.inode,
           lhs.size == rhs.size,
           lhs.modifiedSeconds == rhs.modifiedSeconds,
           lhs.modifiedNanoseconds == rhs.modifiedNanoseconds {
            return true
        }
        if let a = lhs.contentDigest, let b = rhs.contentDigest, lhs.size == rhs.size {
            return a == b
        }
        return false
    }

    public static func read(at url: URL) throws -> Self? {
        var metadata = stat()
        guard stat(url.path, &metadata) == 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        let digest = computeSHA256(at: url)
        return Self(
            device: metadata.st_dev, inode: metadata.st_ino, size: metadata.st_size,
            modifiedSeconds: metadata.st_mtimespec.tv_sec, modifiedNanoseconds: metadata.st_mtimespec.tv_nsec,
            contentDigest: digest
        )
    }

    private static func computeSHA256(at url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return Data(hasher.finalize())
    }

    public static func checkedRead<Value>(at url: URL, read: () throws -> Value) throws -> (Value, Self) {
        guard let version = try Self.read(at: url) else { throw DocumentFileError.missing }
        let value = try read()
        guard try Self.read(at: url) == version else { throw DocumentFileError.changed }
        return (value, version)
    }

    /// Serialize Preview++ saves across processes on the parent directory, whose inode
    /// remains stable when a document is replaced atomically.
    public func replacing<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try Self.withDirectoryLock(around: url) { target in
            guard let current = try Self.read(at: target) else { throw DocumentFileError.missing }
            guard current == self else { throw DocumentFileError.changed }
            guard FileManager.default.isWritableFile(atPath: target.path) else {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
            }
            let value = try write(target)
            guard let saved = try Self.read(at: target) else { throw DocumentFileError.missing }
            return (value, saved)
        }
    }

    /// Force-writes over the file on disk regardless of external edits.
    public static func overwrite<Value>(at url: URL, write: (URL) throws -> Value) throws -> (Value, Self) {
        try withDirectoryLock(around: url) { target in
            if try Self.read(at: target) != nil {
                guard FileManager.default.isWritableFile(atPath: target.path) else {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: target])
                }
            }
            let value = try write(target)
            guard let saved = try Self.read(at: target) else { throw DocumentFileError.missing }
            return (value, saved)
        }
    }

    private static func withDirectoryLock<T>(around url: URL, _ body: (URL) throws -> T) throws -> T {
        let target = url.resolvingSymlinksInPath()
        let directory = target.deletingLastPathComponent()
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw DocumentFileError.saveInProgress }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try body(target)
    }
}

public enum DocumentFileError: LocalizedError {
    case missing
    case changed
    case invalidMarkdown
    case saveInProgress

    public var errorDescription: String? {
        switch self {
        case .missing: "The original file was moved or deleted."
        case .changed: "The file has changed on disk since it was opened."
        case .invalidMarkdown: "This file is not valid UTF-8 text."
        case .saveInProgress: "Another Preview++ save is in progress in this folder. Try again."
        }
    }
}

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

    /// Searches only files within the current workspace (its folder tree + any open workspace tabs).
    public func searchWorkspaceFiles(
        query: String,
        in rootURL: URL?,
        additionalURLs: [URL] = [],
        kinds: Set<DocumentKind> = Set(DocumentKind.searchableKinds),
        limit: Int = 24
    ) -> [WorkspaceSearchResult] {
        guard !kinds.isEmpty else { return [] }
        var seenPaths = Set<String>()
        var candidates: [WorkspaceSearchResult] = []

        if let rootURL {
            let rootPath = rootURL.standardizedFileURL.path
            for url in listSupportedFiles(at: rootURL) {
                let path = url.standardizedFileURL.path
                let kind = DocumentKind.detect(for: url)
                guard kinds.contains(kind), seenPaths.insert(path).inserted else { continue }
                let rel = path.hasPrefix(rootPath + "/")
                    ? String(path.dropFirst(rootPath.count + 1))
                    : url.lastPathComponent
                candidates.append(
                    WorkspaceSearchResult(
                        url: url,
                        relativePath: rel,
                        kind: kind
                    )
                )
            }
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
                return WorkspaceSearchResult.orderedByName(lhs.0, rhs.0)
            }
            .prefix(limit)
            .map(\.0)
            .sorted(by: WorkspaceSearchResult.orderedByName)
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

    /// Searches PDF and Markdown files across a list of root directories with strict depth bounds.
    public func searchPDFAndMarkdownFiles(
        query: String,
        in roots: [URL],
        limit: Int = 36,
        maxDepth: Int = 4
    ) -> [WorkspaceSearchResult] {
        searchFiles(query: query, in: roots, kinds: [.pdf, .markdown], limit: limit, maxDepth: maxDepth)
    }

    /// Searches selected document formats across bounded home-folder scopes.
    public func searchFiles(
        query: String,
        in roots: [URL],
        kinds: Set<DocumentKind>,
        limit: Int = 36,
        maxDepth: Int = 4
    ) -> [WorkspaceSearchResult] {
        guard !kinds.isEmpty else { return [] }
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
                if scannedInRoot > 3000 { break }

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
                    let lowerName = item.fileName.lowercased()
                    let lowerRel = item.relativePath.lowercased()
                    if lowerName.hasPrefix(trimmed) {
                        scored.append((item, 300 - lowerName.count))
                    } else if lowerName.contains(trimmed) {
                        scored.append((item, 200 - lowerName.count))
                    } else if lowerRel.contains(trimmed) {
                        scored.append((item, 120 - lowerRel.count))
                    } else if isSubsequence(trimmed, of: lowerName) {
                        scored.append((item, 70 - lowerName.count))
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

        return scored
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return WorkspaceSearchResult.orderedByName(lhs.0, rhs.0)
            }
            .prefix(limit)
            .map(\.0)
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

        return nodes.sorted(by: FileTreeNode.orderedByName)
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
        try Data().write(to: candidate, options: .withoutOverwriting)
        return candidate
    }
}

public extension FileSystemService {
    /// Validate the workspace destination and admit outside files only for explicit imports.
    func workspaceMoveDestination(
        for source: URL, into folder: URL, root: URL, allowExternalSource: Bool = false
    ) throws -> URL {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let actualSource = source.resolvingSymlinksInPath().standardizedFileURL
        let actualFolder = folder.resolvingSymlinksInPath().standardizedFileURL
        guard source.isFileURL,
              allowExternalSource || (actualSource.pathComponents.count > rootPath.count
                  && actualSource.pathComponents.starts(with: rootPath)),
              actualFolder.pathComponents.starts(with: rootPath),
              try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try actualSource.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try actualFolder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return folder.standardizedFileURL.appendingPathComponent(source.lastPathComponent)
    }

    func copyMarkdownAttachment(from source: URL, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if source.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path {
            return source.standardizedFileURL
        }
        let destination = uniqueDocumentURL(
            named: source.deletingPathExtension().lastPathComponent,
            extension: source.pathExtension,
            in: folder
        )
        try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: destination)
        return destination
    }

    func markdownImageLink(to image: URL, relativeTo directory: URL?) -> String {
        let base = directory?.standardizedFileURL.pathComponents ?? []
        let target = image.standardizedFileURL.pathComponents
        let shared = zip(base, target).prefix { $0 == $1 }.count
        let components = Array(repeating: "..", count: base.count - shared) + target.dropFirst(shared)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "%#?()<>[]\\"))
        let path = components.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }.joined(separator: "/")
        let alt = image.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "]", with: "\\]")
        let reference = directory == nil ? "file:///\(path.drop(while: { $0 == "/" }))" : path
        return "![\(alt)](\(reference))"
    }
}
