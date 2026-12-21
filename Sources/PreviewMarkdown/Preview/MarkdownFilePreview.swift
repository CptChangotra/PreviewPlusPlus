import AppKit
import WebKit

/// One Markdown file, shown read-only by Finder's Quick Look.
/// The system only lets the preview read the file itself, so pictures appear as labels. Nothing loads from the network.
@MainActor
public final class MarkdownFilePreview {
    /// Long enough for real notes, short enough that a huge file still opens at once.
    nonisolated static let maxBytes = 512_000

    public let view: NSView
    let webView: WKWebView
    private let loader = OffscreenWebViewLoadDelegate()
    private let links = LinkPolicy()
    private(set) var enhancements: Task<Void, Never>?

    public init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        MarkdownCodeCopy().install(in: config.userContentController)
        // WebKit connects to a clicked link's website even when the click is then refused. Without an address it can't.
        config.userContentController.addUserScript(WKUserScript(
            source: "for (const link of document.querySelectorAll('a[href]:not([href^=\"#\"]), area[href]')) link.removeAttribute('href')",
            injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .world(name: "PreviewPlusPlus.FilePreview")
        ))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 900), configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false
        let sheet = Sheet(frame: webView.frame)
        sheet.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: sheet.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            webView.topAnchor.constraint(equalTo: sheet.topAnchor),
            webView.bottomAnchor.constraint(equalTo: sheet.bottomAnchor)
        ])
        view = sheet
    }

    isolated deinit { enhancements?.cancel() }

    /// Returns when the text is on the page. Math and diagrams follow.
    public func load(_ url: URL) async throws {
        enhancements?.cancel()
        let title = url.lastPathComponent
        let accent = MarkdownStyle.webAccent
        let html = try await Task.detached(priority: .userInitiated) {
            let file = try Self.read(url)
            return Self.document(file.text, isCut: file.isCut, title: title, accent: accent)
        }.value
        webView.navigationDelegate = loader
        try await loader.load(html: html, baseURL: nil, in: webView)
        webView.navigationDelegate = links
        enhancements = Task { [webView] in
            if MathJaxPreview.hasMath(html) { try? await MathJaxPreview.render(in: webView) }
            guard !Task.isCancelled, MermaidPreview.hasDiagrams(html) else { return }
            do { try await MermaidPreview.render(in: webView) } catch where !Task.isCancelled {
                await MermaidPreview.showUnavailable(in: webView)
            } catch {}
        }
    }

    nonisolated static func document(_ markdown: String, isCut: Bool, title: String, accent: String) -> String {
        var context = MarkdownHTMLRenderContext(isInsideWorkspace: true, loadRemoteImages: false, resolveImageURL: { _, _ in nil })
        context.readsOnlyTheNote = true
        context.accent = accent
        let renderer = MarkdownHTMLRenderer(context: context)
        var body = renderer.renderBodyHTML(markdown)
        if isCut { body += "\n<hr><p class=\"preview-end\"><em>This preview stops here. Open the file to read the rest.</em></p>" }
        return renderer.renderDocument(bodyHTML: body, title: title)
    }

    nonisolated static func read(_ url: URL, maxBytes: Int = maxBytes) throws -> (text: String, isCut: Bool) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        let isCut = data.count > maxBytes
        if isCut { data = data.prefix(maxBytes) }
        // A cut can fall inside a character of up to four bytes.
        for dropped in 0..<(isCut ? 4 : 1) {
            if let text = String(data: data.dropLast(dropped), encoding: .utf8) { return (text, isCut) }
        }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard let text = String(data: data, encoding: isUTF16 ? .utf16 : .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return (text, isCut)
    }

    /// The document color of the app, in light and dark.
    private final class Sheet: NSView {
        override func draw(_ dirtyRect: NSRect) {
            MarkdownStyle.background.setFill()
            dirtyRect.fill()
        }
    }

    /// Jumps within the note work. Everything else stays put, so a preview never turns into another page.
    private final class LinkPolicy: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let url = action.request.url
            decisionHandler(url?.scheme == "about" && url?.fragment?.isEmpty == false ? .allow : .cancel)
        }
    }
}
