import Foundation
import PreviewCore
import WebKit

public struct EPUBLiveSelection: Equatable, Sendable {
    public let text: String
    /// The page the text is on. A link inside the book can lead away from the reader's current chapter.
    public let pageURL: URL
}

/// Reads the selection straight from the page. The text the page reports on its own arrives late and is cut short.
@MainActor
public final class EPUBSelectionReader {
    weak var webView: WKWebView?

    public init() {}

    /// `nil` when nothing is selected, or when the page was replaced while it was being read.
    public func read() async -> EPUBLiveSelection? {
        guard let webView else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            """
            const selection = window.getSelection();
            return { text: selection && !selection.isCollapsed ? selection.toString() : '', page: location.href };
            """,
            contentWorld: EPUBWebView.Coordinator.readerWorld
        ) as? [String: String]
        guard let text = result?["text"], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pageURL = result?["page"].flatMap(URL.init(string:)),
              self.webView === webView, webView.url?.path == pageURL.path else { return nil }
        return EPUBLiveSelection(text: text, pageURL: pageURL)
    }
}

extension EPUBDocument {
    /// The chapter shown at `url`, or `nil` for a page outside the reading order.
    /// A file can be listed as several chapters, so `current` wins when it matches.
    public func chapterIndex(at url: URL, current: Int) -> Int? {
        let path = WorkspaceScopeGate.resolveCanonicalURL(url).path
        func matches(_ index: Int) -> Bool {
            WorkspaceScopeGate.resolveCanonicalURL(chapters[index].fileURL).path
                .compare(path, options: .caseInsensitive) == .orderedSame
        }
        if chapters.indices.contains(current), matches(current) { return current }
        return chapters.indices.first(where: matches)
    }
}
