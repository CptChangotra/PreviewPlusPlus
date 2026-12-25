import Foundation
import PreviewCore

public enum EPUBEngineError: Error, LocalizedError, Sendable {
    case unreadableArchive(URL)
    case unpacksTooLarge(URL)
    case missingContainerXML
    case missingPackageOPF
    case emptySpine

    public var errorDescription: String? {
        switch self {
        case .unreadableArchive(let url): "Could not unpack EPUB file \(url.lastPathComponent)."
        case .unpacksTooLarge(let url): "\(url.lastPathComponent) unpacks to far more data than a normal book, so it was not opened."
        case .missingContainerXML: "Invalid EPUB: missing META-INF/container.xml."
        case .missingPackageOPF: "Invalid EPUB: missing OPF package document."
        case .emptySpine: "EPUB contains no readable chapters."
        }
    }
}

public enum EPUBPageProgressionDirection: String, Codable, Equatable, Sendable {
    case ltr
    case rtl
    case defaultDirection
}

public struct EPUBChapter: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// The book's own name for the chapter. `nil` when its contents don't list the file, or list several chapters in it.
    public let contentsTitle: String?
    public let fileURL: URL
    public let properties: Set<String>

    public init(id: String, title: String, contentsTitle: String? = nil, fileURL: URL, properties: Set<String> = []) {
        self.id = id
        self.title = title
        self.contentsTitle = contentsTitle
        self.fileURL = fileURL
        self.properties = properties
    }
}

public struct EPUBDocument: Sendable {
    public let sourceURL: URL
    public let title: String
    public let author: String?
    public let rootDirectoryURL: URL
    public let chapters: [EPUBChapter]
    public let progressionDirection: EPUBPageProgressionDirection
    public let isFixedLayout: Bool
    public let renditionSpread: String?

    public init(
        sourceURL: URL,
        title: String,
        author: String?,
        rootDirectoryURL: URL,
        chapters: [EPUBChapter],
        progressionDirection: EPUBPageProgressionDirection = .defaultDirection,
        isFixedLayout: Bool = false,
        renditionSpread: String? = nil
    ) {
        self.sourceURL = sourceURL
        self.title = title
        self.author = author
        self.rootDirectoryURL = rootDirectoryURL
        self.chapters = chapters
        self.progressionDirection = progressionDirection
        self.isFixedLayout = isFixedLayout
        self.renditionSpread = renditionSpread
    }
}

/// Native EPUB unpacker and OPF/spine parser using Foundation XMLParser and macOS unzip.
public final class EPUBDocumentEngine: Sendable {
    public init() {}

    public func openEPUB(at url: URL) throws -> EPUBDocument {
        let standardized = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            throw EPUBEngineError.unreadableArchive(standardized)
        }

        let extractDir = try EPUBExtractionCache.directory(for: standardized)
        do {
            return try parseExtractedEPUB(at: standardized, extractDir: extractDir, validateChaptersExist: extractDir != standardized)
        } catch let error as EPUBEngineError where extractDir != standardized && Self.shouldRetryCorruptCache(error) {
            let refreshedDir = try EPUBExtractionCache.directory(for: standardized, forceRefresh: true)
            return try parseExtractedEPUB(at: standardized, extractDir: refreshedDir, validateChaptersExist: false)
        }
    }

    private static func shouldRetryCorruptCache(_ error: EPUBEngineError) -> Bool {
        switch error {
        case .missingContainerXML, .missingPackageOPF, .emptySpine:
            return true
        case .unreadableArchive, .unpacksTooLarge:
            return false
        }
    }

    private func parseExtractedEPUB(
        at standardized: URL,
        extractDir: URL,
        validateChaptersExist: Bool
    ) throws -> EPUBDocument {
        let opfURL: URL
        if let located = Self.locateContainerXML(in: extractDir) {
            let containerData = try Data(contentsOf: located.containerURL)
            if let opfRelativePath = ContainerXMLParser.parseRootfilePath(data: containerData),
               let resolvedOPF = Self.resolveOPFURL(relativePath: opfRelativePath, packageRoot: located.packageRoot, extractRoot: extractDir) {
                opfURL = resolvedOPF
            } else if let fallbackOPF = Self.locateFallbackOPF(in: located.packageRoot) ?? Self.locateFallbackOPF(in: extractDir) {
                opfURL = fallbackOPF
            } else {
                throw EPUBEngineError.missingPackageOPF
            }
        } else if let fallbackOPF = Self.locateFallbackOPF(in: extractDir) {
            opfURL = fallbackOPF
        } else {
            throw EPUBEngineError.missingContainerXML
        }

        let opfData = try Data(contentsOf: opfURL)
        let parsed = OPFPackageParser.parse(data: opfData, opfDirectory: opfURL.deletingLastPathComponent(), bookRoot: extractDir)
        guard !parsed.chapters.isEmpty else {
            throw EPUBEngineError.emptySpine
        }
        if validateChaptersExist {
            let fm = FileManager.default
            if parsed.chapters.contains(where: { !fm.fileExists(atPath: $0.fileURL.path) }) {
                throw EPUBEngineError.missingPackageOPF
            }
        }

        return EPUBDocument(
            sourceURL: standardized,
            title: parsed.title ?? standardized.deletingPathExtension().lastPathComponent,
            author: parsed.author,
            rootDirectoryURL: extractDir,
            chapters: parsed.chapters,
            progressionDirection: parsed.progressionDirection,
            isFixedLayout: parsed.isFixedLayout,
            renditionSpread: parsed.renditionSpread
        )
    }

    private static func locateContainerXML(in extractRoot: URL) -> (containerURL: URL, packageRoot: URL)? {
        let fm = FileManager.default
        let standard = extractRoot.appendingPathComponent("META-INF/container.xml")
        if fm.fileExists(atPath: standard.path) {
            return (standard, extractRoot)
        }

        let candidates = enumeratedNonMetadataFiles(in: extractRoot).compactMap { fileURL -> (containerURL: URL, packageRoot: URL, depth: Int)? in
            let normalizedName = fileURL.lastPathComponent.replacingOccurrences(of: "\\", with: "/").lowercased()
            if normalizedName == "meta-inf/container.xml" {
                return (fileURL, fileURL.deletingLastPathComponent(), pathDepth(of: fileURL, relativeTo: extractRoot))
            }
            let fileName = fileURL.lastPathComponent.lowercased()
            let parentName = fileURL.deletingLastPathComponent().lastPathComponent.lowercased()
            if fileName == "container.xml" && parentName == "meta-inf" {
                let packageRoot = fileURL.deletingLastPathComponent().deletingLastPathComponent()
                return (fileURL, packageRoot, pathDepth(of: fileURL, relativeTo: extractRoot))
            }
            return nil
        }
        guard let best = candidates.min(by: {
            if $0.depth != $1.depth { return $0.depth < $1.depth }
            return $0.containerURL.path < $1.containerURL.path
        }) else {
            return nil
        }
        return (best.containerURL, best.packageRoot)
    }

    private static func resolveOPFURL(relativePath: String, packageRoot: URL, extractRoot: URL) -> URL? {
        let fm = FileManager.default
        let decoded = (relativePath.removingPercentEncoding ?? relativePath)
            .replacingOccurrences(of: "\\", with: "/")
        let components = decoded.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
        guard !components.isEmpty else { return nil }
        func isInBook(_ url: URL) -> Bool {
            WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: extractRoot)
        }
        let cleanRelative = components.joined(separator: "/")

        for base in [packageRoot, extractRoot] {
            let direct = base.appendingPathComponent(cleanRelative)
            if fm.fileExists(atPath: direct.path), isInBook(direct) {
                return direct
            }
            if let caseMatched = findCaseInsensitive(components: components, under: base), isInBook(caseMatched) {
                return caseMatched
            }
        }
        return nil
    }

    private static func findCaseInsensitive(components: [String], under base: URL) -> URL? {
        let fm = FileManager.default
        var current = base
        for component in components {
            guard let children = try? fm.contentsOfDirectory(at: current, includingPropertiesForKeys: nil) else {
                return nil
            }
            let target = component.lowercased()
            guard let match = children.first(where: { $0.lastPathComponent.lowercased() == target }) else {
                return nil
            }
            current = match
        }
        return fm.fileExists(atPath: current.path) ? current : nil
    }

    private static func locateFallbackOPF(in root: URL) -> URL? {
        let candidates = enumeratedNonMetadataFiles(in: root).compactMap { fileURL -> (url: URL, depth: Int, priority: Int)? in
            guard fileURL.pathExtension.lowercased() == "opf" else { return nil }
            let name = fileURL.lastPathComponent.lowercased()
            let priority = (name == "content.opf" || name == "package.opf") ? 0 : 1
            return (fileURL, pathDepth(of: fileURL, relativeTo: root), priority)
        }
        return candidates.min(by: {
            if $0.depth != $1.depth { return $0.depth < $1.depth }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            return $0.url.path < $1.url.path
        })?.url
    }

    private static func enumeratedNonMetadataFiles(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            if item.lastPathComponent == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                results.append(item)
            }
        }
        return results
    }

    private static func pathDepth(of url: URL, relativeTo root: URL) -> Int {
        let rootComponents = root.standardizedFileURL.pathComponents.count
        return max(0, url.standardizedFileURL.pathComponents.count - rootComponents)
    }
}
