import Foundation

public enum FileOperationError: LocalizedError, Equatable {
    case emptyName
    case invalidCharacters(String)
    case hiddenNameNotAllowed
    case pathEscapesWorkspace
    case alreadyExists(String)
    case readOnlyVolume
    case sourceMissing
    case unsupportedExtension(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            "Name cannot be empty."
        case .invalidCharacters(let detail):
            detail
        case .hiddenNameNotAllowed:
            "Names starting with “.” are hidden by the file tree."
        case .pathEscapesWorkspace:
            "Target path escapes the workspace folder."
        case .alreadyExists(let name):
            "“\(name)” already exists in this location."
        case .readOnlyVolume:
            "This volume or folder is read-only."
        case .sourceMissing:
            "The item no longer exists on disk."
        case .unsupportedExtension(let ext):
            "“.\(ext)” is not a supported document format."
        }
    }
}

public struct TrashedFileRecord: Sendable, Equatable {
    public let originalURL: URL
    public let trashedURL: URL
    public let wasDirectory: Bool

    public init(originalURL: URL, trashedURL: URL, wasDirectory: Bool) {
        self.originalURL = originalURL
        self.trashedURL = trashedURL
        self.wasDirectory = wasDirectory
    }
}

/// Centralized, collision-safe disk operations service returning typed Results.
public struct FileOperationsService: Sendable {
    public init() {}

    /// Validates a single filename or folder name (or nested `a/b/c` path when `allowNested` is true).
    public func validatePathComponents(_ rawInput: String, allowNested: Bool) throws -> [String] {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FileOperationError.emptyName }
        if trimmed.contains(":") || trimmed.contains("\0") {
            throw FileOperationError.invalidCharacters("Names cannot contain “:” or null characters.")
        }
        if !allowNested && trimmed.contains("/") {
            throw FileOperationError.invalidCharacters("Names cannot contain “/”.")
        }

        let rawComponents = allowNested
            ? trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            : [trimmed]

        // Strip trailing slash for folder convenience while rejecting empty interior segments like `a//b`.
        var components = rawComponents
        while components.count > 1 && components.last?.isEmpty == true {
            components.removeLast()
        }

        guard !components.isEmpty else { throw FileOperationError.emptyName }
        for part in components {
            let segment = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if segment.isEmpty {
                throw FileOperationError.invalidCharacters("Path contains an empty segment.")
            }
            if segment == "." || segment == ".." {
                throw FileOperationError.pathEscapesWorkspace
            }
            if segment.hasPrefix(".") {
                throw FileOperationError.hiddenNameNotAllowed
            }
            if segment.contains(":") {
                throw FileOperationError.invalidCharacters("Names cannot contain “:”.")
            }
        }
        return components.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    public func isReadOnly(at url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        if let values = try? standardized.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
           values.volumeIsReadOnly == true {
            return true
        }
        return FileManager.default.fileExists(atPath: standardized.path)
            && !FileManager.default.isWritableFile(atPath: standardized.path)
    }

    public func isDirectoryNonEmpty(_ url: URL) -> Bool {
        let std = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: std.path)) ?? []
        return !contents.isEmpty
    }

    /// Computes a collision-free URL using Finder-style suffixes (`name 2.ext`, or `name copy.ext` / `name copy 2.ext`).
    public func uniqueURL(
        forProposedName baseName: String,
        extension ext: String?,
        in directory: URL,
        duplicateCopyStyle: Bool = false
    ) -> URL {
        let stdDir = directory.standardizedFileURL
        let cleanExt = (ext ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExt = !cleanExt.isEmpty

        func makeURL(_ stem: String) -> URL {
            let fileName = hasExt ? "\(stem).\(cleanExt)" : stem
            return stdDir.appendingPathComponent(fileName).standardizedFileURL
        }

        if duplicateCopyStyle {
            let firstCopy = makeURL("\(baseName) copy")
            if !FileManager.default.fileExists(atPath: firstCopy.path) {
                return firstCopy
            }
            var suffix = 2
            while true {
                let candidate = makeURL("\(baseName) copy \(suffix)")
                if !FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
                suffix += 1
            }
        } else {
            let first = makeURL(baseName)
            if !FileManager.default.fileExists(atPath: first.path) {
                return first
            }
            var suffix = 2
            while true {
                let candidate = makeURL("\(baseName) \(suffix)")
                if !FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
                suffix += 1
            }
        }
    }

    /// Creates a folder (including nested `a/b/c` intermediate directories) inside `parentDirectory`.
    public func createFolder(named rawName: String, in parentDirectory: URL) -> Result<URL, Error> {
        do {
            let components = try validatePathComponents(rawName, allowNested: true)
            let parent = parentDirectory.standardizedFileURL
            if isReadOnly(at: parent) {
                throw FileOperationError.readOnlyVolume
            }
            var target = parent
            for part in components {
                target = target.appendingPathComponent(part, isDirectory: true)
            }
            target = target.standardizedFileURL
            guard !FileManager.default.fileExists(atPath: target.path) else {
                throw FileOperationError.alreadyExists(target.lastPathComponent)
            }
            let intermediate = target.deletingLastPathComponent()
            if intermediate != parent {
                try FileManager.default.createDirectory(at: intermediate, withIntermediateDirectories: true)
            }
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            return .success(target)
        } catch {
            return .failure(error)
        }
    }

    /// Creates a new Markdown/text file (supporting nested `a/b/note.md` paths) inside `parentDirectory`.
    /// Rejects existing targets rather than overwriting; if `autoSuffixOnCollision` is true, appends ` 2`, ` 3`.
    public func createMarkdownFile(
        named rawName: String,
        in parentDirectory: URL,
        defaultExtension: String = "md",
        autoSuffixOnCollision: Bool = false
    ) -> Result<URL, Error> {
        do {
            let components = try validatePathComponents(rawName, allowNested: true)
            let parent = parentDirectory.standardizedFileURL
            if isReadOnly(at: parent) {
                throw FileOperationError.readOnlyVolume
            }

            var folder = parent
            for part in components.dropLast() {
                folder = folder.appendingPathComponent(part, isDirectory: true)
            }
            folder = folder.standardizedFileURL

            let leaf = components.last ?? "Untitled"
            let leafURL = URL(fileURLWithPath: leaf)
            let rawExt = DocumentKind.hasFileExtension(leaf) ? leafURL.pathExtension : ""
            let resolvedExt = rawExt.isEmpty ? defaultExtension : rawExt
            let stem = rawExt.isEmpty ? leaf : leafURL.deletingPathExtension().lastPathComponent
            guard !stem.isEmpty else { throw FileOperationError.emptyName }

            let kind = DocumentKind.detect(for: URL(fileURLWithPath: "\(stem).\(resolvedExt)"))
            guard kind == .markdown || kind == .rtf else {
                throw FileOperationError.unsupportedExtension(resolvedExt)
            }

            if folder != parent {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }

            let target: URL
            if autoSuffixOnCollision {
                target = uniqueURL(forProposedName: stem, extension: resolvedExt, in: folder, duplicateCopyStyle: false)
            } else {
                target = folder.appendingPathComponent("\(stem).\(resolvedExt)").standardizedFileURL
                if FileManager.default.fileExists(atPath: target.path) {
                    throw FileOperationError.alreadyExists(target.lastPathComponent)
                }
            }

            let contents = kind == .rtf ? try RTFDocument.emptyData() : Data()
            try contents.write(to: target, options: .withoutOverwriting)
            return .success(target)
        } catch {
            return .failure(error)
        }
    }

    /// Renames a file or folder in place, preventing collisions and illegal names.
    public func renameItem(at sourceURL: URL, to rawNewName: String) -> Result<URL, Error> {
        do {
            let source = sourceURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw FileOperationError.sourceMissing
            }
            let components = try validatePathComponents(rawNewName, allowNested: false)
            let newName = components[0]
            let parent = source.deletingLastPathComponent()
            if isReadOnly(at: parent) {
                throw FileOperationError.readOnlyVolume
            }
            let destination = parent.appendingPathComponent(newName).standardizedFileURL
            if source.path == destination.path {
                return .success(source)
            }
            let isCaseOnlyRename = source.lastPathComponent.lowercased() == newName.lowercased()
            if !isCaseOnlyRename && FileManager.default.fileExists(atPath: destination.path) {
                throw FileOperationError.alreadyExists(newName)
            }
            try FileManager.default.moveItem(at: source, to: destination)
            return .success(destination)
        } catch {
            return .failure(error)
        }
    }

    /// Duplicates a file or folder (recursively) using Finder-style `name copy.ext` naming.
    public func duplicateItem(at sourceURL: URL, into targetDirectory: URL? = nil, forceCopySuffix: Bool = true) -> Result<URL, Error> {
        do {
            let source = sourceURL.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir) else {
                throw FileOperationError.sourceMissing
            }
            let destDir = (targetDirectory ?? source.deletingLastPathComponent()).standardizedFileURL
            if isReadOnly(at: destDir) {
                throw FileOperationError.readOnlyVolume
            }
            // A book can be a folder. Without its extension it would no longer open.
            let isFolder = isDir.boolValue && DocumentKind.detect(for: source) != .epub
            let ext: String? = isFolder || source.pathExtension.isEmpty ? nil : source.pathExtension
            let base = isFolder ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            let destination: URL
            if forceCopySuffix {
                destination = uniqueURL(forProposedName: base, extension: ext, in: destDir, duplicateCopyStyle: true)
            } else {
                let direct = destDir.appendingPathComponent(source.lastPathComponent).standardizedFileURL
                if !FileManager.default.fileExists(atPath: direct.path) {
                    destination = direct
                } else {
                    destination = uniqueURL(forProposedName: base, extension: ext, in: destDir, duplicateCopyStyle: true)
                }
            }
            try FileManager.default.copyItem(at: source, to: destination)
            return .success(destination)
        } catch {
            return .failure(error)
        }
    }

    /// Moves a file or folder to the system Trash via `FileManager.trashItem`. Never hard deletes.
    public func trashItem(at url: URL) -> Result<TrashedFileRecord, Error> {
        do {
            let std = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: std.path, isDirectory: &isDir) else {
                throw FileOperationError.sourceMissing
            }
            if isReadOnly(at: std.deletingLastPathComponent()) {
                throw FileOperationError.readOnlyVolume
            }
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: std, resultingItemURL: &resultingURL)
            let trashed = (resultingURL as URL?)?.standardizedFileURL ?? std
            return .success(TrashedFileRecord(originalURL: std, trashedURL: trashed, wasDirectory: isDir.boolValue))
        } catch {
            return .failure(error)
        }
    }

    /// Restores a previously trashed item back to its original path (if not occupied).
    public func restoreFromTrash(_ record: TrashedFileRecord) -> Result<URL, Error> {
        do {
            guard FileManager.default.fileExists(atPath: record.trashedURL.path) else {
                throw FileOperationError.sourceMissing
            }
            guard !FileManager.default.fileExists(atPath: record.originalURL.path) else {
                throw FileOperationError.alreadyExists(record.originalURL.lastPathComponent)
            }
            let parent = record.originalURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: parent.path) {
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            try FileManager.default.moveItem(at: record.trashedURL, to: record.originalURL)
            return .success(record.originalURL)
        } catch {
            return .failure(error)
        }
    }

    /// Returns path relative to `rootURL` when inside it (preserving spaces and Unicode cleanly).
    public func relativePath(of url: URL, relativeTo rootURL: URL?) -> String {
        let std = url.standardizedFileURL
        guard let rootURL else { return std.lastPathComponent }
        let stdRoot = rootURL.standardizedFileURL
        let fileComponents = std.pathComponents
        let rootComponents = stdRoot.pathComponents
        guard fileComponents.count > rootComponents.count,
              Array(fileComponents.prefix(rootComponents.count)) == rootComponents else {
            return std.lastPathComponent
        }
        return fileComponents.dropFirst(rootComponents.count).joined(separator: "/")
    }
}
