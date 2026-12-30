import AppKit
import PreviewCore
import WebKit

/// Shows a note as slides, one at a time.
@MainActor
public final class MarkdownSlidesView: NSView, WKNavigationDelegate, WKScriptMessageHandler {
    public let count: Int
    public private(set) var index = 0
    public var onClick: (() -> Void)?

    let webView: WKWebView
    private(set) var loading: Task<Void, Never>?
    private let slides: [String]
    private let loader = OffscreenWebViewLoadDelegate()
    private let pdfEmbeds = EmbeddedPDFWebBridge()
    private let position = NSTextField(labelWithString: "")
    private static let world = WKContentWorld.world(name: "PreviewPlusPlus.Slides")
    private static let channel = "previewSlideClick"

    public init(markdown: String, title: String, context: MarkdownHTMLRenderContext, imageRoots: [URL]?) {
        slides = MarkdownSlides.split(markdown)
        count = slides.count
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let images = MarkdownLocalImages()
        images.setAllowedRoots(imageRoots)
        config.setURLSchemeHandler(images, forURLScheme: MarkdownLocalImages.scheme)
        MarkdownCodeCopy().install(in: config.userContentController)
        config.userContentController.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: .zero)
        config.userContentController.add(WeakHandler(self), contentWorld: Self.world, name: Self.channel)
        webView.setValue(false, forKey: "drawsBackground")
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        pdfEmbeds.attach(to: webView)
        pdfEmbeds.configure(slides.joined(separator: "\n\n"), base: context.baseDirectoryURL, root: context.workspaceRootURL, revision: 0)

        position.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        position.textColor = .tertiaryLabelColor
        position.translatesAutoresizingMaskIntoConstraints = false
        addSubview(position)
        NSLayoutConstraint.activate([
            position.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            position.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18)
        ])
        updatePosition()

        var context = context
        context.accent = MarkdownStyle.webAccent
        load(title: title, context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit { loading?.cancel() }

    private func load(title: String, context: MarkdownHTMLRenderContext) {
        loading = Task { [weak self, slides] in
            let html = await Task.detached(priority: .userInitiated) {
                MarkdownHTMLRenderer(context: context).renderSlides(slides, title: title)
            }.value
            guard let self, !Task.isCancelled else { return }
            webView.navigationDelegate = loader
            try? await loader.load(html: html, baseURL: nil, in: webView)
            webView.navigationDelegate = self
            await showSlide()
            if MathJaxPreview.hasMath(html) { try? await MathJaxPreview.render(in: webView) }
            if MermaidPreview.hasDiagrams(html), !Task.isCancelled {
                do { try await MermaidPreview.render(in: webView) } catch { await MermaidPreview.showUnavailable(in: webView) }
            }
            // Formulas and diagrams change how much fits.
            await showSlide()
            pdfEmbeds.install()
        }
    }

    public func show(_ wanted: Int) {
        let next = min(max(0, wanted), max(0, count - 1))
        guard next != index else { return }
        index = next
        updatePosition()
        Task { await showSlide() }
    }

    private func updatePosition() {
        position.stringValue = count > 1 ? "\(index + 1) / \(count)" : ""
        position.setAccessibilityLabel("Slide \(index + 1) of \(count)")
    }

    private func showSlide() async {
        _ = try? await webView.callAsyncJavaScript("globalThis.previewSlide?.(index)", arguments: ["index": index], in: nil, contentWorld: Self.world)
    }

    public override func draw(_ dirtyRect: NSRect) {
        MarkdownStyle.background.setFill()
        dirtyRect.fill()
    }

    /// Keeps the page on its slide, and makes the text of a full slide smaller until it fits.
    private static let script = """
    (() => {
      let shown = 0;
      const slides = [...document.querySelectorAll('.slide')];
      const fit = slide => {
        slide.style.fontSize = '';
        for (let size = 0.95; slide.scrollHeight > slide.clientHeight + 1 && size >= 0.45; size -= 0.05) {
          slide.style.fontSize = size + 'em';
        }
      };
      const place = () => { if (Math.abs(scrollY - shown * innerHeight) > 0.5) scrollTo(0, shown * innerHeight); };
      const show = index => {
        document.querySelectorAll('video, audio').forEach(player => player.pause());
        shown = index;
        if (slides[index]) fit(slides[index]);
        place();
      };
      globalThis.previewSlide = show;
      addEventListener('resize', () => show(shown));
      addEventListener('scroll', place);
      // Pictures arrive after the text.
      addEventListener('load', event => { if (event.target.tagName === 'IMG') show(shown); }, true);
      addEventListener('click', event => {
        if (event.target.closest('button, input, summary, video, audio, [data-preview-pdf-embed], a:not(.image-click)')) return;
        if (!getSelection().isCollapsed) return;
        webkit.messageHandlers.\(channel).postMessage(null);
      });
    })();
    """

    // MARK: - Links and clicks

    public func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(.cancel)
        guard action.navigationType == .linkActivated, let url = action.request.url,
              ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        onClick?()
    }

    /// The web view keeps its handlers alive, and this view keeps the web view alive.
    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: MarkdownSlidesView?
        init(_ target: MarkdownSlidesView) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }
}
