import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Native WebKit-based Markdown preview without network requests.
public struct MarkdownWebPreviewView: NSViewRepresentable {
    public let markdown: String
    public let title: String
    public var inlineTitle: String?
    public var baseDirectoryURL: URL?
    public var workspaceRootURL: URL?
    public var allowedImageRoots: [URL]?
    public var isInsideWorkspace: Bool
    public var loadRemoteImages: Bool
    public var contentWidth: MarkdownContentWidth
    public var renderHTML: Bool
    public var assetRevision: Int
    var style = MarkdownStyle()
    var isUnifiedSplit: Bool = false
    public var controller: MarkdownEditorController?
    public var resolveImageURL: (@Sendable (String, Bool) -> URL?)?
    public var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    public var onWikiLink: ((String) -> Void)?
    public var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
    public var onSelectMissingImageSyntax: ((String) -> Void)?
    public var onEnableRemoteContent: (() -> Void)?
    var onOpenPDFEmbed: ((URL) -> Void)?
    var onResizePDFEmbed: ((MarkdownPDFEmbed, Int) -> Void)?
    var onEditPDFEmbed: ((MarkdownPDFEmbed) -> Void)?
    public var onDocumentClick: (() -> Void)?

    public init(
        markdown: String,
        title: String,
        inlineTitle: String? = nil,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        allowedImageRoots: [URL]? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        contentWidth: MarkdownContentWidth = .readable,
        renderHTML: Bool = true,
        assetRevision: Int = 0,
        controller: MarkdownEditorController? = nil,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onWikiLink: ((String) -> Void)? = nil,
        onLinkClick: ((MarkdownRenderedLinkClick) -> Void)? = nil,
        onSelectMissingImageSyntax: ((String) -> Void)? = nil,
        onEnableRemoteContent: (() -> Void)? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self.markdown = markdown
        self.title = title
        self.inlineTitle = inlineTitle
        self.baseDirectoryURL = baseDirectoryURL
        self.workspaceRootURL = workspaceRootURL
        self.allowedImageRoots = allowedImageRoots
        self.isInsideWorkspace = isInsideWorkspace
        self.loadRemoteImages = loadRemoteImages
        self.contentWidth = contentWidth
        self.renderHTML = renderHTML
        self.assetRevision = assetRevision
        self.controller = controller
        self.resolveImageURL = resolveImageURL
        self.resolveLinkMeta = resolveLinkMeta
        self.onWikiLink = onWikiLink
        self.onLinkClick = onLinkClick
        self.onSelectMissingImageSyntax = onSelectMissingImageSyntax
        self.onEnableRemoteContent = onEnableRemoteContent
        self.onDocumentClick = onDocumentClick
    }

    func pdfEmbedCallbacks(
        onOpen: ((URL) -> Void)?,
        onResize: @escaping (MarkdownPDFEmbed, Int) -> Void,
        onEdit: @escaping (MarkdownPDFEmbed) -> Void
    ) -> Self {
        var view = self
        view.onOpenPDFEmbed = onOpen
        view.onResizePDFEmbed = onResize
        view.onEditPDFEmbed = onEdit
        return view
    }

    func configurePDFEmbeds(_ coordinator: Coordinator) {
        coordinator.pdfEmbeds.onOpen = onOpenPDFEmbed
        coordinator.pdfEmbeds.onResize = onResizePDFEmbed
        coordinator.pdfEmbeds.onEdit = onEditPDFEmbed
        coordinator.pdfEmbeds.configure(markdown, base: baseDirectoryURL, root: workspaceRootURL, revision: assetRevision)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let imageHandler = MarkdownLocalImages()
        imageHandler.setAllowedRoots(effectiveAllowedRoots)
        context.coordinator.imageHandler = imageHandler
        config.setURLSchemeHandler(imageHandler, forURLScheme: MarkdownLocalImages.scheme)
        MarkdownCodeCopy().install(in: config.userContentController)
        context.coordinator.installDetailsStateHandler(in: config.userContentController)
        context.coordinator.controller = controller
        let webView = WKWebView(frame: .zero, configuration: config)
        context.coordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: onDocumentClick)
        webView.setValue(false, forKey: "drawsBackground")
        webView.navigationDelegate = context.coordinator
        controller?.webView = webView
        context.coordinator.pdfEmbeds.attach(to: webView)
        configurePDFEmbeds(context.coordinator)
        loadHTML(into: webView, coordinator: context.coordinator, immediate: true)
        return webView
    }

    var effectiveAllowedRoots: [URL]? {
        if let allowedImageRoots { return allowedImageRoots }
        if let workspaceRootURL { return [workspaceRootURL] }
        return nil
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, coordinator: context.coordinator)
    }

    @MainActor
    func updateWebView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.clickMonitor?.onClick = onDocumentClick
        controller?.webView = webView
        coordinator.controller = controller
        coordinator.imageHandler?.setAllowedRoots(effectiveAllowedRoots)
        coordinator.onWikiLink = onWikiLink
        coordinator.onLinkClick = onLinkClick
        coordinator.onSelectMissingImageSyntax = onSelectMissingImageSyntax
        coordinator.onEnableRemoteContent = onEnableRemoteContent

        if let scrollReq = controller?.headingScrollRequest,
           coordinator.lastHeadingScrollID != scrollReq.id {
            coordinator.lastHeadingScrollID = scrollReq.id
            coordinator.pendingHeadingSlug = scrollReq.slug
            if !isUnifiedSplit {
                coordinator.scrollToHeadingIfLoaded(slug: scrollReq.slug, in: webView)
            }
        }

        let assetChanged = coordinator.lastAssetRevision != assetRevision
        if coordinator.lastMarkdown != markdown || assetChanged {
            configurePDFEmbeds(coordinator)
        } else {
            coordinator.pdfEmbeds.onOpen = onOpenPDFEmbed
            coordinator.pdfEmbeds.onResize = onResizePDFEmbed
            coordinator.pdfEmbeds.onEdit = onEditPDFEmbed
        }
        if coordinator.lastContentWidth != contentWidth {
            coordinator.lastContentWidth = contentWidth
            if coordinator.hasFinishedInitialLoad {
                coordinator.applyContentWidth(contentWidth, in: webView)
            }
        }
        if coordinator.lastMarkdown != markdown,
           coordinator.lastTitle == title,
           coordinator.lastInlineTitle == inlineTitle,
           coordinator.lastBaseURL == baseDirectoryURL,
           coordinator.lastIsInsideWorkspace == isInsideWorkspace,
           coordinator.lastLoadRemoteImages == loadRemoteImages,
           coordinator.pdfEmbeds.updateParameters(oldMarkdown: coordinator.lastMarkdown, newMarkdown: markdown) {
            coordinator.lastMarkdown = markdown
            coordinator.lastAssetRevision = assetRevision
            return
        }

        guard coordinator.lastMarkdown != markdown
                || coordinator.lastTitle != title
                || coordinator.lastInlineTitle != inlineTitle
                || coordinator.lastBaseURL != baseDirectoryURL
                || coordinator.lastIsInsideWorkspace != isInsideWorkspace
                || coordinator.lastLoadRemoteImages != loadRemoteImages
                || coordinator.lastRenderHTML != renderHTML
                || coordinator.lastStyle != style
                || assetChanged else {
            return
        }
        loadHTML(into: webView, coordinator: coordinator, immediate: assetChanged)
    }

    func loadHTML(into webView: WKWebView, coordinator: Coordinator, immediate: Bool = false) {
        let canPatchIncremental = coordinator.hasFinishedInitialLoad
            && coordinator.lastTitle == title
            && coordinator.lastBaseURL == baseDirectoryURL
            && coordinator.lastIsInsideWorkspace == isInsideWorkspace
            && coordinator.lastLoadRemoteImages == loadRemoteImages
            && coordinator.lastRenderHTML == renderHTML
            && coordinator.lastStyle == style

        let previousBodyHTML = coordinator.lastBodyHTML
        coordinator.lastMarkdown = markdown
        coordinator.lastTitle = title
        coordinator.lastInlineTitle = inlineTitle
        coordinator.lastBaseURL = baseDirectoryURL
        coordinator.lastIsInsideWorkspace = isInsideWorkspace
        coordinator.lastLoadRemoteImages = loadRemoteImages
        coordinator.lastContentWidth = contentWidth
        coordinator.lastRenderHTML = renderHTML
        coordinator.lastStyle = style
        coordinator.lastAssetRevision = assetRevision
        coordinator.onWikiLink = onWikiLink
        coordinator.onLinkClick = onLinkClick
        coordinator.onSelectMissingImageSyntax = onSelectMissingImageSyntax
        coordinator.onEnableRemoteContent = onEnableRemoteContent
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()

        var context = MarkdownHTMLRenderContext(
            baseDirectoryURL: baseDirectoryURL,
            workspaceRootURL: workspaceRootURL,
            isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages,
            contentWidth: contentWidth,
            renderHTML: renderHTML,
            resolveImageURL: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta
        )
        context.mapsSourceLines = isUnifiedSplit
        context.style = style
        context.accent = MarkdownStyle.webAccent
        let contextSnapshot = context
        let (source, documentTitle, baseURL) = (markdown, title, baseDirectoryURL)
        let inlineTitle = inlineTitle
        coordinator.renderTask = Task { @MainActor [weak webView, context = contextSnapshot] in
            if !immediate {
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
            }
            let worker = Task.detached(priority: .userInitiated) {
                let bodyHTML = MarkdownPreviewHTMLCache.shared.body(for: source, context: context) { renderContext in
                    MarkdownHTMLRenderer(context: renderContext).renderBodyHTML(source)
                }
                return MarkdownHTMLRenderer(context: context).renderPreviewBodyHTML(bodyHTML, inlineTitle: inlineTitle)
            }
            let bodyHTML = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }

            if canPatchIncremental, let webView {
                if let encodedNext = try? JSONEncoder().encode(bodyHTML),
                   let nextJSON = String(data: encodedNext, encoding: .utf8),
                   let encodedPrev = try? JSONEncoder().encode(previousBodyHTML),
                   let prevJSON = String(data: encodedPrev, encoding: .utf8) {
                    // Diff top-level <main> children so unchanged MathJax/Mermaid SVGs, images,
                    // embedded PDFs, and code blocks stay mounted with zero flicker.
                    let patchScript = """
                    (() => {
                      const main = document.querySelector('main');
                      if (!main) return null;
                      const parse = (html) => {
                        const tpl = document.createElement('template');
                        tpl.innerHTML = html;
                        return [...tpl.content.children];
                      };
                      const nextEls = parse(\(nextJSON));
                      const nextRaws = nextEls.map(el => el.outerHTML);
                      let prevRaws = globalThis.__pppPrevRawBlocks;
                      if (!Array.isArray(prevRaws)) {
                        prevRaws = parse(\(prevJSON)).map(el => el.outerHTML);
                      }
                      const sx = window.scrollX;
                      const sy = window.scrollY;
                      if (main.children.length !== prevRaws.length) {
                        const hadPDF = !!main.querySelector('[data-preview-pdf]');
                        main.innerHTML = \(nextJSON);
                        globalThis.__pppPrevRawBlocks = nextRaws;
                        window.scrollTo(sx, sy);
                        return {
                          changed: true,
                          hasCode: !!main.querySelector('pre > code'),
                          hasMath: !!main.querySelector('[data-preview-tex]'),
                          hasMermaid: !!main.querySelector('pre.mermaid'),
                          pdfChanged: hadPDF || !!main.querySelector('[data-preview-pdf]'),
                          hasDetails: !!main.querySelector('details[data-details-index]')
                        };
                      }
                      let prefix = 0;
                      const minLen = Math.min(prevRaws.length, nextRaws.length);
                      while (prefix < minLen && prevRaws[prefix] === nextRaws[prefix]) prefix++;
                      let suffix = 0;
                      while (suffix < minLen - prefix
                             && prevRaws[prevRaws.length - 1 - suffix] === nextRaws[nextRaws.length - 1 - suffix]) {
                        suffix++;
                      }
                      if (prefix === prevRaws.length && prefix === nextRaws.length) {
                        globalThis.__pppPrevRawBlocks = nextRaws;
                        return { changed: false, hasCode: false, hasMath: false, hasMermaid: false, pdfChanged: false, hasDetails: false };
                      }
                      const removeStart = prefix;
                      const removeEnd = prevRaws.length - suffix;
                      let pdfChanged = false;
                      let hasCode = false;
                      let hasMath = false;
                      let hasMermaid = false;
                      let hasDetails = false;
                      for (let i = removeStart; i < removeEnd; i++) {
                        const child = main.children[i];
                        if (child?.matches?.('[data-preview-pdf]') || child?.querySelector?.('[data-preview-pdf]')) {
                          pdfChanged = true;
                        }
                      }
                      const anchor = removeEnd < main.children.length ? main.children[removeEnd] : null;
                      for (let i = removeEnd - 1; i >= removeStart; i--) {
                        main.children[i].remove();
                      }
                      const frag = document.createDocumentFragment();
                      for (let i = prefix; i < nextEls.length - suffix; i++) {
                        const el = nextEls[i];
                        if (el.matches('pre') && el.querySelector('code') || el.querySelector('pre > code')) hasCode = true;
                        if (el.matches('[data-preview-tex]') || el.querySelector('[data-preview-tex]')) hasMath = true;
                        if (el.matches('pre.mermaid') || el.querySelector('pre.mermaid')) hasMermaid = true;
                        if (el.matches('[data-preview-pdf]') || el.querySelector('[data-preview-pdf]')) pdfChanged = true;
                        if (el.matches('details[data-details-index]') || el.querySelector('details[data-details-index]')) hasDetails = true;
                        frag.append(el);
                      }
                      main.insertBefore(frag, anchor);
                      globalThis.__pppPrevRawBlocks = nextRaws;
                      window.scrollTo(sx, sy);
                      return {
                        changed: true,
                        hasCode,
                        hasMath: hasMath || [...main.querySelectorAll('[data-preview-tex]')].some(n => !n.querySelector('mjx-container')),
                        hasMermaid: hasMermaid || !!main.querySelector('pre.mermaid'),
                        pdfChanged,
                        hasDetails
                      };
                    })();
                    """
                    if let result = try? await webView.evaluateJavaScript(patchScript) as? [String: Any] {
                        guard !Task.isCancelled else { return }
                        coordinator.lastBodyHTML = bodyHTML
                        let hasCode = result["hasCode"] as? Bool ?? false
                        let hasMath = result["hasMath"] as? Bool ?? false
                        let hasMermaid = result["hasMermaid"] as? Bool ?? false
                        let pdfChanged = result["pdfChanged"] as? Bool ?? false
                        let hasDetails = result["hasDetails"] as? Bool ?? false
                        if hasDetails {
                            coordinator.restoreDetailsOpenState(in: webView)
                        }
                        if hasCode {
                            _ = try? await webView.evaluateJavaScript(
                                "globalThis.__pppEnhanceCodeBlocks?.(); void 0;",
                                in: nil,
                                contentWorld: MarkdownCodeCopy.world
                            )
                        }
                        if pdfChanged {
                            coordinator.pdfEmbeds.clear()
                            coordinator.pdfEmbeds.install()
                        }
                        if hasMath, !Task.isCancelled {
                            try? await MathJaxPreview.render(in: webView)
                        }
                        if hasMermaid, !Task.isCancelled {
                            do {
                                try await MermaidPreview.render(in: webView)
                            } catch where !Task.isCancelled {
                                await MermaidPreview.showUnavailable(in: webView)
                            } catch {}
                        }
                        if coordinator.isUnifiedSplit {
                            coordinator.reportUnifiedHeight(in: webView)
                        }
                        return
                    }
                }
            }

            let document = Task.detached(priority: .userInitiated) {
                MarkdownHTMLRenderer(context: context).renderDocument(bodyHTML: bodyHTML, title: documentTitle)
            }
            let html = await document.value
            guard !Task.isCancelled else { return }
            coordinator.lastBodyHTML = bodyHTML
            coordinator.hasFinishedInitialLoad = false
            coordinator.pdfEmbeds.clear()
            coordinator.diagramNavigation = nil
            let navigation = webView?.loadHTMLString(html, baseURL: baseURL)
            coordinator.needsMath = MathJaxPreview.hasMath(html)
            coordinator.needsMermaid = MermaidPreview.hasDiagrams(html)
            if coordinator.needsMermaid || coordinator.needsMath {
                coordinator.diagramNavigation = navigation
            } else {
                coordinator.scrollNavigation = navigation
            }
        }
    }

    public static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.pdfEmbeds.detach()
        nsView.configuration.userContentController.removeScriptMessageHandler(
            forName: "copyCode",
            contentWorld: MarkdownCodeCopy.world
        )
        nsView.configuration.userContentController.removeScriptMessageHandler(
            forName: "detailsToggle",
            contentWorld: Coordinator.detailsWorld
        )
        if coordinator.isUnifiedSplit {
            nsView.configuration.userContentController.removeScriptMessageHandler(
                forName: "splitHeight",
                contentWorld: Coordinator.splitHeightWorld
            )
        }
        nsView.navigationDelegate = nil
        coordinator.clickMonitor = nil
        coordinator.renderTask?.cancel()
        coordinator.diagramTask?.cancel()
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let detailsWorld = WKContentWorld.world(name: "PreviewPlusPlus.DetailsState")
        static let splitHeightWorld = WKContentWorld.world(name: "PreviewPlusPlus.SplitHeight")
        let pdfEmbeds = EmbeddedPDFWebBridge()
        weak var controller: MarkdownEditorController?
        var isUnifiedSplit = false
        var onPositions: (([[Double]]) -> Void)?
        var onSourceClick: ((Int) -> Void)?
        var onMeasuredContentHeight: ((CGFloat) -> Void)?
        var imageHandler: MarkdownLocalImages?
        var hasFinishedInitialLoad = false
        var lastMarkdown: String = ""
        var lastBodyHTML: String = ""
        var lastTitle: String = ""
        var lastInlineTitle: String?
        var lastBaseURL: URL?
        var lastIsInsideWorkspace: Bool = true
        var lastLoadRemoteImages: Bool = false
        var lastContentWidth: MarkdownContentWidth = .readable
        var lastStyle: MarkdownStyle?
        var lastRenderHTML: Bool = true
        var lastAssetRevision: Int = 0
        var lastHeadingScrollID: UUID?
        var pendingHeadingSlug: String?
        var renderTask: Task<Void, Never>?
        var diagramTask: Task<Void, Never>?
        var diagramNavigation: WKNavigation?
        var needsMath = false
        var needsMermaid = false
        var scrollNavigation: WKNavigation?
        var onWikiLink: ((String) -> Void)?
        var onLinkClick: ((MarkdownRenderedLinkClick) -> Void)?
        var onSelectMissingImageSyntax: ((String) -> Void)?
        var onEnableRemoteContent: (() -> Void)?
        var fallbackDetailsOpenState: [Int: Bool] = [:]
        var clickMonitor: DocumentClickMonitor?

        func installDetailsStateHandler(in userContentController: WKUserContentController) {
            userContentController.add(self, contentWorld: Self.detailsWorld, name: "detailsToggle")
            let script = """
            document.addEventListener('toggle', (event) => {
              const details = event.target;
              if (!(details instanceof HTMLDetailsElement)) return;
              const idx = Number(details.dataset.detailsIndex);
              if (!Number.isInteger(idx)) return;
              window.webkit.messageHandlers.detailsToggle.postMessage({ index: idx, open: details.open });
            }, true);
            """
            userContentController.addUserScript(WKUserScript(
                source: script,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: Self.detailsWorld
            ))
        }

        func installSplitHeightHandler(in userContentController: WKUserContentController) {
            isUnifiedSplit = true
            userContentController.add(self, contentWorld: Self.splitHeightWorld, name: "splitHeight")
            let script = """
            const style = document.createElement('style');
            style.textContent = 'html, body { overflow-y: hidden !important; }';
            (document.head || document.documentElement).append(style);
            let pending = false;
            const measure = () => {
              const body = document.body;
              const main = document.querySelector('main');
              if (!body || !main) return;
              const cs = getComputedStyle(body);
              const pad = (parseFloat(cs.paddingTop) || 0) + (parseFloat(cs.paddingBottom) || 0);
              const height = Math.ceil(main.getBoundingClientRect().height + pad);
              const positions = [...main.querySelectorAll(':scope > [data-md-line], :scope > .code-block > [data-md-line]')]
                .map(el => [Number(el.dataset.mdLine), el.getBoundingClientRect().top + scrollY]);
              window.webkit.messageHandlers.splitHeight.postMessage({ height, positions });
            };
            const scheduleMeasure = () => {
              if (pending) return;
              pending = true;
              requestAnimationFrame(() => {
                pending = false;
                measure();
              });
            };
            const ro = new ResizeObserver(scheduleMeasure);
            const main = document.querySelector('main');
            if (main) ro.observe(main);
            else if (document.body) ro.observe(document.body);
            document.addEventListener('click', event => {
              if (event.target.closest('a,button,input,summary,img,[data-preview-pdf]') || !getSelection().isCollapsed) return;
              const block = event.target.closest('[data-md-line]');
              if (block) window.webkit.messageHandlers.splitHeight.postMessage({ line: Number(block.dataset.mdLine) });
            });
            window.addEventListener('load', scheduleMeasure);
            document.addEventListener('toggle', scheduleMeasure, true);
            globalThis.__pppReportHeight = scheduleMeasure;
            scheduleMeasure();
            """
            userContentController.addUserScript(WKUserScript(
                source: script,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: Self.splitHeightWorld
            ))
        }

        func reportUnifiedHeight(in webView: WKWebView) {
            webView.evaluateJavaScript(
                "globalThis.__pppReportHeight?.(); void 0;",
                in: nil,
                in: Self.splitHeightWorld,
                completionHandler: nil
            )
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.frameInfo.isMainFrame,
                  let dict = message.body as? [String: Any] else { return }
            if message.name == "splitHeight" {
                if let line = dict["line"] as? Int { onSourceClick?(line) }
                if let positions = dict["positions"] as? [[Double]] { onPositions?(positions) }
                if let height = (dict["height"] as? NSNumber)?.doubleValue {
                    onMeasuredContentHeight?(CGFloat(height))
                }
                return
            }
            guard let idx = dict["index"] as? Int,
                  let isOpen = dict["open"] as? Bool else { return }
            if let controller {
                controller.detailsOpenState[idx] = isOpen
            } else {
                fallbackDetailsOpenState[idx] = isOpen
            }
        }

        func restoreDetailsOpenState(in webView: WKWebView) {
            let state = controller?.detailsOpenState ?? fallbackDetailsOpenState
            guard !state.isEmpty else { return }
            let stringKeyed = Dictionary(uniqueKeysWithValues: state.map { (String($0.key), $0.value) })
            guard let data = try? JSONSerialization.data(withJSONObject: stringKeyed),
                  let json = String(data: data, encoding: .utf8) else { return }
            let script = """
            (() => {
              const state = \(json);
              for (const el of document.querySelectorAll('details[data-details-index]')) {
                const key = el.dataset.detailsIndex;
                if (Object.hasOwn(state, key)) el.open = Boolean(state[key]);
              }
            })();
            """
            webView.evaluateJavaScript(script, in: nil, in: Self.detailsWorld, completionHandler: nil)
        }

        func scrollToHeadingIfLoaded(slug: String, in webView: WKWebView) {
            guard let encoded = try? JSONEncoder().encode(slug),
                  let json = String(data: encoded, encoding: .utf8) else { return }
            let script = """
            (() => {
              const el = document.getElementById(\(json));
              if (!el) return;
              el.scrollIntoView({ behavior: 'smooth', block: 'start' });
              const prev = el.style.backgroundColor;
              el.style.transition = 'background-color 0.35s ease';
              el.style.backgroundColor = 'rgba(116, 169, 196, 0.25)';
              setTimeout(() => { el.style.backgroundColor = prev; }, 900);
            })();
            """
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        func applyContentWidth(_ width: MarkdownContentWidth, in webView: WKWebView) {
            let mode = width == .fullWidth ? "full" : "readable"
            let script = """
            (() => {
              const body = document.body;
              if (!body) return false;
              if (body.getAttribute('data-content-width') === '\(mode)') return true;
              if (window.scrollY <= 1) {
                body.setAttribute('data-content-width', '\(mode)');
                return true;
              }
              const candidates = [...document.querySelectorAll('main p, main h1, main h2, main h3, main h4, main h5, main h6, main li, main pre, main blockquote, main .table-scroll, main details')];
              const list = candidates.length > 0 ? candidates : [...document.querySelectorAll('main > *')];
              let anchor = null;
              let anchorTop = 0;
              for (const el of list) {
                const rect = el.getBoundingClientRect();
                if (rect.bottom > 0) {
                  anchor = el;
                  anchorTop = rect.top;
                  break;
                }
              }
              body.setAttribute('data-content-width', '\(mode)');
              if (anchor) {
                const nextTop = anchor.getBoundingClientRect().top;
                const delta = nextTop - anchorTop;
                if (Math.abs(delta) > 0.5) window.scrollBy(0, delta);
              }
              return true;
            })();
            """
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            hasFinishedInitialLoad = true
            applyContentWidth(lastContentWidth, in: webView)
            restoreDetailsOpenState(in: webView)
            pdfEmbeds.install()
            if let slug = pendingHeadingSlug, !slug.isEmpty {
                pendingHeadingSlug = nil
                if !isUnifiedSplit {
                    scrollToHeadingIfLoaded(slug: slug, in: webView)
                }
            }
            if isUnifiedSplit {
                reportUnifiedHeight(in: webView)
            }
            guard let navigation, navigation === diagramNavigation else { return }
            diagramNavigation = nil
            let (renderMath, renderMermaid) = (needsMath, needsMermaid)
            diagramTask = Task { @MainActor [weak webView] in
                guard let webView else { return }
                if renderMath { try? await MathJaxPreview.render(in: webView) }
                if renderMermaid, !Task.isCancelled {
                    do {
                        try await MermaidPreview.render(in: webView)
                    } catch where !Task.isCancelled {
                        await MermaidPreview.showUnavailable(in: webView)
                    } catch {}
                }
                if self.isUnifiedSplit {
                    self.reportUnifiedHeight(in: webView)
                }
            }
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if let fragment = url.fragment {
                var target = URLComponents(url: url, resolvingAgainstBaseURL: true)
                target?.fragment = nil
                var current = webView.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: true) }
                current?.fragment = nil
                if !fragment.isEmpty, target?.url == current?.url || target?.url == lastBaseURL {
                    decisionHandler(.allow)
                    return
                }
            }
            decisionHandler(.cancel)
            let isCommandClick = navigationAction.modifierFlags.contains(.command)
                || (NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            switch url.scheme?.lowercased() {
            case "https", "http", "mailto":
                NSWorkspace.shared.open(url)
            case "previewpp-note":
                let target = String(url.absoluteString.dropFirst("previewpp-note:".count))
                if let decoded = target.removingPercentEncoding {
                    if let onLinkClick {
                        onLinkClick(MarkdownRenderedLinkClick(target: decoded, isWikilink: true, openInNewTab: isCommandClick))
                    } else {
                        onWikiLink?(decoded)
                    }
                }
            case "previewpp-mdlink":
                let target = String(url.absoluteString.dropFirst("previewpp-mdlink:".count))
                if let decoded = target.removingPercentEncoding {
                    if let onLinkClick {
                        onLinkClick(MarkdownRenderedLinkClick(target: decoded, isWikilink: false, openInNewTab: isCommandClick))
                    } else {
                        onWikiLink?(decoded)
                    }
                }
            case "previewpp-image-click":
                let rawPath = String(url.absoluteString.dropFirst("previewpp-image-click:".count))
                if let decoded = rawPath.removingPercentEncoding {
                    InlineImageQuickLookController.shared.preview(URL(fileURLWithPath: decoded))
                }
            case "previewpp-missing-image":
                let rawSyntax = String(url.absoluteString.dropFirst("previewpp-missing-image:".count))
                if let decoded = rawSyntax.removingPercentEncoding {
                    onSelectMissingImageSyntax?(decoded)
                }
            case "previewpp-load-remote":
                onEnableRemoteContent?()
            default:
                break
            }
        }
    }
}
