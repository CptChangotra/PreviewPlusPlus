import CryptoKit
import Foundation
import PreviewCore

final class ContainerXMLParser: NSObject, XMLParserDelegate {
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
           let rawPath = attributeDict["full-path"],
           rootfilePath == nil {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                rootfilePath = trimmed
            }
        }
    }
}

final class OPFPackageParser: NSObject, XMLParserDelegate {
    struct ParsedPackage {
        let title: String?
        let author: String?
        let chapters: [EPUBChapter]
        let progressionDirection: EPUBPageProgressionDirection
        let isFixedLayout: Bool
        let renditionSpread: String?
        let coverURL: URL?
        let contentsURL: URL?
    }

    let opfDirectory: URL
    var title: String?
    var author: String?
    var progressionDirection: EPUBPageProgressionDirection = .defaultDirection
    var isFixedLayout = false
    var renditionSpread: String?
    private var currentElement: String = ""
    private var currentMetaProperty: String?
    var currentText: String = ""
    private var manifest: [String: String] = [:]
    private var spineItems: [(idref: String, properties: Set<String>)] = []
    private var navHref: String?
    private var ncxHref: String?
    private var spineTocID: String?
    private var coverHref: String?
    private var coverID: String?

    init(opfDirectory: URL) {
        self.opfDirectory = opfDirectory
    }

    /// Paths in the package come from the book, so any that leave `bookRoot` are ignored.
    static func parse(data: Data, opfDirectory: URL, bookRoot: URL) -> ParsedPackage {
        func isInBook(_ url: URL) -> Bool {
            WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: bookRoot)
        }
        let delegate = OPFPackageParser(opfDirectory: opfDirectory)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var tocTitles: [String: String] = [:]
        if let navHref = delegate.navHref {
            let navURL = opfDirectory.appendingPathComponent(navHref.removingPercentEncoding ?? navHref)
            if isInBook(navURL), let navData = try? Data(contentsOf: navURL) {
                let navBase = navURL.deletingLastPathComponent()
                for (path, label) in NavHTMLTOCParser.parse(data: navData, baseDirectory: navBase) {
                    tocTitles[path] = label
                }
            }
        }
        let resolvedNcxHref = delegate.ncxHref ?? delegate.spineTocID.flatMap { delegate.manifest[$0] }
        if tocTitles.isEmpty, let ncxHref = resolvedNcxHref {
            let ncxURL = opfDirectory.appendingPathComponent(ncxHref.removingPercentEncoding ?? ncxHref)
            if isInBook(ncxURL), let ncxData = try? Data(contentsOf: ncxURL) {
                let ncxBase = ncxURL.deletingLastPathComponent()
                for (path, label) in NCXTOCParser.parse(data: ncxData, baseDirectory: ncxBase) {
                    tocTitles[path] = label
                }
            }
        }

        func bookFile(_ href: String?) -> URL? {
            guard let href, let path = (href.removingPercentEncoding ?? href).components(separatedBy: "#").first else { return nil }
            let url = opfDirectory.appendingPathComponent(path).standardizedFileURL
            return isInBook(url) ? url : nil
        }

        var chapters: [EPUBChapter] = []
        for (idx, item) in delegate.spineItems.enumerated() {
            guard let href = delegate.manifest[item.idref] else { continue }
            let decodedHref = href.removingPercentEncoding ?? href
            let cleanHref = decodedHref.components(separatedBy: "#").first ?? decodedHref
            let fileURL = opfDirectory.appendingPathComponent(cleanHref).standardizedFileURL
            guard isInBook(fileURL) else { continue }
            let stem = fileURL.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            let fallbackTitle = stem.isEmpty ? "Chapter \(idx + 1)" : stem.capitalized
            let chapterTitle = tocTitles[fileURL.path] ?? fallbackTitle
            chapters.append(EPUBChapter(id: item.idref, title: chapterTitle, fileURL: fileURL, properties: item.properties))
        }
        return ParsedPackage(
            title: delegate.title,
            author: delegate.author,
            chapters: chapters,
            progressionDirection: delegate.progressionDirection,
            isFixedLayout: delegate.isFixedLayout,
            renditionSpread: delegate.renditionSpread,
            coverURL: bookFile(delegate.coverHref ?? delegate.coverID.flatMap { delegate.manifest[$0] }),
            contentsURL: bookFile(delegate.navHref)
        )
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
        currentMetaProperty = attributeDict["property"]?.lowercased()
        currentText = ""

        if lower == "item",
           let id = attributeDict["id"],
           let href = attributeDict["href"] {
            manifest[id] = href
            if let props = attributeDict["properties"], props.split(separator: " ").contains("nav") {
                navHref = href
            }
            if let props = attributeDict["properties"], props.split(separator: " ").contains("cover-image") {
                coverHref = href
            }
            if attributeDict["media-type"]?.lowercased() == "application/x-dtbncx+xml" {
                ncxHref = href
            }
        } else if lower == "meta" {
            let name = attributeDict["name"]?.lowercased()
            let content = attributeDict["content"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if name == "cover" { coverID = attributeDict["content"] }
            if name == "fixed-layout", content == "true" {
                isFixedLayout = true
            } else if name == "rendition:layout", content == "pre-paginated" {
                isFixedLayout = true
            } else if name == "rendition:spread", let content, !content.isEmpty {
                renditionSpread = content
            }
        } else if lower == "spine" {
            if let toc = attributeDict["toc"] {
                spineTocID = toc
            }
            if let ppd = attributeDict["page-progression-direction"]?.lowercased() {
                switch ppd {
                case "ltr": progressionDirection = .ltr
                case "rtl": progressionDirection = .rtl
                default: progressionDirection = .defaultDirection
                }
            }
        } else if lower == "itemref",
                  let idref = attributeDict["idref"] {
            let props = Set((attributeDict["properties"] ?? "")
                .split(whereSeparator: \.isWhitespace)
                .map { String($0).lowercased() })
            spineItems.append((idref, props))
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
            } else if lower == "meta", let metaProp = currentMetaProperty {
                let loweredValue = trimmed.lowercased()
                if metaProp == "rendition:layout", loweredValue == "pre-paginated" {
                    isFixedLayout = true
                } else if metaProp == "rendition:spread" {
                    renditionSpread = loweredValue
                }
            }
        }
        currentElement = ""
        currentMetaProperty = nil
        currentText = ""
    }
}
