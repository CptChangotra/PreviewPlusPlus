import CryptoKit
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

public struct EPUBChapter: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let fileURL: URL

    public init(id: String, title: String, fileURL: URL) {
        self.id = id
        self.title = title
        self.fileURL = fileURL
    }
}

public struct EPUBDocument: Sendable {
    public let sourceURL: URL
    public let title: String
    public let author: String?
    public let rootDirectoryURL: URL
    public let chapters: [EPUBChapter]

    public init(
        sourceURL: URL,
        title: String,
        author: String?,
        rootDirectoryURL: URL,
        chapters: [EPUBChapter]
    ) {
        self.sourceURL = sourceURL
        self.title = title
        self.author = author
        self.rootDirectoryURL = rootDirectoryURL
        self.chapters = chapters
    }
}

/// Native EPUB unpacker and OPF/spine parser using Foundation XMLParser and macOS unzip.
public final class EPUBDocumentEngine: @unchecked Sendable {
    public init() {}

    public func openEPUB(at url: URL) throws -> EPUBDocument {
        let standardized = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            throw EPUBEngineError.unreadableArchive(standardized)
        }

        let extractDir = try extractIfNeeded(epubURL: standardized)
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
            chapters: parsed.chapters
        )
    }

    private func extractIfNeeded(epubURL: URL) throws -> URL {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: epubURL.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let keyInput = "\(epubURL.path)|\(mtime)"
        let digest = SHA256.hash(data: Data(keyInput.utf8)).map { String(format: "%02x", $0) }.joined()
        let cacheRoot = fm.temporaryDirectory.appendingPathComponent("PreviewPlusPlusEPUB", isDirectory: true)
        let targetDir = cacheRoot.appendingPathComponent(String(digest.prefix(24)), isDirectory: true)
        let marker = targetDir.appendingPathComponent(".extracted")

        if fm.fileExists(atPath: marker.path) {
            return targetDir
        }

        try? fm.removeItem(at: targetDir)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", epubURL.path, "-d", targetDir.path]
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw EPUBEngineError.unreadableArchive(epubURL)
        }
        try? Data("ok".utf8).write(to: marker)
        return targetDir
    }
}

private final class ContainerXMLParser: NSObject, XMLParserDelegate {
    private var rootfilePath: String?

    static func parseRootfilePath(data: Data) -> String? {
        let delegate = ContainerXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.rootfilePath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if elementName.lowercased().hasSuffix("rootfile"),
           let fullPath = attributeDict["full-path"],
           rootfilePath == nil {
            rootfilePath = fullPath
        }
    }
}

private final class OPFPackageParser: NSObject, XMLParserDelegate {
    private let opfDirectory: URL
    private var title: String?
    private var author: String?
    private var currentElement: String = ""
    private var currentText: String = ""
    private var manifest: [String: String] = [:]
    private var spineIDs: [String] = []
    private var navHref: String?
    private var ncxHref: String?
    private var spineTocID: String?

    init(opfDirectory: URL) {
        self.opfDirectory = opfDirectory
    }

    static func parse(data: Data, opfDirectory: URL) -> (title: String?, author: String?, chapters: [EPUBChapter]) {
        let delegate = OPFPackageParser(opfDirectory: opfDirectory)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var tocTitles: [String: String] = [:]
        if let navHref = delegate.navHref {
            let navURL = opfDirectory.appendingPathComponent(navHref.removingPercentEncoding ?? navHref)
            if let navData = try? Data(contentsOf: navURL) {
                let navBase = navURL.deletingLastPathComponent()
                for (path, label) in NavHTMLTOCParser.parse(data: navData, baseDirectory: navBase) {
                    tocTitles[path] = label
                }
            }
        }
        let resolvedNcxHref = delegate.ncxHref ?? delegate.spineTocID.flatMap { delegate.manifest[$0] }
        if tocTitles.isEmpty, let ncxHref = resolvedNcxHref {
            let ncxURL = opfDirectory.appendingPathComponent(ncxHref.removingPercentEncoding ?? ncxHref)
            if let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxBase = ncxURL.deletingLastPathComponent()
                for (path, label) in NCXTOCParser.parse(data: ncxData, baseDirectory: ncxBase) {
                    tocTitles[path] = label
                }
            }
        }

        var chapters: [EPUBChapter] = []
        for (idx, idref) in delegate.spineIDs.enumerated() {
            guard let href = delegate.manifest[idref] else { continue }
            let decodedHref = href.removingPercentEncoding ?? href
            let cleanHref = decodedHref.components(separatedBy: "#").first ?? decodedHref
            let fileURL = opfDirectory.appendingPathComponent(cleanHref).standardizedFileURL
            let stem = fileURL.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            let fallbackTitle = stem.isEmpty ? "Chapter \(idx + 1)" : stem.capitalized
            let chapterTitle = tocTitles[fileURL.path] ?? fallbackTitle
            chapters.append(EPUBChapter(id: idref, title: chapterTitle, fileURL: fileURL))
        }
        return (delegate.title, delegate.author, chapters)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let lower = elementName.lowercased()
        currentElement = lower
        currentText = ""

        if lower == "item",
           let id = attributeDict["id"],
           let href = attributeDict["href"] {
            manifest[id] = href
            if let props = attributeDict["properties"], props.split(separator: " ").contains("nav") {
                navHref = href
            }
            if attributeDict["media-type"]?.lowercased() == "application/x-dtbncx+xml" {
                ncxHref = href
            }
        } else if lower == "spine",
                  let toc = attributeDict["toc"] {
            spineTocID = toc
        } else if lower == "itemref",
                  let idref = attributeDict["idref"] {
            spineIDs.append(idref)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = elementName.lowercased()
        if !trimmed.isEmpty {
            if lower == "dc:title" || lower == "title", title == nil {
                title = trimmed
            } else if lower == "dc:creator" || lower == "creator", author == nil {
                author = trimmed
            }
        }
        currentElement = ""
        currentText = ""
    }
}

private final class NCXTOCParser: NSObject, XMLParserDelegate {
    private let baseDirectory: URL
    private var titlesByPath: [String: String] = [:]
    private var inNavLabelText = false
    private var currentLabel = ""
    private var pendingLabel: String?

    init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    static func parse(data: Data, baseDirectory: URL) -> [String: String] {
        let delegate = NCXTOCParser(baseDirectory: baseDirectory)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.titlesByPath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let lower = elementName.lowercased()
        if lower == "text" {
            inNavLabelText = true
            currentLabel = ""
        } else if lower == "content", let src = attributeDict["src"] {
            let decoded = src.removingPercentEncoding ?? src
            let clean = decoded.components(separatedBy: "#").first ?? decoded
            let fullPath = baseDirectory.appendingPathComponent(clean).standardizedFileURL.path
            if let label = pendingLabel, !label.isEmpty, titlesByPath[fullPath] == nil {
                titlesByPath[fullPath] = label
            }
            pendingLabel = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inNavLabelText {
            currentLabel += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "text" {
            inNavLabelText = false
            let trimmed = currentLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                pendingLabel = trimmed
            }
        }
    }
}

private final class NavHTMLTOCParser: NSObject, XMLParserDelegate {
    private let baseDirectory: URL
    private var titlesByPath: [String: String] = [:]
    private var currentHref: String?
    private var currentText = ""

    init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    static func parse(data: Data, baseDirectory: URL) -> [String: String] {
        let delegate = NavHTMLTOCParser(baseDirectory: baseDirectory)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.titlesByPath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if elementName.lowercased() == "a", let href = attributeDict["href"] {
            currentHref = href
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if currentHref != nil {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "a", let href = currentHref {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = href.removingPercentEncoding ?? href
            let clean = decoded.components(separatedBy: "#").first ?? decoded
            let fullPath = baseDirectory.appendingPathComponent(clean).standardizedFileURL.path
            if !trimmed.isEmpty && titlesByPath[fullPath] == nil {
                titlesByPath[fullPath] = trimmed
            }
            currentHref = nil
            currentText = ""
        }
    }
}
