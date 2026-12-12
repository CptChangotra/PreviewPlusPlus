import CryptoKit
import Foundation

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
           let fullPath = attributeDict["full-path"],
           rootfilePath == nil {
            rootfilePath = fullPath
        }
    }
}

final class OPFPackageParser: NSObject, XMLParserDelegate {
    let opfDirectory: URL
    var title: String?
    var author: String?
    private var currentElement: String = ""
    var currentText: String = ""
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
