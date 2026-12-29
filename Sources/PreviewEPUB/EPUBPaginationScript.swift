import Foundation
import PreviewCore

/// Generates the CSS/JS reader runtime for single-chapter EPUB vertical scrolling, theming,
/// CFI position preservation, simple arrow-key navigation (Up/Down scroll, Left/Right switch chapter),
/// and reflow-safe DOM text annotations (highlight, underline, strikeOut, note).
enum EPUBPaginationScript {
    struct AnnotationPayload: Encodable, Sendable {
        let id: String
        let kind: String
        let color: String
        let bg: String
        let solid: String
        let startCFI: String
        let endCFI: String
        let quotedText: String

        init(_ annotation: EPUBAnnotation) {
            self.id = annotation.id.uuidString
            self.kind = annotation.kind.rawValue
            self.color = annotation.color.rawValue
            self.bg = annotation.color.highlightBackgroundRGBA
            self.solid = annotation.color.solidHex
            self.startCFI = annotation.startCFI
            self.endCFI = annotation.endCFI
            self.quotedText = annotation.quotedText
        }
    }

    struct RenderConfiguration: Sendable {
        let fontScalePercent: Int
        let appearance: EPUBAppearanceSettings
        let isSystemDark: Bool
        let isHighContrast: Bool
        let targetCFI: String?
        let targetScrollY: Double?
        let targetScrollRatio: Double?
        let annotations: [EPUBAnnotation]
        let activeTool: EPUBAnnotationKind?
        let highlightColor: EPUBAnnotationColor
        /// Room for floating controls. WebKit's `obscuredContentInsets` would blur the page behind them.
        let topInset: CGFloat
        /// The Mac is set to show scroll bars only while scrolling.
        let usesOverlayScrollers: Bool

        init(
            fontScalePercent: Int,
            appearance: EPUBAppearanceSettings,
            isSystemDark: Bool,
            isHighContrast: Bool,
            targetCFI: String? = nil,
            targetScrollY: Double? = nil,
            targetScrollRatio: Double? = nil,
            annotations: [EPUBAnnotation] = [],
            activeTool: EPUBAnnotationKind? = nil,
            highlightColor: EPUBAnnotationColor = .yellow,
            topInset: CGFloat = 0,
            usesOverlayScrollers: Bool = false
        ) {
            self.fontScalePercent = fontScalePercent
            self.appearance = appearance
            self.isSystemDark = isSystemDark
            self.isHighContrast = isHighContrast
            self.targetCFI = targetCFI
            self.targetScrollY = targetScrollY
            self.targetScrollRatio = targetScrollRatio
            self.annotations = annotations
            self.activeTool = activeTool
            self.highlightColor = highlightColor
            self.topInset = topInset
            self.usesOverlayScrollers = usesOverlayScrollers
        }
    }

    /// The page's scroll bar, made to look and sit like `ThinScroller` in the other documents: slim, with no
    /// track, and starting below the floating controls. WebKit has no inset for its own bar that leaves the page sharp.
    private static func scrollerStyle(
        topInset: CGFloat, isDarkPage: Bool, isHighContrast: Bool, isOverlay: Bool
    ) -> (css: String, movingKnob: String) {
        func ink(hovered: Bool) -> String {
            let opacity = ThinScroller.knobOpacity(isHovered: hovered, isHighContrast: isHighContrast)
            return "rgba(\(isDarkPage ? "255, 255, 255" : "0, 0, 0"), \(String(format: "%.2f", opacity)))"
        }
        let width = Int(ThinScroller.width)
        // `body` is where WebKit takes the page's own bar from. Boxes inside the book keep a full track.
        var css = """
        ::-webkit-scrollbar { width: \(width)px; height: \(width)px; background: transparent; }
        ::-webkit-scrollbar-track, ::-webkit-scrollbar-corner { background: transparent; }
        ::-webkit-scrollbar-thumb {
            background-color: \(ink(hovered: false));
            background-clip: padding-box;
            border: 2px solid transparent;
            border-radius: 4.5px;
            min-width: 32px;
            min-height: 32px;
        }
        ::-webkit-scrollbar-thumb:hover { background-color: \(ink(hovered: true)); }
        body::-webkit-scrollbar-track { margin-top: \(topInset)px; }
        """
        if isOverlay {
            css += """

            body::-webkit-scrollbar-thumb { background-color: var(--previewpp-knob, transparent); }
            body::-webkit-scrollbar-thumb:hover { background-color: \(ink(hovered: true)); }
            """
        }
        return (css, isOverlay ? ink(hovered: false) : "")
    }

    static func configurationScript(_ config: RenderConfiguration) -> String {
        let palette = config.appearance.theme.palette(isSystemDark: config.isSystemDark)
        let resolvedFontFamily = config.appearance.fontFamily == .original
            ? palette.defaultFont
            : config.appearance.fontFamily
        let cssFont = config.appearance.useBookStyles ? nil : resolvedFontFamily.cssFontFamily
        let zoomFactor = Double(config.fontScalePercent) / 100.0
        let computedFontPx = min(max(config.appearance.fontSizePoints * zoomFactor, 8.0), 72.0)
        let lineSpacing = config.appearance.lineSpacing
        let hPadding = config.appearance.marginPreset.horizontalPaddingPoints

        let fontFamilyDeclaration = cssFont.map { "font-family: \($0) !important;" } ?? ""
        let textAlignDeclaration = config.appearance.justified ? "text-align: justify !important;" : ""
        let hyphenDeclaration = config.appearance.hyphenation
            ? "-webkit-hyphens: auto !important; hyphens: auto !important;"
            : "-webkit-hyphens: none !important; hyphens: none !important;"
        let boldOverrides = palette.usesBoldWeight ? """
            body, p, li, div, span { font-weight: 500 !important; }
            h1, h2, h3, h4, h5, h6 { font-weight: 800 !important; }
        """ : ""
        let focusOverrides = palette.usesFocusDimming ? """
            p, li, blockquote { opacity: 0.68; transition: opacity 120ms ease; }
            p:hover, li:hover, blockquote:hover, p:focus-within, [data-pp-focus="true"] { opacity: 1 !important; }
        """ : ""
        let bookStyleReset = config.appearance.useBookStyles ? "" : """
            html, body {
                background-color: var(--pp-bg) !important;
                color: var(--pp-text) !important;
            }
            body, p, div, span, li, blockquote, dd, dt, td, th {
                color: var(--pp-text) !important;
                \(fontFamilyDeclaration)
                line-height: \(String(format: "%.2f", lineSpacing)) !important;
                \(textAlignDeclaration)
                \(hyphenDeclaration)
            }
            a, a:visited { color: var(--pp-link) !important; }
        """

        let annotationPayloads = config.annotations.map(AnnotationPayload.init)
        let annotationsData = (try? JSONEncoder().encode(annotationPayloads)) ?? Data("[]".utf8)
        let annotationsJSON = String(data: annotationsData, encoding: .utf8) ?? "[]"

        let layoutKey = "\(computedFontPx)|\(hPadding)|\(config.appearance.fontFamily.rawValue)|\(config.appearance.lineSpacing)|\(config.appearance.justified)|\(config.appearance.hyphenation)|\(config.appearance.useBookStyles)|\(config.topInset)"
        let scroller = scrollerStyle(
            topInset: config.topInset, isDarkPage: palette.isDark,
            isHighContrast: config.isHighContrast, isOverlay: config.usesOverlayScrollers
        )
        let payload: [String: Any] = [
            "scrollerCSS": scroller.css,
            "scrollerKnob": scroller.movingKnob,
            "computedFontPx": computedFontPx,
            "hPadding": hPadding,
            "topInset": config.topInset,
            "layoutKey": layoutKey,
            "targetCFI": config.targetCFI ?? "",
            "targetScrollY": config.targetScrollY ?? -1,
            "targetScrollRatio": config.targetScrollRatio ?? -1,
            "activeTool": config.activeTool?.rawValue ?? "",
            "highlightColor": config.highlightColor.rawValue,
            "highlightBg": config.highlightColor.highlightBackgroundRGBA,
            "highlightSolid": config.highlightColor.solidHex
        ]

        let jsonData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"

        let themeStyleCSS = """
        :root {
            color-scheme: \(palette.isDark ? "dark" : "light");
            --pp-bg: \(palette.backgroundHex);
            --pp-text: \(palette.textHex);
            --pp-link: \(palette.linkHex);
            --pp-highlight: \(palette.highlightHex);
            --pp-highlight-text: \(palette.highlightTextHex);
            --pp-selection: \(palette.selectionHex);
        }
        ::selection {
            background: var(--pp-selection) !important;
        }
        mark[data-pp-highlight="true"] {
            background: var(--pp-highlight) !important;
            color: var(--pp-highlight-text) !important;
            border-radius: 3px;
            padding: 0 2px;
        }
        mark.pp-epub-ann {
            color: inherit !important;
            cursor: pointer;
            transition: outline 160ms ease, filter 160ms ease;
        }
        mark.pp-epub-ann[data-pp-kind="highlight"] {
            background: var(--pp-ann-bg) !important;
            border-radius: 3px;
            padding: 1px 0;
        }
        mark.pp-epub-ann[data-pp-kind="underline"] {
            background: transparent !important;
            text-decoration: underline !important;
            text-decoration-thickness: 2px !important;
            text-underline-offset: 2px !important;
            text-decoration-color: currentColor !important;
        }
        mark.pp-epub-ann[data-pp-kind="strikeOut"] {
            background: transparent !important;
            text-decoration: line-through !important;
            text-decoration-thickness: 2px !important;
            text-decoration-color: currentColor !important;
        }
        mark.pp-epub-ann[data-pp-kind="note"] {
            background: var(--pp-ann-bg) !important;
            border-bottom: 2px dotted var(--pp-ann-solid) !important;
            border-radius: 3px;
            padding: 1px 0;
        }
        mark.pp-epub-ann[data-pp-flash="true"] {
            outline: 2px solid var(--pp-ann-solid) !important;
            outline-offset: 1px;
        }
        img, svg, video {
            max-width: 100% !important;
            height: auto !important;
        }
        table {
            max-width: 100% !important;
        }
        \(bookStyleReset)
        \(boldOverrides)
        \(focusOverrides)
        @media print {
            :root {
                color-scheme: light;
                --pp-bg: #ffffff;
                --pp-text: #000000;
                --pp-link: #000000;
            }
            html, body {
                height: auto !important;
                max-width: none !important;
                overflow: visible !important;
                margin: 0 !important;
                padding: 0 !important;
            }
            p, li, blockquote { opacity: 1 !important; }
        }
        """

        let escapedThemeCSS = themeStyleCSS
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "$", with: "\\$")

        return """
        (() => {
            if (!document.body || !document.head) return;
            window.__ppApplyConfig = window.__ppApplyConfig || function(){};
            const cfg = \(jsonString);
            cfg.themeCSS = `\(escapedThemeCSS)`;
            cfg.annotations = \(annotationsJSON);
            window.__ppApplyConfig(cfg);
        })();
        """
    }

    static let runtimeScript: String = #"""
    (() => {
        if (window.__ppReaderInitialized) return;
        window.__ppReaderInitialized = true;

        let state = {
            cfg: null,
            lastLayoutKey: null,
            scrollRatio: 0,
            isRestoring: false,
            lastSelectionNonEmpty: false,
            selectionTextTimer: 0,
            bookmarks: [],
            menuSpot: null
        };

        function applyScrollerStyle(css) {
            const style = ensureStyleElement('previewpp-scroller-style');
            if (!style || style.textContent === css) return;
            style.textContent = css;
            // WebKit keeps the bar the page started with until scrolling is turned off and on again.
            const root = document.documentElement;
            root.style.setProperty('overflow-y', 'hidden', 'important');
            void root.offsetHeight;
            root.style.setProperty('overflow-y', 'auto', 'important');
        }

        // An auto-hiding bar shows its thumb only while the page moves.
        let knobTimer = null;
        function showScrollerKnob() {
            const color = state.cfg && state.cfg.scrollerKnob;
            if (!color) return;
            const root = document.documentElement;
            if (!knobTimer) root.style.setProperty('--previewpp-knob', color);
            clearTimeout(knobTimer);
            knobTimer = setTimeout(() => {
                knobTimer = null;
                root.style.removeProperty('--previewpp-knob');
            }, 1000);
        }

        function postBridge(payload) {
            try {
                window.webkit?.messageHandlers?.epubBridge?.postMessage({ ...payload, page: location.href });
            } catch (_) {}
        }

        function ensureStyleElement(id) {
            let el = document.getElementById(id);
            if (!el && document.head) {
                el = document.createElementNS('http://www.w3.org/1999/xhtml', 'style');
                el.id = id;
                document.head.appendChild(el);
            }
            return el;
        }

        function collectTextNodes(root) {
            const nodes = [];
            if (!root) return nodes;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
            let total = 0;
            while (walker.nextNode()) {
                const node = walker.currentNode;
                nodes.push({ node, start: total, end: total + node.length });
                total += node.length;
            }
            return nodes;
        }

        function rangeToCorpusOffsets(range) {
            if (!range || !document.body) return null;
            const nodes = collectTextNodes(document.body);
            let startOffset = null;
            let endOffset = null;
            for (const entry of nodes) {
                if (entry.node === range.startContainer) {
                    startOffset = entry.start + range.startOffset;
                }
                if (entry.node === range.endContainer) {
                    endOffset = entry.start + range.endOffset;
                }
            }
            if (startOffset === null && range.startContainer.nodeType === Node.ELEMENT_NODE) {
                const targetNode = range.startContainer.childNodes[range.startOffset] || range.startContainer;
                for (const entry of nodes) {
                    if (targetNode.contains(entry.node)) {
                        startOffset = entry.start;
                        break;
                    }
                }
            }
            if (endOffset === null && range.endContainer.nodeType === Node.ELEMENT_NODE) {
                const idx = Math.max(0, range.endOffset - 1);
                const targetNode = range.endContainer.childNodes[idx] || range.endContainer;
                for (let i = nodes.length - 1; i >= 0; i--) {
                    if (targetNode.contains(nodes[i].node)) {
                        endOffset = nodes[i].end;
                        break;
                    }
                }
            }
            if (startOffset === null || endOffset === null || endOffset <= startOffset) return null;
            return { startOffset, endOffset };
        }

        function rangeFromCorpusOffsets(startOffset, endOffset) {
            if (!document.body || endOffset <= startOffset) return null;
            const nodes = collectTextNodes(document.body);
            let startEntry = null;
            let endEntry = null;
            for (const entry of nodes) {
                if (!startEntry && entry.end > startOffset) startEntry = entry;
                if (entry.end >= endOffset) {
                    endEntry = entry;
                    break;
                }
            }
            if (!startEntry || !endEntry) return null;
            const r = document.createRange();
            r.setStart(startEntry.node, Math.max(0, startOffset - startEntry.start));
            r.setEnd(endEntry.node, Math.max(0, endOffset - endEntry.start));
            return r;
        }

        function unwrapAllAnnotations() {
            if (!document.body) return;
            const marks = [...document.body.querySelectorAll('mark.pp-epub-ann')];
            if (marks.length === 0) return;
            for (const mark of marks) {
                const parent = mark.parentNode;
                if (!parent) continue;
                while (mark.firstChild) {
                    parent.insertBefore(mark.firstChild, mark);
                }
                parent.removeChild(mark);
            }
            document.body.normalize();
        }

        function nodePathForPoint(container, offset) {
            if (!container || !document.body || !document.body.contains(container)) return null;
            const steps = [];
            let cur = container;
            while (cur && cur !== document.body) {
                const parent = cur.parentNode;
                if (!parent) break;
                let idx = 0;
                for (let s = parent.firstChild; s; s = s.nextSibling) {
                    if (s === cur) break;
                    idx++;
                }
                steps.push(idx);
                cur = parent;
            }
            steps.reverse();
            return 'epubcfi(/4!' + steps.join('/') + ':' + (offset || 0) + ')';
        }

        function nodePathForRange(range) {
            if (!range) return null;
            return nodePathForPoint(range.startContainer, range.startOffset);
        }

        function resolveCFIPoint(cfi) {
            if (!cfi || !cfi.startsWith('epubcfi(') || !document.body) return null;
            const inner = cfi.slice(8, -1);
            const bangIdx = inner.indexOf('!');
            if (bangIdx < 0) return null;
            const rest = inner.slice(bangIdx + 1);
            const colonIdx = rest.indexOf(':');
            const pathPart = colonIdx >= 0 ? rest.slice(0, colonIdx) : rest;
            const offset = colonIdx >= 0 ? parseInt(rest.slice(colonIdx + 1), 10) || 0 : 0;
            const indices = pathPart.split('/').filter(Boolean).map(n => parseInt(n, 10));
            let cur = document.body;
            for (const i of indices) {
                if (!cur || !cur.childNodes || i < 0 || i >= cur.childNodes.length) {
                    return null;
                }
                cur = cur.childNodes[i];
            }
            const safeOffset = cur.nodeType === Node.TEXT_NODE
                ? Math.min(Math.max(0, offset), cur.length)
                : Math.min(Math.max(0, offset), cur.childNodes.length);
            return { node: cur, offset: safeOffset };
        }

        function resolveCFIToRange(cfi) {
            const point = resolveCFIPoint(cfi);
            if (!point) return null;
            const r = document.createRange();
            if (point.node.nodeType === Node.TEXT_NODE) {
                r.setStart(point.node, point.offset);
                r.setEnd(point.node, point.offset);
            } else {
                r.selectNodeContents(point.node);
            }
            return r;
        }

        function resolveAnnotationRange(ann) {
            const startPt = resolveCFIPoint(ann.startCFI);
            const endPt = resolveCFIPoint(ann.endCFI);
            if (startPt && endPt) {
                try {
                    const r = document.createRange();
                    r.setStart(startPt.node, startPt.offset);
                    r.setEnd(endPt.node, endPt.offset);
                    if (!r.collapsed) return r;
                } catch (_) {}
            }
            const quote = (ann.quotedText || '').trim();
            if (quote && document.body) {
                const corpusNodes = collectTextNodes(document.body);
                const fullText = corpusNodes.map(n => n.node.data).join('');
                const idx = fullText.indexOf(quote);
                if (idx >= 0) {
                    return rangeFromCorpusOffsets(idx, idx + quote.length);
                }
            }
            return null;
        }

        function wrapRangeWithAnnotation(range, ann) {
            if (!range || range.collapsed || !document.body) return;
            const root = range.commonAncestorContainer.nodeType === Node.ELEMENT_NODE
                ? range.commonAncestorContainer
                : range.commonAncestorContainer.parentElement || document.body;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
                acceptNode: (node) => {
                    if (!node.nodeValue || node.nodeValue.length === 0) return NodeFilter.FILTER_REJECT;
                    if (node.parentElement?.closest('script, style')) return NodeFilter.FILTER_REJECT;
                    try {
                        return range.intersectsNode(node) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
                    } catch (_) {
                        return NodeFilter.FILTER_REJECT;
                    }
                }
            });
            const targets = [];
            while (walker.nextNode()) {
                targets.push(walker.currentNode);
            }
            for (const textNode of targets) {
                let startOff = 0;
                let endOff = textNode.length;
                if (textNode === range.startContainer) startOff = range.startOffset;
                if (textNode === range.endContainer) endOff = range.endOffset;
                if (endOff <= startOff) continue;

                const subRange = document.createRange();
                subRange.setStart(textNode, startOff);
                subRange.setEnd(textNode, endOff);

                const mark = document.createElementNS('http://www.w3.org/1999/xhtml', 'mark');
                mark.className = 'pp-epub-ann';
                mark.dataset.ppAnnId = ann.id;
                mark.dataset.ppKind = ann.kind;
                mark.dataset.ppColor = ann.color;
                mark.style.setProperty('--pp-ann-bg', ann.bg);
                mark.style.setProperty('--pp-ann-solid', ann.solid);
                try {
                    subRange.surroundContents(mark);
                } catch (_) {}
            }
        }

        function renderAnnotations(annotations) {
            unwrapAllAnnotations();
            state.bookmarks = [];
            if (!Array.isArray(annotations) || annotations.length === 0) return;
            // Compute corpus ranges before wrapping so stacked annotations never invalidate each other.
            const resolved = [];
            for (const ann of annotations) {
                const r = resolveAnnotationRange(ann);
                if (ann.kind === 'bookmark') {
                    // Kept as a place in the text, which stays right when highlights split the nodes around it.
                    state.bookmarks.push({ id: ann.id, start: (r && rangeToCorpusOffsets(r))?.startOffset ?? null });
                    continue;
                }
                if (!r) continue;
                const offsets = rangeToCorpusOffsets(r);
                if (offsets) {
                    resolved.push({ ann, offsets });
                }
            }
            for (const item of resolved) {
                const freshRange = rangeFromCorpusOffsets(item.offsets.startOffset, item.offsets.endOffset);
                if (freshRange) {
                    wrapRangeWithAnnotation(freshRange, item.ann);
                }
            }
        }

        function canonicalRangePayloadForSelectionRange(rawRange) {
            if (!rawRange || rawRange.collapsed) return null;
            const quote = rawRange.toString().trim();
            if (!quote) return null;
            const offsets = rangeToCorpusOffsets(rawRange);
            if (!offsets) return null;

            const savedAnnotations = state.cfg?.annotations || [];
            unwrapAllAnnotations();
            const canonicalRange = rangeFromCorpusOffsets(offsets.startOffset, offsets.endOffset);
            const startCFI = canonicalRange ? nodePathForPoint(canonicalRange.startContainer, canonicalRange.startOffset) : null;
            const endCFI = canonicalRange ? nodePathForPoint(canonicalRange.endContainer, canonicalRange.endOffset) : null;
            renderAnnotations(savedAnnotations);
            if (!startCFI || !endCFI) return null;
            return { startCFI, endCFI, quotedText: quote };
        }

        function noteRangeFromClickTarget(target) {
            if (!document.body || !(target instanceof Element)) return null;
            const block = target.closest('p, li, blockquote, h1, h2, h3, h4, h5, h6, td, th, div') || document.body;
            const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT, {
                acceptNode: (n) => (n.nodeValue && n.nodeValue.trim()) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT
            });
            if (!walker.nextNode()) return null;
            const node = walker.currentNode;
            const trimmed = node.nodeValue.trim();
            const leading = node.nodeValue.indexOf(trimmed);
            const r = document.createRange();
            r.setStart(node, Math.max(0, leading));
            r.setEnd(node, Math.min(node.length, leading + Math.min(trimmed.length, 48)));
            return r;
        }

        // The first words of the paragraph at a point, or `null` on a page without text, such as a cover.
        function bookmarkSpotAt(x, y) {
            const nodes = collectTextNodes(document.body);
            const hasWords = ({ node }) => node.data.trim() && !node.parentElement?.closest('script, style');
            const caret = document.caretRangeFromPoint(x, y);
            let at = caret?.startContainer || document.body;
            if (at.nodeType === Node.ELEMENT_NODE) at = at.childNodes[caret?.startOffset ?? 0] || at;
            let block = at.nodeType === Node.ELEMENT_NODE ? at : at.parentElement;
            while (block && block !== document.body && getComputedStyle(block).display.startsWith('inline')) block = block.parentElement;
            // Text directly in the body has no paragraph around it.
            const root = !block || block === document.body ? at : block;
            let index = nodes.findIndex(entry => hasWords(entry)
                && (root.contains(entry.node) || (root.compareDocumentPosition(entry.node) & Node.DOCUMENT_POSITION_FOLLOWING)));
            if (index < 0) index = nodes.findLastIndex(hasWords);
            if (index < 0) return null;
            const lead = nodes[index].node.data.search(/\S/);
            const startOffset = nodes[index].start + lead;
            let words = nodes[index].node.data.slice(lead);
            for (let i = index + 1; i < nodes.length && words.length <= 120 && root.contains(nodes[i].node); i++) {
                words += nodes[i].node.data;
            }
            if (words.length > 120) words = words.slice(0, 120).replace(/\s+\S*$/, '');
            return { startOffset, endOffset: startOffset + words.trimEnd().length };
        }

        function findVisibleFirstRange() {
            if (!document.body) return null;
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
                acceptNode: (n) => (n.nodeValue && n.nodeValue.trim()) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT
            });
            const vw = window.innerWidth;
            const vh = window.innerHeight;
            // Text above this line is behind the controls floating over the page.
            const top = (state.cfg && state.cfg.topInset) || 0;
            let fallbackNode = null;
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!fallbackNode) fallbackNode = node;
                const r = document.createRange();
                r.selectNodeContents(node);
                const rect = r.getBoundingClientRect();
                if (rect.width === 0 && rect.height === 0) continue;
                if (rect.right > 0 && rect.left < vw && rect.bottom > top && rect.top < vh) {
                    const out = document.createRange();
                    out.setStart(node, 0);
                    out.setEnd(node, Math.min(1, node.length));
                    return out;
                }
            }
            if (fallbackNode) {
                const out = document.createRange();
                out.setStart(fallbackNode, 0);
                out.setEnd(fallbackNode, Math.min(1, fallbackNode.length));
                return out;
            }
            return null;
        }

        function captureCFI() {
            return nodePathForRange(findVisibleFirstRange());
        }

        function linkedElement(hash) {
            const raw = hash.slice(1);
            if (!raw) return null;
            const find = (name) => document.getElementById(name) || document.querySelector(`a[name="${CSS.escape(name)}"]`);
            try {
                return find(raw) || find(decodeURIComponent(raw));
            } catch (_) {
                return null;
            }
        }

        // The page scrolls there by itself, leaving the room set by `scroll-padding-top`.
        function linkedScrollY(element) {
            const { sy, maxScroll } = currentScrollMetrics();
            const room = 24 + ((state.cfg && state.cfg.topInset) || 0);
            return Math.min(maxScroll, Math.max(0, Math.round(sy + element.getBoundingClientRect().top - room)));
        }

        // While the address names a link's spot, WebKit can go back there after any layout, even once the reader has moved on.
        function forgetLinkedSpot() {
            if (location.href.includes('#')) history.replaceState(history.state, '', location.href.split('#')[0]);
        }

        function currentScrollMetrics() {
            const scroller = document.scrollingElement || document.documentElement;
            const sy = Math.max(0, window.scrollY);
            const maxScroll = scroller ? Math.max(0, scroller.scrollHeight - window.innerHeight) : 0;
            const ratio = maxScroll > 0 ? Math.min(1, Math.max(0, sy / maxScroll)) : 0;
            return { sy, maxScroll, ratio };
        }

        function reportPosition(includeCFI) {
            const cfi = includeCFI ? captureCFI() : null;
            const { sy, ratio } = currentScrollMetrics();
            postBridge({
                type: 'position',
                cfi: cfi || '',
                scrollY: sy,
                scrollRatio: ratio
            });
        }

        window.__ppApplySelectionAnnotation = function(kind, color, bg, solid) {
            const sel = window.getSelection();
            if (!sel || sel.rangeCount === 0 || sel.isCollapsed) return false;
            const payload = canonicalRangePayloadForSelectionRange(sel.getRangeAt(0));
            if (!payload) return false;
            sel.removeAllRanges();
            state.lastSelectionNonEmpty = false;
            postBridge({
                type: 'selectionState',
                hasSelection: false
            });
            postBridge({
                type: 'createAnnotation',
                kind,
                color,
                startCFI: payload.startCFI,
                endCFI: payload.endCFI,
                quotedText: payload.quotedText
            });
            return true;
        };

        // WebKit opens the menu after this, so the app already knows whether to offer "Add" or "Remove".
        window.addEventListener('contextmenu', (event) => {
            state.menuSpot = bookmarkSpotAt(event.clientX, event.clientY);
            const start = state.menuSpot?.startOffset ?? null;
            postBridge({ type: 'contextMenu', bookmark: state.bookmarks.find(entry => entry.start === start)?.id || '' });
        }, true);

        window.__ppAddBookmark = function() {
            const spot = state.menuSpot;
            const range = spot && rangeFromCorpusOffsets(spot.startOffset, spot.endOffset);
            const top = 'epubcfi(/4!:0)';
            const payload = canonicalRangePayloadForSelectionRange(range) || { startCFI: top, endCFI: top, quotedText: '' };
            postBridge({ type: 'createAnnotation', kind: 'bookmark', color: 'yellow', ...payload });
        };

        window.__ppScrollToAnnotation = function(annotationID) {
            const marks = [...document.querySelectorAll('mark.pp-epub-ann')].filter(el => el.dataset.ppAnnId === annotationID);
            const bookmark = state.bookmarks.find(entry => entry.id === annotationID);
            if (bookmark) {
                const range = bookmark.start === null ? null : rangeFromCorpusOffsets(bookmark.start, bookmark.start + 1);
                const top = range ? window.scrollY + range.getBoundingClientRect().top - 24 - (state.cfg?.topInset || 0) : 0;
                window.scrollTo({ top: Math.max(0, top), behavior: 'smooth' });
                return true;
            }
            if (marks.length === 0) return false;
            marks[0].scrollIntoView({ behavior: 'smooth', block: 'center' });
            for (const m of marks) {
                m.dataset.ppFlash = 'true';
            }
            setTimeout(() => {
                for (const m of marks) {
                    delete m.dataset.ppFlash;
                }
            }, 900);
            return true;
        };

        window.__ppApplyConfig = function(cfg) {
            const hasExplicitTarget = Boolean(cfg.targetCFI)
                || (typeof cfg.targetScrollY === 'number' && cfg.targetScrollY >= 0)
                || (typeof cfg.targetScrollRatio === 'number' && cfg.targetScrollRatio >= 0);
            const nextLayoutKey = cfg.layoutKey || '';
            const layoutChanged = !state.cfg || state.lastLayoutKey !== nextLayoutKey;

            // The styles below move the text after the page has already scrolled to its link's spot.
            const linkedSpot = !hasExplicitTarget && !state.cfg ? linkedElement(location.hash) : null;
            forgetLinkedSpot();

            // Only tool, color, or annotations changed: never touch scroll position.
            if (!hasExplicitTarget && !layoutChanged && state.cfg) {
                const preservedX = window.scrollX;
                const preservedY = window.scrollY;
                state.cfg = cfg;
                const themeStyle = ensureStyleElement('previewpp-epub-style');
                if (themeStyle) themeStyle.textContent = cfg.themeCSS || '';
                applyScrollerStyle(cfg.scrollerCSS || '');
                renderAnnotations(cfg.annotations || []);
                if (Math.abs(window.scrollY - preservedY) > 0.5) {
                    window.scrollTo(preservedX, preservedY);
                }
                return;
            }

            let reflowAnchorRange = null;
            let reflowAnchorTop = 0;
            if (!hasExplicitTarget && layoutChanged && state.cfg && window.scrollY > 1) {
                reflowAnchorRange = findVisibleFirstRange();
                if (reflowAnchorRange) {
                    reflowAnchorTop = reflowAnchorRange.getBoundingClientRect().top;
                }
            }

            state.cfg = cfg;
            state.lastLayoutKey = nextLayoutKey;

            const themeStyle = ensureStyleElement('previewpp-epub-style');
            if (themeStyle) themeStyle.textContent = cfg.themeCSS || '';

            document.documentElement.style.setProperty('height', 'auto', 'important');
            document.documentElement.style.setProperty('max-height', 'none', 'important');
            document.documentElement.style.setProperty('overflow-y', 'auto', 'important');
            document.documentElement.style.setProperty('overflow-x', 'hidden', 'important');
            document.body.style.setProperty('height', 'auto', 'important');
            document.body.style.setProperty('max-height', 'none', 'important');
            document.body.style.setProperty('overflow-y', 'visible', 'important');

            const layoutStyle = ensureStyleElement('previewpp-layout-style');
            if (layoutStyle) {
                layoutStyle.textContent = `
                    html { scroll-padding-top: ${24 + cfg.topInset}px !important; }
                    body { font-size: ${cfg.computedFontPx}px !important; }
                    @media screen {
                        body {
                            max-width: 720px !important;
                            margin: ${28 + cfg.topInset}px auto 28px !important;
                            padding: 0 ${cfg.hPadding}px !important;
                            box-sizing: border-box !important;
                        }
                    }
                `;
            }
            applyScrollerStyle(cfg.scrollerCSS || '');

            renderAnnotations(cfg.annotations || []);

            if (hasExplicitTarget) {
                const { maxScroll } = currentScrollMetrics();
                if (typeof cfg.targetScrollY === 'number' && cfg.targetScrollY >= 0 && cfg.targetScrollY <= maxScroll + 24) {
                    window.scrollTo(0, Math.min(maxScroll, cfg.targetScrollY));
                } else if (cfg.targetCFI) {
                    const range = resolveCFIToRange(cfg.targetCFI);
                    if (range) {
                        const rect = range.getBoundingClientRect();
                        window.scrollTo(0, Math.max(0, Math.round(window.scrollY + rect.top - 24 - cfg.topInset)));
                    }
                } else if (typeof cfg.targetScrollRatio === 'number' && cfg.targetScrollRatio >= 0) {
                    window.scrollTo(0, Math.round(Math.min(1, Math.max(0, cfg.targetScrollRatio)) * maxScroll));
                }
            } else if (linkedSpot) {
                window.scrollTo(0, linkedScrollY(linkedSpot));
            } else if (reflowAnchorRange) {
                const nextTop = reflowAnchorRange.getBoundingClientRect().top;
                const delta = nextTop - reflowAnchorTop;
                if (Math.abs(delta) > 0.5) {
                    window.scrollBy(0, delta);
                }
            }
            const metrics = currentScrollMetrics();
            state.scrollRatio = metrics.ratio;
            reportPosition(true);
        };

        document.addEventListener('selectionchange', () => {
            const sel = window.getSelection();
            const nonEmpty = Boolean(sel && !sel.isCollapsed && sel.toString().trim().length > 0);
            if (nonEmpty !== state.lastSelectionNonEmpty) {
                state.lastSelectionNonEmpty = nonEmpty;
                postBridge({ type: 'selectionState', hasSelection: nonEmpty });
            }
            // The text follows once the drag settles, rather than on every step of it.
            clearTimeout(state.selectionTextTimer);
            state.selectionTextTimer = setTimeout(() => {
                const settled = window.getSelection();
                postBridge({
                    type: 'selectionText',
                    text: settled && !settled.isCollapsed ? settled.toString().slice(0, 100000) : ''
                });
            }, 80);
        });

        window.addEventListener('mouseup', (event) => {
            const cfg = state.cfg;
            const sel = window.getSelection();
            const hasSelection = Boolean(sel && sel.rangeCount > 0 && !sel.isCollapsed && sel.toString().trim().length > 0);

            if (cfg && cfg.activeTool) {
                if (hasSelection) {
                    const payload = canonicalRangePayloadForSelectionRange(sel.getRangeAt(0));
                    if (payload) {
                        sel.removeAllRanges();
                        state.lastSelectionNonEmpty = false;
                        postBridge({ type: 'selectionState', hasSelection: false });
                        postBridge({
                            type: 'createAnnotation',
                            kind: cfg.activeTool,
                            color: cfg.highlightColor || 'yellow',
                            startCFI: payload.startCFI,
                            endCFI: payload.endCFI,
                            quotedText: payload.quotedText
                        });
                        return;
                    }
                } else if (cfg.activeTool === 'note') {
                    const target = event.target;
                    if (target instanceof Element && !target.closest('mark.pp-epub-ann, a, button, input')) {
                        const range = noteRangeFromClickTarget(target);
                        const payload = canonicalRangePayloadForSelectionRange(range);
                        if (payload) {
                            postBridge({
                                type: 'createAnnotation',
                                kind: 'note',
                                color: cfg.highlightColor || 'yellow',
                                startCFI: payload.startCFI,
                                endCFI: payload.endCFI,
                                quotedText: payload.quotedText
                            });
                            return;
                        }
                    }
                }
            }

            if (!hasSelection && event.target instanceof Element) {
                const mark = event.target.closest('mark.pp-epub-ann');
                if (mark && mark.dataset.ppAnnId) {
                    postBridge({ type: 'clickAnnotation', id: mark.dataset.ppAnnId });
                }
            }
        });

        window.addEventListener('hashchange', forgetLinkedSpot);

        // Back returns to where a link was followed from, so the page says where it is before it moves.
        window.addEventListener('click', (event) => {
            const link = event.target instanceof Element ? event.target.closest('a, area') : null;
            const href = link && (link.getAttribute('href') ?? link.getAttributeNS('http://www.w3.org/1999/xlink', 'href'));
            if (!href) return;
            reportPosition(true);
            let url;
            try { url = new URL(href, document.baseURI); } catch (_) { return; }
            if (!url.href.includes('#') || url.href.split('#')[0] !== location.href.split('#')[0]) return;
            const element = linkedElement(url.hash);
            const isTop = url.hash === '' || url.hash.toLowerCase() === '#top';
            if (!element && !isTop) return;
            const { sy, maxScroll } = currentScrollMetrics();
            const nextY = element ? linkedScrollY(element) : 0;
            if (Math.abs(nextY - sy) < 2) return;
            postBridge({ type: 'jump' });
            postBridge({ type: 'position', cfi: '', scrollY: nextY, scrollRatio: maxScroll > 0 ? nextY / maxScroll : 0 });
        });

        // Up/Down, Page Up/Page Down and Home/End scroll the chapter; Left/Right switch chapters.
        window.addEventListener('keydown', (event) => {
            if (event.defaultPrevented || event.isComposing || event.ctrlKey || event.metaKey || event.shiftKey) return;
            const target = event.target;
            if (target instanceof Element &&
                target.closest('input, textarea, select, button, [contenteditable]:not([contenteditable="false"])')) return;

            const isArrow = event.key === 'ArrowUp' || event.key === 'ArrowDown';
            const isPage = event.key === 'PageUp' || event.key === 'PageDown';
            const isEnd = event.key === 'Home' || event.key === 'End';
            if (isArrow || isPage || isEnd) {
                const scroller = document.scrollingElement || document.documentElement;
                if (!scroller || scroller.scrollHeight <= scroller.clientHeight) return;
                event.preventDefault();
                if (isEnd) {
                    window.scrollTo(0, event.key === 'Home' ? 0 : scroller.scrollHeight);
                    return;
                }
                const screen = Math.max(100, window.innerHeight - 24 - ((state.cfg && state.cfg.topInset) || 0));
                const step = isPage ? (event.altKey ? screen / 2 : screen) : (event.altKey ? screen : 48);
                window.scrollBy(0, event.key === 'ArrowUp' || event.key === 'PageUp' ? -step : step);
                return;
            }

            if (!event.altKey && (event.key === 'ArrowLeft' || event.key === 'ArrowRight')) {
                event.preventDefault();
                reportPosition(true);
                postBridge({
                    type: 'chapterStep',
                    delta: event.key === 'ArrowLeft' ? -1 : 1
                });
            }
        }, { capture: true });

        let scrollReportTimer = null;
        window.addEventListener('scroll', () => {
            showScrollerKnob();
            if (!state.isRestoring) {
                const scroller = document.scrollingElement || document.documentElement;
                if (scroller) {
                    const maxScroll = Math.max(1, scroller.scrollHeight - window.innerHeight);
                    state.scrollRatio = Math.min(1, Math.max(0, window.scrollY / maxScroll));
                }
            }
            if (!scrollReportTimer) {
                scrollReportTimer = setTimeout(() => {
                    scrollReportTimer = null;
                    reportPosition(true);
                }, 120);
            }
        }, { passive: true });

        window.addEventListener('resize', () => {
            const scroller = document.scrollingElement || document.documentElement;
            if (!scroller || state.scrollRatio <= 0) return;
            state.isRestoring = true;
            requestAnimationFrame(() => {
                const maxScroll = Math.max(0, scroller.scrollHeight - window.innerHeight);
                window.scrollTo(0, Math.round(state.scrollRatio * maxScroll));
                requestAnimationFrame(() => { state.isRestoring = false; });
            });
        });
    })();
    """#
}
