import CryptoKit
import Foundation

/// The file a link in a book leads to. `C%23.xhtml#top` is the file `C#.xhtml`, so the fragment goes first.
func epubFilePath(_ href: String) -> String {
    let path = String(href.prefix { $0 != "#" })
    return path.removingPercentEncoding ?? path
}

struct EPUBContentsTitles {
    /// The first entry for each file, from any list in the contents.
    private(set) var titles: [String: String] = [:]
    private var chapters: [String: (title: String, level: Int)] = [:]
    private var sharedFiles: Set<String> = []

    /// `level` is the entry's depth in the table of contents, or `nil` in another list, such as the page numbers.
    mutating func add(_ title: String, path: String, level: Int?) {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if titles[path] == nil { titles[path] = title }
        guard let level else { return }
        guard let first = chapters[path] else {
            chapters[path] = (title, level)
            return
        }
        // A deeper entry is a section of the same chapter.
        if level <= first.level, title != first.title { sharedFiles.insert(path) }
    }

    /// `nil` when the file holds several chapters, because the first title could name the wrong one.
    func chapterTitle(for path: String) -> String? {
        sharedFiles.contains(path) ? nil : chapters[path]?.title
    }
}

final class NCXTOCParser: NSObject, XMLParserDelegate {
    let baseDirectory: URL
    private var contents = EPUBContentsTitles()
    private var level = 0
    private var inNavLabelText = false
    private var currentLabel = ""
    private var pendingLabel: String?

    init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    static func parse(data: Data, baseDirectory: URL) -> EPUBContentsTitles {
        let delegate = NCXTOCParser(baseDirectory: baseDirectory)
        let parser = EPUBEntities.parser(for: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.contents
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let lower = elementName.lowercased()
        if lower == "navpoint" {
            level += 1
        } else if lower == "text" {
            inNavLabelText = true
            currentLabel = ""
        } else if lower == "content", let src = attributeDict["src"] {
            let fullPath = baseDirectory.appendingPathComponent(epubFilePath(src)).standardizedFileURL.path
            if let label = pendingLabel, !label.isEmpty {
                contents.add(label, path: fullPath, level: level > 0 ? level : nil)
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
        if elementName.lowercased() == "navpoint" {
            level -= 1
        } else if elementName.lowercased() == "text" {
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
    private var contents = EPUBContentsTitles()
    private var level = 0
    private var isInTableOfContents = false
    private var currentHref: String?
    var currentText = ""

    init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    static func parse(data: Data, baseDirectory: URL) -> EPUBContentsTitles {
        let delegate = NavHTMLTOCParser(baseDirectory: baseDirectory)
        let parser = EPUBEntities.parser(for: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.contents
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let lower = elementName.lowercased()
        if lower == "nav" {
            isInTableOfContents = attributeDict["epub:type"]?.split(whereSeparator: \.isWhitespace).contains("toc") == true
            level = 0
        } else if lower == "ol" {
            level += 1
        } else if lower == "a", let href = attributeDict["href"] {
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
        let lower = elementName.lowercased()
        if lower == "nav" {
            isInTableOfContents = false
        } else if lower == "ol" {
            level -= 1
        } else if lower == "a", let href = currentHref {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let fullPath = baseDirectory.appendingPathComponent(epubFilePath(href)).standardizedFileURL.path
            if !trimmed.isEmpty {
                contents.add(trimmed, path: fullPath, level: isInTableOfContents ? level : nil)
            }
            currentHref = nil
            currentText = ""
        }
    }
}
