import AppKit
import PreviewCore
import SwiftUI
import WebKit

/// Native WebKit-based EPUB reader with chapter navigation and reading typography controls.
public struct EPUBReaderView: View {
    public let document: EPUBDocument
    @Binding public var chapterIndex: Int
    public var displayMode: DefaultPDFDisplayMode
    public var zoomMode: TabZoomMode
    private let externalZoomScale: Binding<Double>?
    private let isFocused: Bool
    private let onDocumentClick: (() -> Void)?
    private let revealRequest: EPUBTextRevealRequest?
    @State private var localZoomScale: Double = 1.05

    public init(
        document: EPUBDocument,
        chapterIndex: Binding<Int>,
        displayMode: DefaultPDFDisplayMode = .singlePageContinuous,
        zoomScale: Binding<Double>? = nil,
        zoomMode: TabZoomMode = .fitPage,
        isFocused: Bool = true,
        onDocumentClick: (() -> Void)? = nil,
        revealRequest: EPUBTextRevealRequest? = nil
    ) {
        self.document = document
        self._chapterIndex = chapterIndex
        self.displayMode = displayMode
        self.externalZoomScale = zoomScale
        self.zoomMode = zoomMode
        self.isFocused = isFocused
        self.onDocumentClick = onDocumentClick
        self.revealRequest = revealRequest
    }

    private var effectiveZoomScale: Double {
        let raw = externalZoomScale?.wrappedValue ?? localZoomScale
        let sane = raw > 0.05 ? raw : 1.0
        return min(max(sane, 0.5), 3.0)
    }

    private var fontScalePercent: Int {
        Int((effectiveZoomScale * 100.0).rounded())
    }

    private var safeIndex: Int {
        min(max(0, chapterIndex), max(0, document.chapters.count - 1))
    }

    private var currentChapter: EPUBChapter? {
        guard !document.chapters.isEmpty else { return nil }
        return document.chapters[safeIndex]
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(document.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if let author = document.author, !author.isEmpty {
                        Text(author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if !document.chapters.isEmpty {
                    Picker("Chapter", selection: $chapterIndex) {
                        ForEach(Array(document.chapters.enumerated()), id: \.element.id) { idx, ch in
                            Text("\(idx + 1). \(ch.title)").tag(idx)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)

                    HStack(spacing: 4) {
                        Button {
                            moveChapter(by: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(safeIndex == 0)

                        Button {
                            moveChapter(by: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(safeIndex + 1 >= document.chapters.count)
                    }
                }

                Divider().frame(height: 16)

                HStack(spacing: 4) {
                    Button {
                        stepZoom(by: -0.10)
                    } label: {
                        Text("A-")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        stepZoom(by: 0.10)
                    } label: {
                        Text("A+")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider().opacity(0.45)

            if let chapter = currentChapter {
                EPUBWebView(
                    chapterURL: chapter.fileURL,
                    rootDirectoryURL: document.rootDirectoryURL,
                    fontScalePercent: fontScalePercent,
                    displayMode: displayMode,
                    zoomMode: zoomMode,
                    isFocused: isFocused,
                    onDocumentClick: onDocumentClick,
                    revealRequest: revealRequest
                )
            } else {
                ContentUnavailableView("Empty EPUB", systemImage: "book.closed")
            }
        }
    }

    private func stepZoom(by delta: Double) {
        let next = min(max(effectiveZoomScale + delta, 0.5), 3.0)
        if let externalZoomScale {
            externalZoomScale.wrappedValue = next
        } else {
            localZoomScale = next
        }
    }

    private func moveChapter(by step: Int) {
        let next = safeIndex + step
        if document.chapters.indices.contains(next) { chapterIndex = next }
    }
}

struct EPUBWebView: NSViewRepresentable {
    let chapterURL: URL
    let rootDirectoryURL: URL
    let fontScalePercent: Int
    var displayMode: DefaultPDFDisplayMode = .singlePageContinuous
    var zoomMode: TabZoomMode = .fitPage
    let isFocused: Bool
    var onDocumentClick: (() -> Void)? = nil
    var revealRequest: EPUBTextRevealRequest? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        context.coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: .zero, configuration: config)
        context.coordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: onDocumentClick)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.clickMonitor?.onClick = onDocumentClick
        let becameFocused = isFocused && !coordinator.isFocused
        coordinator.isFocused = isFocused
        let revealChanged = coordinator.revealRequest != revealRequest
        coordinator.revealRequest = revealRequest
        let typographyChanged = coordinator.fontScalePercent != fontScalePercent
            || coordinator.displayMode != displayMode
            || coordinator.zoomMode != zoomMode
        coordinator.fontScalePercent = fontScalePercent
        coordinator.displayMode = displayMode
        coordinator.zoomMode = zoomMode
        if coordinator.lastLoadedURL != chapterURL {
            coordinator.lastLoadedURL = chapterURL
            coordinator.chapterNavigation = webView.loadFileURL(chapterURL, allowingReadAccessTo: rootDirectoryURL)
        } else {
            if typographyChanged { coordinator.applyTypographyCSS(to: webView) }
            if revealChanged { coordinator.revealText(in: webView) }
        }
        if becameFocused {
            DispatchQueue.main.async { [weak coordinator, weak webView] in
                if coordinator?.isFocused == true, let webView { webView.window?.makeFirstResponder(webView) }
            }
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.clickMonitor = nil
        webView.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        static let readerWorld = WKContentWorld.world(name: "PreviewPlusPlus.EPUB")

        var lastLoadedURL: URL?
        var chapterNavigation: WKNavigation?
        var revealRequest: EPUBTextRevealRequest?
        var isFocused = false
        var fontScalePercent: Int = 105
        var displayMode: DefaultPDFDisplayMode = .singlePageContinuous
        var zoomMode: TabZoomMode = .fitPage
        var clickMonitor: DocumentClickMonitor?

        func configure(_ controller: WKUserContentController) {
            controller.addUserScript(WKUserScript(
                source: Self.navigationScript, injectionTime: .atDocumentEnd,
                forMainFrameOnly: true, in: Self.readerWorld
            ))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyTypographyCSS(to: webView)
            revealText(in: webView)
            if let navigation, navigation === chapterNavigation {
                chapterNavigation = nil
                if isFocused { webView.window?.makeFirstResponder(webView) }
            }
        }

        func revealText(in webView: WKWebView) {
            guard let revealRequest, !revealRequest.text.isEmpty else { return }
            webView.callAsyncJavaScript(#"""
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
                acceptNode: node => node.parentElement.closest('script,style,[hidden]') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
            });
            let corpus = '';
            const nodes = [];
            while (walker.nextNode()) {
                const node = walker.currentNode;
                nodes.push({ node, start: corpus.length, end: corpus.length + node.length });
                corpus += node.data;
            }
            const slash = String.fromCharCode(92);
            const special = '.+*?^$' + '{}' + '()|[]' + slash;
            const literal = text.trim().split(/\s+/).map(part =>
                [...part].map(ch => special.includes(ch) ? slash + ch : ch).join('')
            ).join(slash + 's*');
            if (!literal) return false;
            const pattern = new RegExp(literal, 'gu');
            const matches = [...corpus.matchAll(pattern)];
            const hit = matches[occurrence] ?? matches[0];
            if (!hit) return false;
            const start = nodes.find(entry => entry.end > hit.index);
            const end = nodes.find(entry => entry.end >= hit.index + hit[0].length);
            if (!start || !end) return false;
            const range = document.createRange();
            range.setStart(start.node, hit.index - start.start);
            range.setEnd(end.node, hit.index + hit[0].length - end.start);
            const selection = window.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            start.node.parentElement.scrollIntoView({ block: 'center' });
            return true;
            """#, arguments: ["text": revealRequest.text, "occurrence": revealRequest.occurrence],
            in: nil, in: Self.readerWorld) { _ in }
        }

        func applyTypographyCSS(to webView: WKWebView) {
            webView.evaluateJavaScript(
                Self.typographyScript(fontScalePercent, displayMode: displayMode, zoomMode: zoomMode),
                in: nil,
                in: Self.readerWorld
            )
        }

        static func typographyScript(
            _ fontScalePercent: Int,
            displayMode: DefaultPDFDisplayMode = .singlePageContinuous,
            zoomMode: TabZoomMode = .fitPage
        ) -> String {
            let isPaginated = displayMode == .singlePage || displayMode == .twoUp
            let bodyLayoutCSS: String
            switch displayMode {
            case .singlePageContinuous:
                let maxWidth = zoomMode == .fitWidth ? "none" : "720px"
                bodyLayoutCSS = """
                    max-width: \(maxWidth);
                    margin: 32px auto !important;
                    padding: 0 28px !important;
                    column-count: auto !important;
                    column-width: auto !important;
                """
            case .twoUpContinuous:
                let maxWidth = zoomMode == .fitWidth ? "none" : "1180px"
                bodyLayoutCSS = """
                    max-width: \(maxWidth);
                    margin: 32px auto !important;
                    padding: 0 32px !important;
                    column-count: 2 !important;
                    column-gap: 48px !important;
                """
            case .singlePage:
                bodyLayoutCSS = """
                    height: calc(100vh - 56px) !important;
                    max-height: calc(100vh - 56px) !important;
                    max-width: none !important;
                    margin: 28px 0 !important;
                    padding: 0 36px !important;
                    box-sizing: border-box !important;
                    column-width: calc(100vw - 72px) !important;
                    column-gap: 72px !important;
                    column-fill: auto !important;
                """
            case .twoUp:
                bodyLayoutCSS = """
                    height: calc(100vh - 56px) !important;
                    max-height: calc(100vh - 56px) !important;
                    max-width: none !important;
                    margin: 28px 0 !important;
                    padding: 0 36px !important;
                    box-sizing: border-box !important;
                    column-width: calc(50vw - 54px) !important;
                    column-gap: 36px !important;
                    column-fill: auto !important;
                """
            }

            let rootOverflowSetup = isPaginated ? """
                document.documentElement.style.setProperty('height', 'auto', 'important');
                document.documentElement.style.setProperty('max-height', 'none', 'important');
                document.documentElement.style.setProperty('overflow-x', 'auto', 'important');
                document.documentElement.style.setProperty('overflow-y', 'hidden', 'important');
                document.body.style.removeProperty('height');
                document.body.style.removeProperty('max-height');
                document.body.style.setProperty('overflow-y', 'visible', 'important');
            """ : """
                // Publishers sometimes disable document scrolling for their own paginated readers.
                for (const element of [document.documentElement, document.body]) {
                    element.style.setProperty('height', 'auto', 'important');
                    element.style.setProperty('max-height', 'none', 'important');
                    element.style.setProperty('overflow-y', element === document.body ? 'visible' : 'auto', 'important');
                }
                document.documentElement.style.setProperty('overflow-x', 'hidden', 'important');
            """

            return """
            (() => {
                if (!document.body || !document.head) return;
                document.documentElement.dataset.epubLayout = '\(displayMode.rawValue)';
                var styleId = 'previewpp-epub-style';
                var style = document.getElementById(styleId);
                if (!style) {
                    style = document.createElementNS('http://www.w3.org/1999/xhtml', 'style');
                    style.id = styleId;
                    document.head.appendChild(style);
                }
                \(rootOverflowSetup)
                style.textContent = `
                    :root { color-scheme: light dark; }
                    body {
                        \(bodyLayoutCSS)
                        font-size: \(fontScalePercent)% !important;
                        line-height: 1.65 !important;
                        font-family: -apple-system, Georgia, serif !important;
                    }
                    img, svg { max-width: 100%; height: auto; }
                `;
            })();
            """
        }

        private static let navigationScript = """
        window.addEventListener('keydown', (event) => {
            if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey ||
                event.metaKey || event.shiftKey) return;
            const target = event.target;
            if (target instanceof Element &&
                target.closest('input, textarea, select, button, [contenteditable]:not([contenteditable="false"])')) return;

            const scroller = document.scrollingElement;
            if (!scroller) return;
            const layout = document.documentElement.dataset.epubLayout || 'singlePageContinuous';
            if (layout === 'singlePage' || layout === 'twoUp') {
                const pageStep = Math.max(1, window.innerWidth);
                const xSteps = { ArrowLeft: -pageStep, ArrowUp: -pageStep, ArrowRight: pageStep, ArrowDown: pageStep };
                const maxScrollX = Math.max(scroller.scrollWidth, document.body.scrollWidth) - window.innerWidth;
                if (!Object.hasOwn(xSteps, event.key) || maxScrollX <= 0) return;
                event.preventDefault();
                window.scrollBy(xSteps[event.key], 0);
                return;
            }

            const steps = { ArrowUp: -48, ArrowLeft: -48, ArrowDown: 48, ArrowRight: 48 };
            if (!Object.hasOwn(steps, event.key) || scroller.scrollHeight <= scroller.clientHeight) return;
            event.preventDefault();
            window.scrollBy(0, steps[event.key]);
        }, { capture: true });

        (() => {
            let scrollRatio = 0;
            let isRestoring = false;
            const capture = () => {
                if (isRestoring) return;
                const scroller = document.scrollingElement;
                if (!scroller) return;
                const maxScroll = Math.max(1, scroller.scrollHeight - window.innerHeight);
                scrollRatio = Math.min(1, Math.max(0, window.scrollY / maxScroll));
            };
            window.addEventListener('scroll', capture, { passive: true });
            window.addEventListener('resize', () => {
                const scroller = document.scrollingElement;
                if (!scroller || scrollRatio <= 0) return;
                isRestoring = true;
                requestAnimationFrame(() => {
                    const maxScroll = Math.max(0, scroller.scrollHeight - window.innerHeight);
                    window.scrollTo(0, Math.round(scrollRatio * maxScroll));
                    requestAnimationFrame(() => { isRestoring = false; });
                });
            });
        })();
        """
    }
}
