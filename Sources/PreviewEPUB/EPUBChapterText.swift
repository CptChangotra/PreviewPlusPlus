import Foundation

public struct EPUBTextRevealRequest: Equatable, Sendable {
    public let text: String
    public let occurrence: Int

    public init(text: String, occurrence: Int = 0) {
        self.text = text
        self.occurrence = occurrence
    }
}

public enum EPUBChapterText {
    public static func read(from url: URL) throws -> String {
        try read(from: Data(contentsOf: url))
    }

    static func read(from data: Data) throws -> String {
        let delegate = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        if parser.parse(), !delegate.text.isEmpty { return delegate.text }
        guard let source = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return source
            .replacingOccurrences(of: #"(?is)<(script|style|head)\b[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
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
        let preceding = source.substring(to: range.location)
        return EPUBTextRevealRequest(text: match, occurrence: preceding.components(separatedBy: match).count - 1)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private var ignoredDepth = 0
        private var hasBody = false
        var text = ""

        private let blocks: Set<String> = ["p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "pre", "br", "section"]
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
