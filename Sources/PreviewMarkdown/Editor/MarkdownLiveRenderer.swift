import AppKit
import WebKit

extension NSAttributedString.Key {
    static let markdownRendered = Self("PreviewPlusPlus.Rendered")
}

/// WebKit handles MathJax and sanitized HTML off the text view's drawing path.
/// One nonpersistent web view serves a batch of visible elements. Text storage
/// retains the original characters, so find, copy and undo still use source offsets.
@MainActor
final class MarkdownLiveRenderer {
    struct Element: Hashable {
        enum Kind: Hashable { case math, display, html, callout, properties, embed, diagram }
        let source: String
        let kind: Kind
        let width: Int
        let size: CGFloat
        let dark: Bool
        let expanded: Bool?
        var note: EmbeddedNote?
        var inline: Bool { kind == .math }
    }
    enum Result {
        case image(NSImage)
        case invalid(String)
    }
    private var web: WKWebView?
    private var cache: [Element: Result] = [:]
    private var order: [Element] = []
    private var titleHeights: [Element: CGFloat] = [:]
    private var cost = 0
    private var work: Task<Void, Never>?
    private var pending: [Element] = []
    private var blankAttempts: [Element: Int] = [:]
    var didRender: (() -> Void)?
    /// How the paths and links in an embedded note are looked up.
    var embedContext = MarkdownHTMLRenderContext(isInsideWorkspace: false)
    private let localImages = MarkdownLocalImages()
    /// Taller notes fade out here. Opening the note shows the rest.
    static let embedHeight = 640

    func value(for key: Element) -> Result? { cache[key] }
    /// How far down a click opens or closes the block. A long question takes several lines.
    func titleHeight(of key: Element) -> CGFloat { titleHeights[key] ?? 32 }

    /// Keeps the finished images but lets go of the web process.
    func suspend() {
        didRender = nil
        work?.cancel()
        pending.removeAll()
        web = nil
    }

    func request(_ keys: [Element]) {
        var seen = Set<Element>()
        pending = keys.prefix(128).filter { cache[$0] == nil && seen.insert($0).inserted }
        guard !pending.isEmpty, work == nil else { return }
        work = Task { [weak self] in
            guard let self else { return }
            defer { self.work = nil }
            while !self.pending.isEmpty && !Task.isCancelled {
                let batch = Array(self.pending.prefix(16))
                self.pending.removeFirst(batch.count)
                do {
                    try await self.render(batch)
                } catch {
                    self.web = nil
                    return
                }
                self.didRender?()
                await Task.yield()
            }
        }
    }

    private func store(_ result: Result, for element: Element) {
        guard cache[element] == nil else { return }
        cache[element] = result
        order.append(element)
        if case .image(let image) = result { cost += Int(image.size.width * image.size.height * 16) }
        while order.count > 2000 || (cost > 24 * 1024 * 1024 && order.count > 1) {
            let oldest = order.removeFirst()
            titleHeights[oldest] = nil
            if case .image(let image) = cache.removeValue(forKey: oldest) {
                cost -= Int(image.size.width * image.size.height * 16)
            }
        }
    }

    /// A snapshot that is sure to have its content, or nil to try again later.
    ///
    /// WebKit can answer before it has painted, mostly while another document is busy drawing, and its
    /// pictures may refer to memory of the web process. Either one left a gap where a formula belongs.
    private func paintedSnapshot(of view: WKWebView, configuration: WKSnapshotConfiguration) async throws -> NSImage? {
        for attempt in 0..<6 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(30 << attempt)) }
            let snapshot = try await view.takeSnapshot(configuration: configuration)
            if let image = Self.ownedCopy(of: snapshot) { return image }
        }
        return nil
    }

    /// The same picture in our own memory, or nil when nothing is drawn in it.
    static func ownedCopy(of image: NSImage) -> NSImage? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let data = context.data, let copy = context.makeImage() else { return nil }
        let pixels = data.bindMemory(to: UInt32.self, capacity: context.bytesPerRow / 4 * source.height)
        let count = context.bytesPerRow / 4 * source.height
        guard (0..<count).contains(where: { pixels[$0] != 0 }) else { return nil }
        return NSImage(cgImage: copy, size: image.size)
    }

    func render(_ batch: [Element]) async throws {
        guard let first = batch.first else { return }
        let view: WKWebView
        if let web { view = web } else {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            config.setURLSchemeHandler(localImages, forURLScheme: MarkdownLocalImages.scheme)
            view = WKWebView(frame: .zero, configuration: config)
            view.setValue(false, forKey: "drawsBackground")
            web = view
        }
        let width = max(1200, batch.map(\.width).max() ?? 0)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        view.appearance = NSAppearance(named: first.dark ? .darkAqua : .aqua)
        var context = MarkdownHTMLRenderContext(isInsideWorkspace: false)
        context.accent = MarkdownStyle.webAccent
        let renderer = MarkdownHTMLRenderer(context: context)
        var embedContext = self.embedContext
        embedContext.accent = context.accent
        let embedRenderer = MarkdownHTMLRenderer(context: embedContext)
        localImages.setAllowedRoots(embedContext.workspaceRootURL.map { [$0] } ?? [])
        let items = batch.map { item -> String in
            let body: String
            switch item.kind {
            case .math, .display:
                let n = item.inline ? 1 : 2
                body = renderer.renderMath(String(item.source.dropFirst(n).dropLast(n)), display: !item.inline)
            case .properties:
                body = MarkdownFrontMatter.html(item.source, expanded: item.expanded == true)
            case .embed:
                body = item.note.map { embedRenderer.html(for: $0, target: nil) } ?? ""
            case .html, .callout:
                // Its pictures are found like those in the rest of the note.
                body = embedRenderer.renderBodyHTML(item.source)
            case .diagram:
                body = renderer.renderBodyHTML(item.source)
            }
            let w = item.width == 0 ? "max-content" : "\(item.width)px"
            let marker = item.kind == .diagram ? " data-diagram=\"1\"" : ""
            return "<section\(marker) style=\"display:flow-root;width:\(w);font-size:\(item.size)px\">\(body)</section>"
        }
        let html = renderer.renderDocument(bodyHTML: items.joined(), title: "")
            .replacingOccurrences(of: "</head>", with: """
            <style>body{padding:0}section{margin-bottom:16px}main{max-width:none}section>:first-child{margin-top:0}
            section>.note-embed{max-height:\(Self.embedHeight)px;overflow:hidden;-webkit-mask-image:linear-gradient(#000 \(Self.embedHeight - 60)px,transparent \(Self.embedHeight)px)}
            section>:last-child{margin-bottom:0}.math-display{padding:2px;width:max-content}</style></head>
            """)
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader
        try await loader.load(html: html, baseURL: nil, in: view)
        if MathJaxPreview.hasMath(html) { try await MathJaxPreview.render(in: view) }
        if MermaidPreview.hasDiagrams(html) { try await MermaidPreview.render(in: view) }
        let frames = try await view.callAsyncJavaScript("""
            const elements = [...document.querySelectorAll('main > section')];
            return elements.map((el, i) => {
              const [details, ...inner] = el.querySelectorAll('details');
              // Only the outer one can be clicked. What is inside it would stay out of reach.
              if (states[i] !== -1) inner.forEach(one => one.open = true);
              if (details && states[i] !== -1) details.open = Boolean(states[i]);
              const box = el.getBoundingClientRect();
              // Glyphs can reach past the line box. Take them in, or they are cut off here.
              const svg = el.querySelector('mjx-container svg')?.getBoundingClientRect();
              const top = svg ? Math.min(box.top, svg.top - 1) : box.top;
              const bottom = svg ? Math.max(box.bottom, svg.bottom + 1) : box.bottom;
              // An inline formula ends where its glyphs end, so the spaces around it are the ones in the text.
              const inline = svg && el.style.width === 'max-content' && !el.querySelector('.math-display');
              const left = inline ? Math.max(0, svg.left - 1) : 0;
              const rect = {x: left, y: top, width: inline ? svg.right + 1 - left : box.width, height: bottom - top, bottom};
              const missing = el.querySelector('[data-preview-tex]') && !el.querySelector('mjx-container svg');
              const error = el.querySelector('[data-mjx-error], mjx-merror, [data-mml-node=merror]');
              const mark = document.createElement('span');
              mark.style.cssText = 'display:inline-block;width:0;height:0';
              (el.querySelector('mjx-container')?.parentElement ?? el).append(mark);
              const depth = Math.max(0, rect.bottom - mark.getBoundingClientRect().bottom);
              mark.remove();
              const summary = details?.querySelector('summary');
              const title = !summary ? 0 : details.open ? summary.getBoundingClientRect().bottom - rect.y + 4 : rect.height;
              return {x:rect.x,y:rect.y,w:rect.width,h:rect.height,depth,title,
                  error:el.dataset.diagram && el.querySelector('.mermaid-error') ? 'Invalid Mermaid diagram' : missing ? 'Invalid LaTeX' : error ? error.getAttribute('data-mjx-error') || 'Invalid LaTeX' : ''};
            });
            """, arguments: ["states": batch.map { $0.expanded.map { $0 ? 1 : 0 } ?? -1 }], in: nil, contentWorld: .defaultClient)
        guard let frames = frames as? [[String: Any]], frames.count == batch.count else { throw CocoaError(.coderInvalidValue) }
        for (key, rect) in zip(batch, frames) {
            if let message = rect["error"] as? String, !message.isEmpty {
                store(.invalid(message), for: key)
                continue
            }
            guard let x = rect["x"] as? Double, let y = rect["y"] as? Double, let w = rect["w"] as? Double, let h = rect["h"] as? Double,
                  w > 0, h > 0, w <= 4096, h <= 4096, w * h < (key.expanded == nil ? 1_500_000 : 3_000_000) else {
                store(.invalid("Too large to render"), for: key)
                continue
            }
            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(x: x, y: y, width: ceil(w), height: ceil(h))
            guard let image = try await paintedSnapshot(of: view, configuration: configuration) else {
                blankAttempts[key, default: 0] += 1
                if blankAttempts[key, default: 0] > 2 { store(.invalid("Nothing to show"), for: key) }
                continue
            }
            if key.inline, let depth = rect["depth"] as? Double, depth < h {
                image.alignmentRect = NSRect(x: 0, y: depth, width: image.size.width, height: image.size.height - depth)
            }
            store(.image(image), for: key)
            if let title = rect["title"] as? Double, title > 0 { titleHeights[key] = title }
        }
    }
}
