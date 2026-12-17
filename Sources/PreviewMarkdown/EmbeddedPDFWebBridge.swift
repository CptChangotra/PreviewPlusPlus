import AppKit
import WebKit

/// Positions native PDFKit blocks over the corresponding HTML placeholders.
@MainActor
final class EmbeddedPDFWebBridge: NSObject, WKScriptMessageHandler {
    static let world = WKContentWorld.world(name: "PreviewPlusPlus.PDFEmbeds")
    private static let channel = "previewPDFEmbeds"
    private weak var webView: WKWebView?
    private let overlay = PDFEmbedOverlay()
    private let resolver = MarkdownPDFResolver()
    private var blocks: [Int: EmbeddedPDFBlockView] = [:]
    private var viewports: [Int: EmbeddedPDFViewport] = [:]
    private var embeds: [MarkdownPDFEmbed] = []
    private var installed = false
    var onOpen: ((URL) -> Void)?
    var onResize: ((MarkdownPDFEmbed, Int) -> Void)?
    var onEdit: ((MarkdownPDFEmbed) -> Void)?

    func attach(to webView: WKWebView) {
        self.webView = webView
        let config = webView.configuration.userContentController
        config.add(self, contentWorld: Self.world, name: Self.channel)
        overlay.frame = webView.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.layer?.masksToBounds = true
        webView.addSubview(overlay, positioned: .above, relativeTo: nil)
    }

    func detach() {
        clear()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.channel, contentWorld: Self.world)
        overlay.removeFromSuperview()
        webView = nil
    }

    func configure(_ markdown: String, base: URL?, root: URL?, revision: Int) {
        embeds = MarkdownPDFEmbed.parse(markdown)
        resolver.configure(base: base, workspace: root, revision: revision)
    }

    func clear() {
        installed = false
        for (index, block) in blocks {
            viewports[index] = block.viewport()
            block.removeFromSuperview()
        }
        blocks.removeAll()
    }

    func install() {
        guard !embeds.isEmpty, let webView else { return }
        installed = true
        webView.evaluateJavaScript(#"""
        (() => {
            if (globalThis.previewPDFLayout) return;
            const publish = () => {
                const elements = [...document.querySelectorAll('[data-preview-pdf-embed]')];
                const cards = elements.map((element, index) => {
                    const rect = element.getBoundingClientRect();
                    return { index, syntax: element.dataset.previewPdfEmbed, x: rect.x, y: rect.y, width: rect.width, height: rect.height };
                }).filter(card => card.y + card.height >= -200 && card.y <= innerHeight + 200)
                  .sort((a, b) => Math.abs(a.y + a.height / 2 - innerHeight / 2)
                               - Math.abs(b.y + b.height / 2 - innerHeight / 2)).slice(0, 5);
                window.webkit.messageHandlers.previewPDFEmbeds.postMessage(cards);
            };
            let pending = false;
            let resizeTimer = null;
            const update = () => {
                if (pending) return;
                pending = true;
                requestAnimationFrame(() => { pending = false; publish(); });
            };
            const debouncedResize = () => {
                clearTimeout(resizeTimer);
                resizeTimer = setTimeout(update, 120);
            };
            globalThis.previewPDFLayout = update;
            addEventListener('scroll', update, { passive: true });
            addEventListener('resize', debouncedResize, { passive: true });
            new ResizeObserver(debouncedResize).observe(document.body);
            publish();
        })();
        """#, in: nil, in: Self.world) { _ in }
    }

    func updateParameters(oldMarkdown: String, newMarkdown: String) -> Bool {
        guard installed, let webView, !embeds.isEmpty else { return false }
        let old = MarkdownPDFEmbed.parse(oldMarkdown)
        let new = MarkdownPDFEmbed.parse(newMarkdown)
        guard old.count == new.count, !old.isEmpty,
              zip(old, new).allSatisfy({ $0.path == $1.path && $0.isWiki == $1.isWiki }) else { return false }
        func removingParameters(_ text: String, embeds: [MarkdownPDFEmbed]) -> String {
            let buffer = NSMutableString(string: text)
            for embed in embeds.reversed() { buffer.replaceCharacters(in: embed.range, with: "\u{FFFC}") }
            return buffer as String
        }
        guard removingParameters(oldMarkdown, embeds: old) == removingParameters(newMarkdown, embeds: new) else { return false }
        let data = new.map { ["syntax": $0.source, "height": $0.height] as [String: Any] }
        webView.callAsyncJavaScript(#"""
        const nodes = [...document.querySelectorAll('[data-preview-pdf-embed]')];
        if (nodes.length !== entries.length) return false;
        nodes.forEach((element, index) => {
            element.dataset.previewPdfEmbed = entries[index].syntax;
            element.style.height = entries[index].height + 'px';
        });
        globalThis.previewPDFLayout?.();
        return true;
        """#, arguments: ["entries": data], in: nil, in: Self.world) { _ in }
        return true
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard installed, message.frameInfo.isMainFrame, let webView,
              let cards = message.body as? [[String: Any]] else { return }
        let keys = Set(cards.compactMap { $0["index"] as? Int })
        for key in Array(blocks.keys) where !keys.contains(key) {
            if let block = blocks.removeValue(forKey: key) {
                viewports[key] = block.viewport()
                block.removeFromSuperview()
            }
        }
        for card in cards {
            guard let index = card["index"] as? Int, let syntax = card["syntax"] as? String,
                  let x = card["x"] as? Double, let y = card["y"] as? Double,
                  let width = card["width"] as? Double, let height = card["height"] as? Double,
                  width > 1, height >= 120,
                  let spec = embeds.indices.contains(index) && embeds[index].source == syntax
                    ? embeds[index] : embeds.first(where: { $0.source == syntax }) else { continue }
            let frame = CGRect(x: x, y: y, width: width, height: height)
            let block: EmbeddedPDFBlockView
            if let existing = blocks[index] {
                block = existing
            } else {
                block = EmbeddedPDFBlockView(frame: frame)
                overlay.addSubview(block)
                blocks[index] = block
            }
            if block.frame != frame { block.frame = frame }
            block.configure(spec, url: resolver.resolve(spec))
            if let viewport = viewports.removeValue(forKey: index) { block.restore(viewport) }
            block.onOpen = onOpen
            block.onResize = onResize
            block.onEditSource = onEdit
            block.onScrollPastEdge = { [weak webView] event in
                let pixels = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? -1 : -14)
                webView?.callAsyncJavaScript("window.scrollBy(0, amount);", arguments: ["amount": pixels], in: nil, in: Self.world) { _ in }
            }
        }
    }
}

private final class PDFEmbedOverlay: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
}
