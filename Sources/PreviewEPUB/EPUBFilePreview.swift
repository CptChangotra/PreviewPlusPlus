import AppKit
import ImageIO
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// What Finder's Quick Look shows for a book: cover, title, author and the first real chapter.
/// Like in the reader, a book gets no scripts and no network. Links only jump within the chapter.
@MainActor
public final class EPUBFilePreview {
    public let view: NSView
    let webView: WKWebView
    let cover = NSImageView()
    let titleLabel = NSTextField(wrappingLabelWithString: "")
    let authorLabel = NSTextField(wrappingLabelWithString: "")
    private let files = BookFiles()
    private let page = Page()

    public init() {
        let config = EPUBWebView.Coordinator.makeConfiguration()
        config.setURLSchemeHandler(files, forURLScheme: BookFiles.scheme)
        config.userContentController.addUserScript(WKUserScript(
            source: "const style = document.createElement('style'); style.textContent = `\(Self.pageStyle)`; document.documentElement.append(style)",
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .world(name: "PreviewPlusPlus.EPUB.FilePreview")
        ))
        config.userContentController.addUserScript(WKUserScript(
            source: Self.deadLinks, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .world(name: "PreviewPlusPlus.EPUB.FilePreview")
        ))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 760), configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = page

        titleLabel.font = .systemFont(ofSize: 22, weight: .bold)
        titleLabel.maximumNumberOfLines = 3
        authorLabel.font = .systemFont(ofSize: 14)
        authorLabel.textColor = .secondaryLabelColor
        authorLabel.maximumNumberOfLines = 2
        let names = NSStackView(views: [titleLabel, authorLabel])
        names.orientation = .vertical
        names.alignment = .leading
        names.spacing = 4
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.setContentHuggingPriority(.required, for: .horizontal)
        cover.setAccessibilityLabel("Cover")
        let header = NSStackView(views: [cover, names])
        header.spacing = 20
        header.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        let line = NSBox()
        line.boxType = .separator

        view = Sheet(frame: NSRect(x: 0, y: 0, width: 800, height: 900))
        for part in [header, line, webView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            part.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            part.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            line.topAnchor.constraint(equalTo: header.bottomAnchor),
            webView.topAnchor.constraint(equalTo: line.bottomAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            cover.heightAnchor.constraint(lessThanOrEqualToConstant: 150),
            cover.widthAnchor.constraint(lessThanOrEqualToConstant: 150)
        ])
    }

    /// Returns when the chapter is on the page.
    public func load(_ url: URL) async throws {
        let book = try await Task.detached(priority: .userInitiated) { try Book(url) }.value
        titleLabel.stringValue = book.title
        authorLabel.stringValue = book.author ?? ""
        authorLabel.isHidden = book.author == nil
        cover.image = book.cover.map { NSImage(cgImage: $0, size: Self.coverSize($0)) }
        cover.isHidden = book.cover == nil
        files.archive = book.archive
        // The page's own policy blocks remote content too, so a preview is safe even without these rules.
        if let rules = await EPUBWebView.Coordinator.remoteContentRules.value {
            webView.configuration.userContentController.add(rules)
        }
        try await page.load(BookFiles.url(for: book.chapterPath), in: webView)
    }

    private static func coverSize(_ image: CGImage) -> NSSize {
        let scale = 150 / CGFloat(max(image.width, image.height, 1))
        return NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    }

    /// WebKit connects to a clicked link's website even when the click is then refused, so links that lead away become plain text.
    private static let deadLinks = """
    for (const link of document.querySelectorAll('a[href], area[href]')) {
        const url = URL.parse(link.getAttribute('href'), document.baseURI);
        if (!url?.hash || url.protocol !== location.protocol || url.pathname !== location.pathname) link.removeAttribute('href');
    }
    """

    /// The reader's Original theme, in light and dark.
    private static let pageStyle: String = {
        func colors(isDark: Bool) -> String {
            let palette = EPUBTheme.auto.palette(isSystemDark: isDark)
            return ":root { --pp-text: \(palette.textHex); --pp-link: \(palette.linkHex); }"
        }
        return """
        :root { color-scheme: light dark; }
        \(colors(isDark: false))
        @media (prefers-color-scheme: dark) { \(colors(isDark: true)) * { background-color: transparent !important; } }
        html, body { background: transparent !important; }
        body { box-sizing: border-box !important; max-width: 720px !important; margin: 0 auto !important; padding: 24px 32px 48px !important; font-size: 17px; line-height: 1.5; }
        body, p, div, span, li, blockquote, dd, dt, td, th, h1, h2, h3, h4, h5, h6 { color: var(--pp-text) !important; }
        a[href] { color: var(--pp-link) !important; }
        img, svg, video { max-width: 100% !important; }
        img { height: auto; }
        """
    }()

    private final class Sheet: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            NSColor(EPUBTheme.auto.palette(isSystemDark: isDark).background).setFill()
            dirtyRect.fill()
        }

        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    }

    /// The parts of a book the preview needs.
    struct Book: Sendable {
        let archive: EPUBArchive
        let title: String
        let author: String?
        let cover: CGImage?
        let chapterPath: String

        init(_ url: URL) throws {
            let archive = try EPUBArchive(url: url)
            self.archive = archive
            let paths = archive.paths.sorted { ($0.split(separator: "/").count, $0) < ($1.split(separator: "/").count, $1) }
            // The package parser works with file addresses. This folder doesn't exist: only names inside the archive are ever read.
            let root = URL(fileURLWithPath: "/PreviewPlusPlusBook", isDirectory: true)
            func path(_ file: URL) -> String { String(file.path.dropFirst(root.path.count + 1)) }

            var package: String?
            if let container = paths.first(where: { "/\($0)".lowercased().hasSuffix("/meta-inf/container.xml") }),
               let listed = ContainerXMLParser.parseRootfilePath(data: try archive.contents(of: container)) {
                let folder = container.dropLast("META-INF/container.xml".count)
                package = [folder + (listed.removingPercentEncoding ?? listed), listed].first(where: archive.contains)
            }
            guard let package = package ?? paths.first(where: { $0.lowercased().hasSuffix(".opf") }) else { throw EPUBEngineError.missingPackageOPF }
            let packageURL = root.appendingPathComponent(package)
            let parsed = OPFPackageParser.parse(
                data: try archive.contents(of: package), opfDirectory: packageURL.deletingLastPathComponent(), bookRoot: root
            )
            title = parsed.title ?? url.deletingPathExtension().lastPathComponent
            author = parsed.author
            let coverData = parsed.coverURL.flatMap { try? archive.contents(of: path($0)) }
            cover = coverData.flatMap(Self.thumbnail)
            let chapters = parsed.chapters.map(\.fileURL).filter { $0 != parsed.contentsURL }.map(path)
            guard let chapter = Self.firstRealChapter(chapters, in: archive) else { throw EPUBEngineError.emptySpine }
            chapterPath = chapter
        }

        /// Books open with a cover, a title page, a copyright notice. None of those say what the book is like.
        private static func firstRealChapter(_ paths: [String], in archive: EPUBArchive) -> String? {
            let frontMatter = /epub:type\s*=\s*["'][^"']*(cover|titlepage|copyright-page|dedication|toc|colophon|imprint|epigraph)/
            var best: (path: String, length: Int)?
            for path in paths.prefix(20) {
                guard let data = try? archive.contents(of: path) else { continue }
                let isFrontMatter = String(decoding: data.prefix(4096), as: UTF8.self).contains(frontMatter)
                let length = isFrontMatter ? 0 : ((try? EPUBChapterText.read(from: data)) ?? "").filter { !$0.isWhitespace }.count
                // A page with a link every few words is a table of contents.
                let links = String(decoding: data, as: UTF8.self).matches(of: /<a\s[^>]*href/).count
                if length >= 1500, length / (links + 1) >= 200 { return path }
                if length > best?.length ?? -1 { best = (path, length) }
            }
            return best?.path
        }

        private static func thumbnail(_ data: Data) -> CGImage? {
            CGImageSourceCreateWithData(data as CFData, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 450
                ] as CFDictionary)
            }
        }
    }

    /// Hands the chapter's text, styles, fonts and pictures to the web view, straight from the archive.
    private final class BookFiles: NSObject, WKURLSchemeHandler {
        static let scheme = "previewpp-book"
        var archive: EPUBArchive?
        private var running: Set<ObjectIdentifier> = []
        /// A page can ask for the same picture many times under different addresses.
        private var remainingBytes = 300_000_000

        static func url(for path: String) throws -> URL {
            var parts = URLComponents()
            parts.scheme = scheme
            parts.host = "book"
            // Links in books are written with composed accents. The same form here lets a link to this chapter jump instead of reload.
            parts.path = "/" + path.precomposedStringWithCanonicalMapping
            guard let url = parts.url else { throw CocoaError(.fileReadInvalidFileName) }
            return url
        }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let archive, let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
            let id = ObjectIdentifier(task)
            running.insert(id)
            Task {
                let data = await Task.detached(priority: .userInitiated) { try? archive.contents(of: String(url.path.dropFirst())) }.value
                // WebKit raises an exception when a stopped task gets an answer.
                guard running.remove(id) != nil else { return }
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                let headers = [
                    "Content-Type": type,
                    "Content-Security-Policy": "default-src \(Self.scheme): data:; style-src \(Self.scheme): data: 'unsafe-inline'; script-src 'none'"
                ]
                guard let data, data.count <= remainingBytes,
                      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers) else {
                    return task.didFailWithError(URLError(.fileDoesNotExist))
                }
                remainingBytes -= data.count
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            }
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { running.remove(ObjectIdentifier(task)) }
    }

    /// Loads one page and keeps the preview on it.
    private final class Page: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, any Error>?
        private var hasStarted = false

        func load(_ url: URL, in webView: WKWebView) async throws {
            hasStarted = false
            // Slow pictures may keep arriving after this. The text is there long before.
            let timeout = Task {
                try await Task.sleep(for: .seconds(5))
                finish(.success(()))
            }
            defer { timeout.cancel() }
            try await withCheckedThrowingContinuation {
                continuation = $0
                webView.load(URLRequest(url: url))
            }
        }

        private func finish(_ result: Result<Void, any Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }

        func webView(
            _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            let url = action.request.url
            let isInBook = url?.scheme == BookFiles.scheme
            guard let frame = action.targetFrame else { return decisionHandler(.cancel) }
            if frame.isMainFrame {
                let isJump = url?.fragment != nil && url?.path == webView.url?.path
                decisionHandler(isInBook && (!hasStarted || isJump) ? .allow : .cancel)
                hasStarted = true
            } else {
                decisionHandler(isInBook || ["about", "data"].contains(url?.scheme) ? .allow : .cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(WKError(.webContentProcessTerminated))) }
    }
}
