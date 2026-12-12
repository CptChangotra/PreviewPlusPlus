import CryptoKit
import Foundation

final class NCXTOCParser: NSObject, XMLParserDelegate {
    let baseDirectory: URL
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

final class NavHTMLTOCParser: NSObject, XMLParserDelegate {
    let baseDirectory: URL
    private var titlesByPath: [String: String] = [:]
    private var currentHref: String?
    var currentText = ""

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
