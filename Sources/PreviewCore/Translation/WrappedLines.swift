import Foundation

/// Tells a line that was only broken to fit a width from one that ends on purpose. A sentence translated in halves
/// reads badly, and lines of an address or a poem joined into one read worse.
public struct WrappedLines {
    /// The longest line of the whole document, if all of them stay within a usual width.
    private let documentWidth: Int?

    public init(allLines: some Sequence<Substring>) {
        let longest = allLines.map(Self.width).max() ?? 0
        documentWidth = longest <= 100 ? longest : nil
    }

    /// For lines that follow each other with nothing between them: whether each belongs with the next one.
    public func joins(_ lines: [Substring]) -> [Bool] {
        guard lines.count > 1 else { return [] }
        let own = lines.map(Self.width).max() ?? 0
        // Two lines alone say little about a width that the rest of the document doesn't share.
        guard let width = documentWidth ?? (lines.count > 2 ? own : nil), (40...100).contains(width), own <= 100 else {
            return Array(repeating: false, count: lines.count - 1)
        }
        return zip(lines, lines.dropFirst()).map { line, next in
            let next = next.drop(while: \.isWhitespace)
            let word = next.first?.isWide == true ? next.prefix(1) : next.prefix { !$0.isWhitespace && !$0.isWide }
            return Self.width(line) + 1 + Self.width(word) > width
        }
    }

    /// What goes between two joined lines.
    public static func space(between line: Substring, and next: Substring) -> String {
        line.last?.isWide == true && next.first?.isWide == true ? "" : " "
    }

    private static func width(_ line: Substring) -> Int { line.reduce(0) { $0 + ($1.isWide ? 2 : 1) } }
}
