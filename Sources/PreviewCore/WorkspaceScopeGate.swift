import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Enforces the workspace-only boundary for inline images, attachments, link resolution, and graph features.
public enum WorkspaceScopeGate: Sendable {
    /// Returns `true` only when `fileURL` lives strictly inside `workspaceRootURL` after resolving symlinks.
    public static func isInsideWorkspace(fileURL: URL?, workspaceRootURL: URL?) -> Bool {
        guard let fileURL, let workspaceRootURL, fileURL.isFileURL, workspaceRootURL.isFileURL else {
            return false
        }
        let resolvedRoot = resolveCanonicalURL(workspaceRootURL)
        let resolvedFile = resolveCanonicalURL(fileURL)
        let rootComponents = resolvedRoot.pathComponents.map { $0.precomposedStringWithCanonicalMapping.lowercased() }
        let fileComponents = resolvedFile.pathComponents.map { $0.precomposedStringWithCanonicalMapping.lowercased() }
        guard !rootComponents.isEmpty, fileComponents.count >= rootComponents.count else {
            return false
        }
        return Array(fileComponents.prefix(rootComponents.count)) == rootComponents
    }

    /// Resolves symlinks on existing paths, or resolves the deepest existing ancestor for moved/unsaved paths.
    public static func resolveCanonicalURL(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        let resolved = standardized.resolvingSymlinksInPath().standardizedFileURL
        if FileManager.default.fileExists(atPath: resolved.path) {
            return resolved
        }
        var current = standardized
        var trailing: [String] = []
        while !current.path.isEmpty && current.path != "/" && !FileManager.default.fileExists(atPath: current.path) {
            trailing.append(current.lastPathComponent)
            current.deleteLastPathComponent()
        }
        var base = current.resolvingSymlinksInPath().standardizedFileURL
        for component in trailing.reversed() {
            base.appendPathComponent(component)
        }
        return base.standardizedFileURL
    }
}

public extension FileSystemService {
    /// Sanitizes an attachment stem by stripping `/`, `:`, and control characters while keeping umlauts and spaces.
    func sanitizeAttachmentStem(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        result.reserveCapacity(trimmed.count)
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                continue
            }
            if scalar == "/" || scalar == ":" {
                result.append("-")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Image" : cleaned
    }

    /// Generates a timestamp stem (`Pasted image YYYYMMDD-HHMMSS`).
    func pastedImageTimestampStem(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "Pasted image \(formatter.string(from: date))"
    }

    /// Generates an Obsidian-style timestamp stem (`Pasted image YYYYMMDDHHMMSS`).
    func pastedImageStem(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "Pasted image \(formatter.string(from: date))"
    }

    /// Resolves the attachment folder for Markdown Cmd+V image paste next to `noteURL`.
    func markdownImagePasteFolderURL(
        for noteURL: URL,
        mode: AttachmentFolderMode,
        customFolderName: String = "attachments",
        workspaceRootURL: URL? = nil
    ) -> URL {
        let noteDir = noteURL.standardizedFileURL.deletingLastPathComponent()
        switch mode {
        case .sameAsNote:
            return noteDir
        case .assetsSubfolder:
            return noteDir.appendingPathComponent("assets", isDirectory: true)
        case .documentAssets:
            let docStem = sanitizeAttachmentStem(noteURL.deletingPathExtension().lastPathComponent)
            return noteDir.appendingPathComponent("\(docStem).assets", isDirectory: true)
        case .rootAttachments:
            return (workspaceRootURL?.standardizedFileURL ?? noteDir).appendingPathComponent("attachments", isDirectory: true)
        case .customFolder:
            let sanitized = sanitizeAttachmentStem(customFolderName)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let folderName = sanitized.isEmpty ? "attachments" : sanitized
            return (workspaceRootURL?.standardizedFileURL ?? noteDir).appendingPathComponent(folderName, isDirectory: true)
        }
    }

    /// Resolves the workspace attachment destination directory according to user preferences.
    func markdownAttachmentFolderURL(
        for noteURL: URL,
        workspaceRootURL: URL,
        mode: AttachmentFolderMode,
        customFolderName: String
    ) -> URL {
        switch mode {
        case .rootAttachments:
            return workspaceRootURL.standardizedFileURL.appendingPathComponent("attachments", isDirectory: true)
        case .customFolder:
            let sanitized = sanitizeAttachmentStem(customFolderName)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let folderName = sanitized.isEmpty ? "attachments" : sanitized
            return workspaceRootURL.standardizedFileURL.appendingPathComponent(folderName, isDirectory: true)
        case .sameAsNote, .assetsSubfolder, .documentAssets:
            return markdownImagePasteFolderURL(
                for: noteURL,
                mode: mode,
                customFolderName: customFolderName,
                workspaceRootURL: workspaceRootURL
            )
        }
    }

    /// Picks a collision-free URL inside `directory`, appending ` 2`, ` 3`, ... (never overwriting).
    func uniqueImagePasteURL(
        stem rawStem: String,
        extension ext: String,
        in directory: URL
    ) -> URL {
        let stem = sanitizeAttachmentStem(rawStem)
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let existingLower = existingNormalizedNames(in: directory)

        func candidateURL(suffix: Int?) -> URL {
            let fileStem = suffix.map { "\(stem) \($0)" } ?? stem
            let fileName = cleanExt.isEmpty ? fileStem : "\(fileStem).\(cleanExt)"
            return directory.standardizedFileURL.appendingPathComponent(fileName)
        }

        let first = candidateURL(suffix: nil)
        let firstKey = first.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        if !existingLower.contains(firstKey) && !FileManager.default.fileExists(atPath: first.path) {
            return first
        }

        var index = 2
        while true {
            let candidate = candidateURL(suffix: index)
            let key = candidate.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
            if !existingLower.contains(key) && !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }

    /// Writes pasted image bytes atomically via a temp file + rename, never overwriting existing files.
    func writeImagePasteAtomically(
        data: Data,
        stem: String,
        extension ext: String,
        to folder: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tempURL = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try data.write(to: tempURL, options: .atomic)
            let destination = uniqueImagePasteURL(stem: stem, extension: ext, in: folder)
            try FileManager.default.moveItem(at: tempURL, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    /// Formats a standard Markdown image link `![image](<percent-encoded-relative-path>)`.
    func formatStandardMarkdownImageLink(to imageURL: URL, from noteURL: URL) -> String {
        let base = noteURL.standardizedFileURL.deletingLastPathComponent().pathComponents
        let target = imageURL.standardizedFileURL.pathComponents
        let shared = zip(base, target).prefix { $0 == $1 }.count
        let relativeComponents = Array(repeating: "..", count: max(0, base.count - shared)) + target.dropFirst(shared)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "%#?()<>[]\\ "))
        let encodedPath = relativeComponents.compactMap {
            $0.addingPercentEncoding(withAllowedCharacters: allowed)
        }.joined(separator: "/")
        return "![image](\(encodedPath))"
    }

    /// Picks a collision-free URL inside `directory`, appending ` 1`, ` 2`, ... using case-insensitive NFC matching.
    func uniqueAttachmentURL(
        named rawStem: String,
        extension ext: String,
        in directory: URL,
        sourceHashData: Data? = nil
    ) -> (url: URL, reusedExisting: Bool) {
        let stem = sanitizeAttachmentStem(rawStem)
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let existingLower = existingNormalizedNames(in: directory)
        let sourceDigest = sourceHashData.map { SHA256.hash(data: $0) }

        func candidateURL(suffix: Int?) -> URL {
            let fileStem = suffix.map { "\(stem) \($0)" } ?? stem
            let fileName = cleanExt.isEmpty ? fileStem : "\(fileStem).\(cleanExt)"
            return directory.standardizedFileURL.appendingPathComponent(fileName)
        }

        let first = candidateURL(suffix: nil)
        let firstKey = first.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        if !existingLower.contains(firstKey) && !FileManager.default.fileExists(atPath: first.path) {
            return (first, false)
        }
        if let sourceDigest,
           let existingData = try? Data(contentsOf: first),
           SHA256.hash(data: existingData) == sourceDigest {
            return (first, true)
        }

        var index = 1
        while true {
            let candidate = candidateURL(suffix: index)
            let key = candidate.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
            if !existingLower.contains(key) && !FileManager.default.fileExists(atPath: candidate.path) {
                return (candidate, false)
            }
            if let sourceDigest,
               let existingData = try? Data(contentsOf: candidate),
               SHA256.hash(data: existingData) == sourceDigest {
                return (candidate, true)
            }
            index += 1
        }
    }

    /// Copies an image file atomically via a temporary file into `destinationFolder`.
    func copyAttachmentAtomically(from sourceURL: URL, to destinationFolder: URL) throws -> URL {
        let canonicalSource = WorkspaceScopeGate.resolveCanonicalURL(sourceURL)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        if WorkspaceScopeGate.resolveCanonicalURL(canonicalSource.deletingLastPathComponent()).path
            == WorkspaceScopeGate.resolveCanonicalURL(destinationFolder).path {
            return canonicalSource
        }

        let data = try Data(contentsOf: canonicalSource)
        let stem = canonicalSource.deletingPathExtension().lastPathComponent
        let ext = canonicalSource.pathExtension
        let (destination, reused) = uniqueAttachmentURL(named: stem, extension: ext, in: destinationFolder, sourceHashData: data)
        if reused {
            return destination
        }

        let tempURL = destinationFolder.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try FileManager.default.copyItem(at: canonicalSource, to: tempURL)
            try FileManager.default.moveItem(at: tempURL, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    /// Writes pasted/dragged image data atomically via a temporary file into `destinationFolder`.
    func writeAttachmentAtomically(
        data: Data,
        preferredStem: String? = nil,
        extension ext: String = "png",
        to destinationFolder: URL
    ) throws -> URL {
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let stem = preferredStem.map { sanitizeAttachmentStem($0) } ?? pastedImageStem()
        let (destination, reused) = uniqueAttachmentURL(named: stem, extension: ext, in: destinationFolder, sourceHashData: data)
        if reused {
            return destination
        }

        let tempURL = destinationFolder.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try data.write(to: tempURL, options: .atomic)
            try FileManager.default.moveItem(at: tempURL, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    /// Formats an attachment embed link in either `![[filename.ext]]` or relative Markdown `![alt](<path>)` syntax.
    func formatAttachmentLink(
        to attachmentURL: URL,
        from noteURL: URL,
        format: MarkdownAttachmentLinkFormat
    ) -> String {
        switch format {
        case .wikilink:
            return "![[\(attachmentURL.lastPathComponent)]]"
        case .markdown:
            let base = noteURL.standardizedFileURL.deletingLastPathComponent().pathComponents
            let target = attachmentURL.standardizedFileURL.pathComponents
            let shared = zip(base, target).prefix { $0 == $1 }.count
            let relativeComponents = Array(repeating: "..", count: max(0, base.count - shared)) + target.dropFirst(shared)
            let relativePath = relativeComponents.joined(separator: "/")
            let wrappedPath = relativePath.contains(" ") ? "<\(relativePath)>" : relativePath
            let alt = attachmentURL.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "]", with: "\\]")
            return "![\(alt)](\(wrappedPath))"
        }
    }

    private func existingNormalizedNames(in directory: URL) -> Set<String> {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(items.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
    }
}
