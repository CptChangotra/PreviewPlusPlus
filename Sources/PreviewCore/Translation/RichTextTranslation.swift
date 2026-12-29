import AppKit

/// The passages of a rich text document. Each translated word gets the font and color of the words it stands for.
public struct RichTextTranslation {
    public let source: NSAttributedString
    public let segments: [TranslationSegment]
    /// For each passage, what most of it looks like, followed by its other formats.
    private let formats: [[[NSAttributedString.Key: Any]]]

    public init(_ source: NSAttributedString) {
        // The document goes on changing while this is read.
        let source = NSAttributedString(attributedString: source)
        let text = source.string as NSString
        var segments: [TranslationSegment] = []
        var formats: [[[NSAttributedString.Key: Any]]] = []
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            let range = Self.content(of: line, in: text)
            guard range.length > 0 else { return }
            var found: [(look: Look, attributes: [NSAttributedString.Key: Any], length: Int)] = []
            var pieces: [(text: String, format: Int, isKept: Bool)] = []
            let addresses = TranslationAddress.ranges(in: source.string, range)
            source.enumerateAttributes(in: range) { attributes, range, _ in
                let look = Look(attributes)
                let format = found.firstIndex { $0.look == look } ?? found.count
                if format == found.count { found.append((look, attributes, 0)) }
                found[format].length += range.length
                let isPicture = attributes[.attachment] != nil
                var start = range.location
                while start < range.upperBound {
                    let address = addresses.first { $0.upperBound > start }
                    let isAddress = address.map { $0.location <= start } ?? false
                    let end = min(range.upperBound, (isAddress ? address?.upperBound : address?.location) ?? range.upperBound)
                    let part = text.substring(with: NSRange(location: start, length: end - start))
                    if let last = pieces.last, last.format == format, last.isKept == isAddress, !isPicture {
                        pieces[pieces.count - 1].text += part
                    } else {
                        pieces.append((part, format, isPicture || isAddress))
                    }
                    start = end
                }
            }
            // The most common format needs no mark, so a translator has less to keep track of.
            let main = found.indices.max { found[$0].length < found[$1].length } ?? 0
            let order = [main] + found.indices.filter { $0 != main }
            let runs = pieces.map { piece in
                TranslationRun(piece.text, style: piece.format == main ? nil : order.firstIndex(of: piece.format), isKept: piece.isKept)
            }
            guard runs.hasWords else { return }
            let links = order.indices.filter { $0 > 0 && found[order[$0]].attributes[.link] != nil }
            segments.append(.init(range: range, runs: runs, links: Set(links)))
            formats.append(order.map { found[$0].attributes })
        }
        self.source = source
        self.segments = segments
        self.formats = formats
    }

    public func replacement(for index: Int, runs: [TranslationRun]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in runs {
            // Spaces at the edge of a link or an underlined word would show.
            let text = run.text
            let start = text.firstIndex { !$0.isWhitespace } ?? text.endIndex
            let end = text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? start
            for (part, style) in [(text[..<start], nil), (text[start..<end], run.style), (text[end...], nil)] where !part.isEmpty {
                let style = style.flatMap { formats[index].indices.contains($0) ? $0 : nil } ?? 0
                var attributes = formats[index][style]
                if !run.isKept { attributes[.attachment] = nil }
                result.append(NSAttributedString(string: String(part), attributes: attributes))
            }
        }
        return result
    }

    private static let marker = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:[•◦▪‣⁃·*–—-]|\d{1,3}[.)])\s+|[A-Za-z]{1,4}[.)]\t+)?"#
    )

    /// The line without its bullet or number. Rich text writes those out.
    private static func content(of line: NSRange, in text: NSString) -> NSRange {
        let start = marker.firstMatch(in: text as String, options: .anchored, range: line)?.range.upperBound ?? line.location
        return NSRange(location: start, length: line.upperBound - start).trimmed(in: text)
    }

    /// What a reader can see. Spacing between letters and other traces of editing would cut a sentence into scraps.
    private struct Look: Equatable {
        private static let keys: [NSAttributedString.Key] = [
            .font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle, .superscript,
            .baselineOffset, .link, .attachment, .shadow, .strokeWidth
        ]
        private let values: [NSObject?]

        init(_ attributes: [NSAttributedString.Key: Any]) {
            values = Self.keys.map { attributes[$0] as? NSObject }
        }
    }
}
