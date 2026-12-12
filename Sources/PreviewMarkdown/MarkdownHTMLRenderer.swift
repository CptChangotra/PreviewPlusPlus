import Foundation
import os

/// Pure-Swift Markdown-to-HTML renderer producing a soothing, native macOS WebKit document.
public struct MarkdownHTMLRenderer: Sendable {
    let baseDirectoryURL: URL?
    let context: MarkdownHTMLRenderContext

    public init(baseDirectoryURL: URL? = nil) {
        self.baseDirectoryURL = baseDirectoryURL
        self.context = MarkdownHTMLRenderContext(
            baseDirectoryURL: baseDirectoryURL,
            isInsideWorkspace: true,
            loadRemoteImages: true
        )
    }

    public init(context: MarkdownHTMLRenderContext) {
        self.baseDirectoryURL = context.baseDirectoryURL
        self.context = context
    }

    func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let regexCache = OSAllocatedUnfairLock(initialState: [String: NSRegularExpression]())

    func replacingRegex(_ pattern: String, in input: String, transform: ([String]) -> String) -> String {
        let compiled: NSRegularExpression? = Self.regexCache.withLock { cache in
            if let cached = cache[pattern] { return cached }
            let regex = try? NSRegularExpression(pattern: pattern)
            cache[pattern] = regex
            return regex
        }
        guard let regex = compiled else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }

        let mutable = NSMutableString(string: input)
        for match in matches.reversed() {
            var groups: [String] = []
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location != NSNotFound ? ns.substring(with: r) : "")
            }
            mutable.replaceCharacters(in: match.range, with: transform(groups))
        }
        return mutable as String
    }
}
