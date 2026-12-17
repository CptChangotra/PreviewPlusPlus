import Foundation

public enum EPUBEngineError: Error, LocalizedError, Sendable {
    case unreadableArchive(URL)
    case missingContainerXML
    case missingPackageOPF
    case emptySpine

    public var errorDescription: String? {
        switch self {
        case .unreadableArchive(let url): "Could not unpack EPUB file \(url.lastPathComponent)."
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
    public let fileURL: URL
    public let properties: Set<String>

    public init(id: String, title: String, fileURL: URL, properties: Set<String> = []) {
        self.id = id
        self.title = title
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
        let containerURL = extractDir.appendingPathComponent("META-INF/container.xml")
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            throw EPUBEngineError.missingContainerXML
        }

        let containerData = try Data(contentsOf: containerURL)
        guard let opfRelativePath = ContainerXMLParser.parseRootfilePath(data: containerData) else {
            throw EPUBEngineError.missingPackageOPF
        }

        let opfURL = extractDir.appendingPathComponent(opfRelativePath)
        guard FileManager.default.fileExists(atPath: opfURL.path) else {
            throw EPUBEngineError.missingPackageOPF
        }

        let opfData = try Data(contentsOf: opfURL)
        let parsed = OPFPackageParser.parse(data: opfData, opfDirectory: opfURL.deletingLastPathComponent())
        guard !parsed.chapters.isEmpty else {
            throw EPUBEngineError.emptySpine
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
}
