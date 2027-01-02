import AppKit
import PreviewCore

/// `[text][name]` and `[name]`, with the addresses that `[name]: address` gives them elsewhere in the note.
struct MarkdownReferences {
    private(set) var definitions: [NSRange] = []
    private(set) var links: [(range: NSRange, target: String)] = []

    private static let definition = try! NSRegularExpression(
        pattern: #"^ {0,3}\[([^\[\]^\n][^\[\]\n]*)\]:[ \t]*(?:<([^<>\n]+)>|([^\s<]\S*))(?:[ \t]+(?:"[^"\n]*"|'[^'\n]*'|\([^()\n]*\)))?[ \t]*$"#, options: .anchorsMatchLines)
    private static let link = try! NSRegularExpression(
        pattern: #"(?<![!\[\]\\])\[([^\[\]^\n][^\[\]\n]*)\](?:\[([^\[\]\n]*)\])?(?![\[(:\]])"#)

    static func key(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    init(_ text: String) {
        let source = text as NSString, all = NSRange(location: 0, length: source.length)
        var targets: [String: String] = [:]
        for match in Self.definition.matches(in: text, range: all) {
            let address = match.range(at: 2).location == NSNotFound ? match.range(at: 3) : match.range(at: 2)
            definitions.append(match.range)
            let name = Self.key(source.substring(with: match.range(at: 1)))
            if targets[name] == nil { targets[name] = source.substring(with: address) }
        }
        guard !targets.isEmpty else { return }
        for match in Self.link.matches(in: text, range: all) {
            let second = match.range(at: 2)
            let name = second.location == NSNotFound || second.length == 0 ? match.range(at: 1) : second
            if let target = targets[Self.key(source.substring(with: name))] { links.append((match.range, target)) }
        }
    }
}

/// An inline element that the editor can show without its tags.
struct MarkdownInlineHTML {
    let name: String
    /// The lengths of its two tags.
    let opening: Int
    let closing: Int

    private static let names: Set = ["sub", "sup", "u", "ins", "b", "strong", "i", "em", "s", "del", "strike", "mark", "kbd", "code",
                                     "a", "span", "font", "small", "big", "abbr", "cite", "q", "var", "samp"]

    init?(_ source: String) {
        guard let open = source.firstIndex(of: ">"), let close = source.range(of: "</", options: .backwards),
              open < close.lowerBound, let name = Self.name(source) else { return nil }
        self.name = name
        opening = source[...open].utf16.count
        closing = source[close.lowerBound...].utf16.count
        if source.utf16.count < opening + closing { return nil }
    }

    static func name(_ tag: String) -> String? {
        let name = tag.drop { $0 == "<" || $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
        return names.contains(name) ? name : nil
    }

    func attribute(_ name: String, in source: String) -> String? {
        guard case let .startTag(_, _, attributes, _)? = MarkdownHTMLSanitizer.tokenize(String(source.prefix(opening))).first else { return nil }
        return attributes.first { $0.name.lowercased() == name }?.value
    }

    /// Pictures written as `<img src="…" width="…">`.
    static func images(in text: String, tags: [NSRange]) -> [MarkdownParsedImage] {
        let source = text as NSString
        let images = tags.filter { source.substring(with: $0).lowercased().hasPrefix("<img") }
        guard !images.isEmpty else { return [] }
        let drawn = MarkdownStructure.parse(text).htmlElements.map(\.range)
        return images.compactMap { range in
            let tag = source.substring(with: range)
            guard !drawn.contains(where: { NSIntersectionRange($0, range).length > 0 }),
                  case let .startTag(_, _, attributes, _)? = MarkdownHTMLSanitizer.tokenize(tag).first else { return nil }
            func value(_ name: String) -> String? { attributes.first { $0.name.lowercased() == name }?.value }
            guard let address = value("src"), !address.isEmpty else { return nil }
            let width = value("width").flatMap { text -> Double? in
                // A share of the usual width of a note.
                text.hasSuffix("%") ? Double(text.dropLast()).map { $0 * 7 } : Double(text.replacingOccurrences(of: "px", with: ""))
            }
            let lower = address.lowercased()
            return MarkdownParsedImage(
                rawSyntax: tag, destination: address, altText: value("alt") ?? "", requestedWidthPt: width.flatMap { $0 > 0 ? $0 : nil },
                isWikilink: false, isRemote: lower.hasPrefix("https://") || lower.hasPrefix("http://"),
                lineNumber: 0, rangeLocation: range.location, rangeLength: range.length
            )
        }
    }

    static func isLineBreak(_ tag: String) -> Bool {
        tag.range(of: #"^<br\s*/?>$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func color(inStyle style: String) -> String? {
        for rule in style.split(separator: ";") {
            let parts = rule.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].lowercased() == "color" { return parts[1] }
        }
        return nil
    }

    static func color(named name: String) -> NSColor? {
        let names: [String: UInt32] = [
            "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF, "orange": 0xFFA500, "purple": 0x800080, "yellow": 0xFFFF00,
            "pink": 0xFFC0CB, "gray": 0x808080, "grey": 0x808080, "brown": 0xA52A2A, "cyan": 0x00FFFF, "magenta": 0xFF00FF,
            "black": 0x000000, "white": 0xFFFFFF, "teal": 0x008080, "navy": 0x000080, "gold": 0xFFD700, "crimson": 0xDC143C,
            "lime": 0x00FF00, "maroon": 0x800000, "olive": 0x808000, "tomato": 0xFF6347, "violet": 0xEE82EE, "silver": 0xC0C0C0
        ]
        var value = names[name.lowercased()]
        if value == nil, name.hasPrefix("#") {
            var digits = String(name.dropFirst())
            if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
            if digits.count == 6 { value = UInt32(digits, radix: 16) }
        }
        guard let value else { return nil }
        let red = CGFloat((value >> 16) & 255), green = CGFloat((value >> 8) & 255), blue = CGFloat(value & 255)
        return NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    /// Where each tag of a paragraph is closed again.
    static func elements(_ tags: [NSRange], in source: NSString) -> [NSRange] {
        var open: [(name: String, range: NSRange)] = [], found: [NSRange] = []
        for tag in tags {
            let text = source.substring(with: tag)
            guard let name = name(text), !text.hasSuffix("/>") else { continue }
            guard text.hasPrefix("</") else { open.append((name, tag)); continue }
            guard let index = open.lastIndex(where: { $0.name == name }) else { continue }
            let range = NSUnionRange(open[index].range, tag)
            open.removeSubrange(index...)
            if source.range(of: #"\n[ \t]*\n"#, options: .regularExpression, range: range).location == NSNotFound { found.append(range) }
        }
        return found.sorted { $0.location < $1.location }
    }
}

enum MarkdownAddress {
    private static let pattern = try! NSRegularExpression(
        pattern: #"<(?:https?://|mailto:)[^\s<>]+>|(?<![\p{L}\p{N}])https?://[^\s<>]+"#, options: .caseInsensitive)

    /// `<https://…>` with its brackets, and bare web addresses without the punctuation that follows them.
    static func ranges(in source: NSString) -> [NSRange] {
        pattern.matches(in: source as String, range: NSRange(location: 0, length: source.length)).compactMap { match in
            guard source.character(at: match.range.location) != 60 else { return match.range }
            var address = Substring(source.substring(with: match.range))
            while let last = address.last, ".,:;!?'\"*_~]|`".contains(last)
                    || last == ")" && address.filter({ $0 == ")" }).count > address.filter({ $0 == "(" }).count { address.removeLast() }
            return address.count > 8 ? NSRange(location: match.range.location, length: address.utf16.count) : nil
        }
    }
}
