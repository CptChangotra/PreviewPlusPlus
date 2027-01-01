import Foundation
import PreviewCore

public struct EPUBTextRevealRequest: Equatable, Sendable {
    public let text: String
    public let occurrence: Int

    public init(text: String, occurrence: Int = 0) {
        self.text = text
        self.occurrence = occurrence
    }
}

/// One hit of a find in the open book: the chapter it is in, and what the reader selects there.
public struct EPUBFindMatch: Equatable, Sendable {
    public let chapter: Int
    public let request: EPUBTextRevealRequest

    public init(chapter: Int, request: EPUBTextRevealRequest) {
        self.chapter = chapter
        self.request = request
    }
}

public enum EPUBChapterText {
    public static func read(from url: URL) throws -> String {
        try read(from: Data(contentsOf: url))
    }

    /// Every match in the book, in reading order. Reads the chapter files, so call it off the main thread.
    /// An unreadable chapter is skipped; cancelling returns what was found so far.
    public static func matches(of pattern: DocumentSearchPattern, inChapters chapterURLs: [URL], limit: Int = 10_000) -> [EPUBFindMatch] {
        var found: [EPUBFindMatch] = []
        for (index, url) in chapterURLs.enumerated() {
            guard !Task.isCancelled, found.count < limit else { break }
            guard let text = try? read(from: url) else { continue }
            for range in pattern.ranges(in: text, limit: limit - found.count) {
                found.append(EPUBFindMatch(chapter: index, request: revealRequest(for: range, in: text)))
            }
        }
        return found
    }

    static func read(from data: Data) throws -> String {
        let delegate = Reader()
        let parser = EPUBEntities.parser(for: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        if parser.parse(), !delegate.text.isEmpty { return delegate.text }
        guard let source = String(data: EPUBEntities.numbered(data), encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        let text = source
            .replacingOccurrences(of: #"(?is)<(script|style|head)\b[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
        return EPUBEntities.decoded(text)
    }

    public static func revealRequest(for range: NSRange, in text: String) -> EPUBTextRevealRequest {
        let source = text as NSString
        guard range.location != NSNotFound,
              range.location >= 0,
              range.length >= 0,
              range.upperBound <= source.length else {
            return EPUBTextRevealRequest(text: "", occurrence: 0)
        }
        let match = source.substring(with: range)
        // Counted as the page counts them: every place the words start, also inside another match.
        var occurrence = 0
        var next = 0
        while next < range.location {
            let found = source.range(of: match, options: .literal, range: NSRange(location: next, length: range.upperBound - next))
            guard found.location < range.location else { break }
            occurrence += 1
            next = found.location + 1
        }
        return EPUBTextRevealRequest(text: match, occurrence: occurrence)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private var ignoredDepth = 0
        private var hasBody = false
        var text = ""

        private let blocks: Set<String> = ["p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "br", "section",
                                           "td", "th", "caption", "dt", "dd", "figure", "figcaption", "article", "aside", "header", "footer", "nav", "main", "address"]
        private let ignored: Set<String> = ["head", "script", "style"]

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let name = elementName.lowercased()
            if ignoredDepth > 0 || ignored.contains(name) { ignoredDepth += 1; return }
            if name == "body" { hasBody = true; text = "" }
            if blocks.contains(name) { addLineBreak() }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            if ignoredDepth > 0 { ignoredDepth -= 1; return }
            if blocks.contains(elementName.lowercased()) { addLineBreak() }
            if elementName.lowercased() == "body", hasBody { ignoredDepth = 1 }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if ignoredDepth == 0 { text += string }
        }

        private func addLineBreak() {
            if !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        }
    }
}
