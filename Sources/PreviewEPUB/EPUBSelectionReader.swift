import Foundation
import PreviewCore
import WebKit

public struct EPUBLiveSelection: Equatable, Sendable {
    public let text: String
    /// The page the text is on. A link inside the book can lead away from the reader's current chapter.
    public let pageURL: URL
    /// Its first words, for a link that finds the passage again. `nil` when there are no words to look for.
    public let opening: EPUBTextRevealRequest?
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
            EPUBPassageScript.functions + """
            const selection = window.getSelection();
            if (!selection || selection.isCollapsed) return null;
            let opening = {};
            // Without them the quote is still copied, with a link to its chapter.
            try { opening = openingWords(selection.getRangeAt(0)); } catch {}
            return { text: selection.toString(), page: location.href, ...opening };
            """,
            contentWorld: EPUBWebView.Coordinator.readerWorld
        ) as? [String: Any]
        guard let text = result?["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let pageURL = (result?["page"] as? String).flatMap(URL.init(string:)),
              self.webView === webView, webView.url?.path == pageURL.path else { return nil }
        let opening = (result?["opening"] as? String).flatMap { words in
            words.isEmpty ? nil : EPUBTextRevealRequest(text: words, occurrence: result?["occurrence"] as? Int ?? 0)
        }
        return EPUBLiveSelection(text: text, pageURL: pageURL, opening: opening)
    }

    /// Asks how to print the chapter on screen, then prints it.
    public func printChapter(title: String) {
        guard let window = webView?.window, let operation = printOperation(title: title) else { return }
        // WebKit lays out its pages while the panel is up, which a plain `run()` would block.
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func printOperation(title: String, info shared: NSPrintInfo = .shared) -> NSPrintOperation? {
        guard let webView else { return nil }
        let info = shared.copy() as? NSPrintInfo ?? shared
        info.isVerticallyCentered = false
        let operation = webView.printOperation(with: info)
        // WebKit gives its print view no size, and AppKit then finds no pages.
        operation.view?.frame = NSRect(origin: .zero, size: info.paperSize)
        operation.jobTitle = title
        return operation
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
