import Foundation
import PreviewCore

/// Generates the CSS/JS reader runtime for EPUB layout, theming, virtualization, CFI anchoring, and KEY_MAP navigation.
enum EPUBPaginationScript {
    struct RenderConfiguration: Sendable {
        let fontScalePercent: Int
        let appearance: EPUBAppearanceSettings
        let displayMode: DefaultPDFDisplayMode
        let zoomMode: TabZoomMode
        let isSystemDark: Bool
        let isHighContrast: Bool
        let reduceMotion: Bool
        let isRTL: Bool
        let isFixedLayout: Bool
        let renditionSpread: String?
        let chapterIndex: Int
        let chapterCount: Int
        let landAtEnd: Bool
        let targetCFI: String?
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
        let cardShadow = palette.isDark
            ? "0 2px 10px rgba(0,0,0,0.45)"
            : "0 4px 16px rgba(0,0,0,0.08)"
        let borderColor = config.isHighContrast
            ? (palette.isDark ? "#FFFFFF" : "#000000")
            : palette.cardBorderHex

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

        let payload: [String: Any] = [
            "displayMode": config.displayMode.rawValue,
            "zoomScale": zoomFactor,
            "fontScalePercent": config.fontScalePercent,
            "computedFontPx": computedFontPx,
            "hPadding": hPadding,
            "lineSpacing": lineSpacing,
            "isRTL": config.isRTL,
            "isFixedLayout": config.isFixedLayout,
            "renditionSpread": config.renditionSpread ?? "",
            "showCoverAlone": config.appearance.showCoverAlone,
            "reduceMotion": config.reduceMotion,
            "chapterIndex": config.chapterIndex,
            "chapterCount": config.chapterCount,
            "landAtEnd": config.landAtEnd,
            "targetCFI": config.targetCFI ?? "",
            "bgHex": palette.backgroundHex,
            "surfaceHex": palette.surfaceHex,
            "borderHex": borderColor,
            "textHex": palette.textHex,
            "mutedHex": palette.mutedHex,
            "linkHex": palette.linkHex,
            "highlightHex": palette.highlightHex,
            "highlightTextHex": palette.highlightTextHex,
            "selectionHex": palette.selectionHex,
            "cardShadow": cardShadow,
            "isDark": palette.isDark
        ]

        let jsonData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? "{}"

        let themeStyleCSS = """
        :root {
            color-scheme: \(palette.isDark ? "dark" : "light");
            --pp-bg: \(palette.backgroundHex);
            --pp-surface: \(palette.surfaceHex);
            --pp-border: \(borderColor);
            --pp-text: \(palette.textHex);
            --pp-muted: \(palette.mutedHex);
            --pp-link: \(palette.linkHex);
            --pp-highlight: \(palette.highlightHex);
            --pp-highlight-text: \(palette.highlightTextHex);
            --pp-selection: \(palette.selectionHex);
            --pp-shadow: \(cardShadow);
        }
        ::selection {
            background: var(--pp-selection) !important;
        }
        mark, [data-pp-highlight="true"] {
            background: var(--pp-highlight) !important;
            color: var(--pp-highlight-text) !important;
            border-radius: 3px;
            padding: 0 2px;
        }
        img, svg, video {
            max-width: 100% !important;
            height: auto !important;
            object-fit: contain;
        }
        table {
            max-width: 100% !important;
        }
        \(bookStyleReset)
        \(boldOverrides)
        \(focusOverrides)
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
            window.__ppApplyConfig(cfg);
        })();
        """
    }

    static let runtimeScript: String = #"""
    (() => {
        if (window.__ppReaderInitialized) return;
        window.__ppReaderInitialized = true;

        // Single source of truth for arrow key directions across all 4 modes.
        const KEY_MAP = Object.freeze({
            ltr: Object.freeze({ forward: ['ArrowDown', 'ArrowRight'], backward: ['ArrowUp', 'ArrowLeft'] }),
            rtl: Object.freeze({ forward: ['ArrowDown', 'ArrowLeft'], backward: ['ArrowUp', 'ArrowRight'] })
        });

        let state = {
            cfg: null,
            isVerticalWriting: false,
            effectiveMode: 'singlePageContinuous',
            totalPages: 1,
            currentPage: 0,
            totalSpreads: 1,
            currentSpread: 0,
            hasCoverSpacer: false,
            colWidth: 720,
            colStride: 720,
            cardWidth: 720,
            cardHeight: 1080,
            cardContentWidth: 648,
            cardContentHeight: 1008,
            lastFlipAt: 0,
            flipAnim: null,
            scrollAnim: null,
            scrollTargetY: null,
            lastBoundaryBeepAt: 0,
            wheelLockedUntil: 0,
            resizeTimer: null,
            lastReportedPage: -1,
            lastReportedTotal: -1,
            virtualHost: null,
            sourceFlowEl: null,
            cardElements: [],
            liveSet: new Set()
        };

        function postBridge(payload) {
            try {
                window.webkit?.messageHandlers?.epubBridge?.postMessage(payload);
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

        function detectVerticalWriting() {
            const wm = getComputedStyle(document.body || document.documentElement).writingMode || '';
            return wm.startsWith('vertical');
        }

        function isPaginatedMode(mode) {
            return mode === 'singlePage' || mode === 'twoUp';
        }

        function isTwoUpMode(mode) {
            return mode === 'twoUp' || mode === 'twoUpContinuous';
        }

        function teardownVirtualContinuous() {
            if (!state.virtualHost) return;
            const flow = state.sourceFlowEl;
            if (flow) {
                while (flow.firstChild) {
                    document.body.appendChild(flow.firstChild);
                }
            }
            state.virtualHost.remove();
            state.virtualHost = null;
            state.sourceFlowEl = null;
            state.cardElements = [];
            state.liveSet.clear();
        }

        function removeCoverSpacer() {
            document.body?.classList.remove('previewpp-cover-alone');
            state.hasCoverSpacer = false;
        }

        function fitMediaAndTables(maxWidth, maxHeight) {
            for (const img of document.querySelectorAll('img, svg')) {
                img.style.maxWidth = maxWidth + 'px';
                if (maxHeight > 0) img.style.maxHeight = maxHeight + 'px';
            }
            for (const table of document.querySelectorAll('table')) {
                table.style.zoom = '';
                const naturalW = Math.max(table.scrollWidth, table.getBoundingClientRect().width);
                if (naturalW > maxWidth && maxWidth > 40) {
                    table.style.zoom = String(Math.max(0.35, maxWidth / naturalW));
                }
            }
        }

        // Compute a stable lightweight CFI-like DOM locator from an element/text node inside document.body.
        function nodePathForRange(range) {
            if (!range || !document.body) return null;
            let container = range.startContainer;
            let offset = range.startOffset || 0;
            if (!document.body.contains(container)) return null;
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
            return 'epubcfi(/4!' + steps.join('/') + ':' + offset + ')';
        }

        function findVisibleFirstRange() {
            if (!document.body) return null;
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
                acceptNode: (n) => {
                    if (!n.nodeValue || !n.nodeValue.trim()) return NodeFilter.FILTER_REJECT;
                    if (n.parentElement?.closest('#previewpp-cover-spacer, #previewpp-spine-shadow, .pp-virtual-cards')) {
                        return NodeFilter.FILTER_REJECT;
                    }
                    return NodeFilter.FILTER_ACCEPT;
                }
            });
            const vw = window.innerWidth;
            const vh = window.innerHeight;
            let fallbackNode = null;
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!fallbackNode) fallbackNode = node;
                const r = document.createRange();
                r.selectNodeContents(node);
                const rect = r.getBoundingClientRect();
                if (rect.width === 0 && rect.height === 0) continue;
                if (rect.right > 0 && rect.left < vw && rect.bottom > 0 && rect.top < vh) {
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
            const cfg = state.cfg;
            if (!cfg) return null;
            if (state.virtualHost && state.sourceFlowEl) {
                const cardIdx = state.currentPage;
                return 'epubcfi(/4/card:' + cardIdx + ')';
            }
            return nodePathForRange(findVisibleFirstRange());
        }

        function resolveCFIToRange(cfi) {
            if (!cfi || !cfi.startsWith('epubcfi(') || !document.body) return null;
            if (cfi.startsWith('epubcfi(/4/card:')) {
                const num = parseInt(cfi.slice('epubcfi(/4/card:'.length), 10);
                return Number.isFinite(num) ? { cardIndex: num } : null;
            }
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
            const r = document.createRange();
            if (cur.nodeType === Node.TEXT_NODE) {
                r.setStart(cur, Math.min(offset, cur.length));
                r.setEnd(cur, Math.min(offset, cur.length));
            } else {
                r.selectNodeContents(cur);
            }
            return { range: r };
        }

        function updateSpineShadow(show) {
            let spine = document.getElementById('previewpp-spine-shadow');
            if (!show) {
                if (spine) spine.remove();
                return;
            }
            if (!spine) {
                spine = document.createElement('div');
                spine.id = 'previewpp-spine-shadow';
                spine.setAttribute('aria-hidden', 'true');
                document.documentElement.appendChild(spine);
            }
            spine.style.cssText = 'position:fixed;top:24px;bottom:24px;left:50%;width:16px;transform:translateX(-50%);pointer-events:none;z-index:9998;'
                + 'background:linear-gradient(to right, rgba(0,0,0,0.0), rgba(0,0,0,0.07), rgba(0,0,0,0.0));';
        }

        function applyPaginatedLayout(cfg) {
            teardownVirtualContinuous();
            removeCoverSpacer();

            const W = Math.max(320, window.innerWidth);
            const H = Math.max(240, window.innerHeight);
            const narrowTwoUp = cfg.displayMode === 'twoUp' && W < 600;
            const useTwoUp = cfg.displayMode === 'twoUp' && !narrowTwoUp;
            state.effectiveMode = useTwoUp ? 'twoUp' : 'singlePage';

            const vPad = 24;
            const availH = Math.max(180, H - vPad * 2);
            let colW, colGap, padX, stepW;

            if (useTwoUp) {
                padX = 24;
                colGap = 48;
                colW = Math.max(120, Math.floor((W - padX * 2 - colGap) / 2));
                stepW = colW + colGap;
            } else {
                colW = Math.min(720, Math.max(200, W - 48));
                padX = Math.max(24, Math.floor((W - colW) / 2));
                colGap = Math.max(48, W - colW);
                stepW = colW + colGap;
            }

            state.colWidth = colW;
            state.colStride = stepW;

            const useCoverAlone = useTwoUp && cfg.showCoverAlone && cfg.chapterIndex === 0;
            if (useCoverAlone) {
                document.body.classList.add('previewpp-cover-alone');
                state.hasCoverSpacer = true;
            }

            document.documentElement.style.setProperty('height', '100vh', 'important');
            document.documentElement.style.setProperty('max-height', 'none', 'important');
            document.documentElement.style.setProperty('overflow-x', 'auto', 'important');
            document.documentElement.style.setProperty('overflow-y', 'hidden', 'important');
            document.body.style.removeProperty('height');
            document.body.style.removeProperty('max-height');
            document.body.style.setProperty('overflow-y', 'visible', 'important');

            const layoutStyle = ensureStyleElement('previewpp-layout-style');
            layoutStyle.textContent = `
                body {
                    height: ${availH}px !important;
                    max-height: ${availH}px !important;
                    max-width: none !important;
                    margin: ${vPad}px 0 !important;
                    padding: 0 ${padX}px !important;
                    box-sizing: border-box !important;
                    column-width: ${colW}px !important;
                    column-gap: ${colGap}px !important;
                    column-fill: auto !important;
                    overflow-y: visible !important;
                    font-size: ${cfg.computedFontPx}px !important;
                }
                body.previewpp-cover-alone::before {
                    content: "";
                    display: block;
                    height: ${availH}px;
                    width: 100%;
                    break-after: column;
                    -webkit-column-break-after: always;
                    pointer-events: none;
                }
            `;

            updateSpineShadow(useTwoUp);
            fitMediaAndTables(colW, availH - 12);

            const totalCols = Math.max(1, Math.round((Math.max(document.body.scrollWidth, document.documentElement.scrollWidth) - padX * 2 + colGap) / Math.max(1, stepW)));
            state.totalPages = totalCols;
            state.totalSpreads = useTwoUp ? Math.max(1, Math.ceil(totalCols / 2)) : totalCols;

            if (cfg.targetCFI) {
                const resolved = resolveCFIToRange(cfg.targetCFI);
                if (resolved?.range) {
                    const rect = resolved.range.getBoundingClientRect();
                    const absX = rect.left + window.scrollX;
                    const pageIdx = Math.max(0, Math.min(totalCols - 1, Math.floor(absX / Math.max(1, stepW))));
                    if (useTwoUp) {
                        jumpToSpread(Math.floor(pageIdx / 2), false);
                    } else {
                        jumpToPage(pageIdx, false);
                    }
                    reportPageState(true);
                    return;
                }
            }

            if (cfg.landAtEnd) {
                if (useTwoUp) jumpToSpread(state.totalSpreads - 1, false);
                else jumpToPage(totalCols - 1, false);
            } else {
                const clampedPage = Math.max(0, Math.min(totalCols - 1, state.currentPage));
                if (useTwoUp) jumpToSpread(Math.floor(clampedPage / 2), false);
                else jumpToPage(clampedPage, false);
            }
            reportPageState(true);
        }

        function applyContinuousLayout(cfg) {
            removeCoverSpacer();
            updateSpineShadow(false);

            const W = Math.max(320, window.innerWidth);
            const H = Math.max(240, window.innerHeight);
            const narrowTwoUp = cfg.displayMode === 'twoUpContinuous' && W < 600;
            const useTwoUp = cfg.displayMode === 'twoUpContinuous' && !narrowTwoUp;
            state.effectiveMode = useTwoUp ? 'twoUpContinuous' : 'singlePageContinuous';

            document.documentElement.style.setProperty('height', 'auto', 'important');
            document.documentElement.style.setProperty('max-height', 'none', 'important');
            document.documentElement.style.setProperty('overflow-y', 'auto', 'important');
            document.documentElement.style.setProperty('overflow-x', 'hidden', 'important');
            document.body.style.setProperty('height', 'auto', 'important');
            document.body.style.setProperty('max-height', 'none', 'important');
            document.body.style.setProperty('overflow-y', 'visible', 'important');

            const cardMaxW = cfg.displayMode === 'twoUpContinuous' && useTwoUp
                ? Math.min(W - 48, 1280)
                : Math.min(W - 48, 720);
            const spreadGutter = 16;
            const pageW = useTwoUp ? Math.max(180, Math.floor((cardMaxW - spreadGutter) / 2)) : Math.max(220, cardMaxW);
            const pageH = Math.round(pageW * 1.5);
            const innerPad = Math.max(16, Math.min(36, Math.round(cfg.hPadding * 0.8)));
            const colW = Math.max(120, pageW - innerPad * 2);
            const colH = Math.max(180, pageH - 48);

            // Apply continuous CSS layout on body (keeps document scrollable via window.scrollY and respects narrow fallback).
            const layoutStyle = ensureStyleElement('previewpp-layout-style');
            if (useTwoUp) {
                layoutStyle.textContent = `
                    body {
                        height: auto !important;
                        max-height: none !important;
                        max-width: ${cardMaxW}px !important;
                        margin: 24px auto !important;
                        padding: 24px ${innerPad}px !important;
                        column-count: 2 !important;
                        column-width: auto !important;
                        column-gap: ${spreadGutter + innerPad}px !important;
                        background: var(--pp-surface) !important;
                        border: 1px solid var(--pp-border) !important;
                        border-radius: 8px !important;
                        box-shadow: var(--pp-shadow) !important;
                        font-size: ${cfg.computedFontPx}px !important;
                        overflow-y: visible !important;
                    }
                `;
            } else {
                layoutStyle.textContent = `
                    body {
                        height: auto !important;
                        max-height: none !important;
                        max-width: ${pageW}px !important;
                        margin: 24px auto !important;
                        padding: 28px ${innerPad}px !important;
                        column-count: auto !important;
                        column-width: auto !important;
                        background: var(--pp-surface) !important;
                        border: 1px solid var(--pp-border) !important;
                        border-radius: 8px !important;
                        box-shadow: var(--pp-shadow) !important;
                        font-size: ${cfg.computedFontPx}px !important;
                        overflow-y: visible !important;
                    }
                `;
            }

            state.cardWidth = pageW;
            state.cardHeight = pageH;
            state.cardContentWidth = colW;
            state.cardContentHeight = colH;
            fitMediaAndTables(useTwoUp ? colW : Math.max(200, pageW - innerPad * 2), 0);

            const contentHeight = Math.max(pageH, document.body.scrollHeight);
            const approxPages = Math.max(1, Math.ceil(contentHeight / Math.max(200, pageH)));
            state.totalPages = approxPages;
            state.totalSpreads = useTwoUp ? Math.max(1, Math.ceil(approxPages / 2)) : approxPages;

            if (cfg.targetCFI) {
                const resolved = resolveCFIToRange(cfg.targetCFI);
                if (resolved?.range) {
                    const rect = resolved.range.getBoundingClientRect();
                    window.scrollTo(0, Math.max(0, Math.round(window.scrollY + rect.top - 24)));
                }
            } else if (cfg.landAtEnd) {
                const maxScroll = Math.max(0, document.documentElement.scrollHeight - H);
                window.scrollTo(0, maxScroll);
            }
            updateContinuousPageFromScroll();
            reportPageState(true);
        }

        function applyFixedLayout(cfg) {
            teardownVirtualContinuous();
            removeCoverSpacer();
            updateSpineShadow(false);

            const zoom = Math.min(3.0, Math.max(0.5, cfg.zoomScale || 1.0));
            document.documentElement.style.setProperty('height', 'auto', 'important');
            document.documentElement.style.setProperty('overflow-x', 'auto', 'important');
            document.documentElement.style.setProperty('overflow-y', 'auto', 'important');

            const layoutStyle = ensureStyleElement('previewpp-layout-style');
            layoutStyle.textContent = `
                body {
                    margin: 24px auto !important;
                    zoom: ${zoom};
                    background-color: var(--pp-bg) !important;
                }
            `;
            state.effectiveMode = cfg.displayMode;
            state.totalPages = 1;
            state.totalSpreads = 1;
            state.currentPage = 0;
            state.currentSpread = 0;
            reportPageState(true);
        }

        function updateContinuousPageFromScroll() {
            const scroller = document.scrollingElement || document.documentElement;
            const maxY = Math.max(1, scroller.scrollHeight - window.innerHeight);
            const ratio = Math.min(1, Math.max(0, window.scrollY / maxY));
            const approx = Math.min(state.totalPages - 1, Math.max(0, Math.round(ratio * Math.max(0, state.totalPages - 1))));
            state.currentPage = approx;
            state.currentSpread = isTwoUpMode(state.effectiveMode) ? Math.floor(approx / 2) : approx;
        }

        function cancelFlipAnimation(snapToTarget) {
            if (!state.flipAnim) return;
            cancelAnimationFrame(state.flipAnim.raf);
            if (snapToTarget) {
                window.scrollTo(state.flipAnim.targetX, 0);
            }
            state.flipAnim = null;
        }

        function animateHorizontalTo(targetX, durationMs) {
            cancelFlipAnimation(true);
            const reduce = state.cfg?.reduceMotion === true || durationMs <= 0;
            if (reduce) {
                window.scrollTo(targetX, 0);
                return;
            }
            const startX = window.scrollX;
            const delta = targetX - startX;
            if (Math.abs(delta) < 1) {
                window.scrollTo(targetX, 0);
                return;
            }
            const start = performance.now();
            const step = (now) => {
                const t = Math.min(1, (now - start) / durationMs);
                const eased = 1 - Math.pow(1 - t, 3);
                window.scrollTo(Math.round(startX + delta * eased), 0);
                if (t < 1 && state.flipAnim) {
                    state.flipAnim.raf = requestAnimationFrame(step);
                } else {
                    window.scrollTo(targetX, 0);
                    state.flipAnim = null;
                }
            };
            state.flipAnim = { targetX, raf: requestAnimationFrame(step) };
        }

        function jumpToPage(pageIdx, animate) {
            const clamped = Math.max(0, Math.min(state.totalPages - 1, pageIdx));
            state.currentPage = clamped;
            state.currentSpread = clamped;
            const targetX = clamped * state.colStride;
            animateHorizontalTo(targetX, animate ? 150 : 0);
            reportPageState(true);
        }

        function jumpToSpread(spreadIdx, animate) {
            const clampedSpread = Math.max(0, Math.min(state.totalSpreads - 1, spreadIdx));
            state.currentSpread = clampedSpread;
            state.currentPage = clampedSpread * 2;
            const targetX = state.currentPage * state.colStride;
            animateHorizontalTo(targetX, animate ? 150 : 0);
            reportPageState(true);
        }

        function stepPaginated(delta) {
            const useTwoUp = state.effectiveMode === 'twoUp';
            const idx = useTwoUp ? state.currentSpread : state.currentPage;
            const maxIdx = (useTwoUp ? state.totalSpreads : state.totalPages) - 1;
            const next = idx + delta;
            if (next >= 0 && next <= maxIdx) {
                if (useTwoUp) jumpToSpread(next, true);
                else jumpToPage(next, true);
                return;
            }
            const cfg = state.cfg;
            if (!cfg) return;
            if (delta > 0 && cfg.chapterIndex + 1 < cfg.chapterCount) {
                postBridge({ type: 'chapterStep', delta: 1, landAtEnd: false });
            } else if (delta < 0 && cfg.chapterIndex > 0) {
                postBridge({ type: 'chapterStep', delta: -1, landAtEnd: true });
            } else {
                const now = performance.now();
                if (now - state.lastBoundaryBeepAt > 200) {
                    state.lastBoundaryBeepAt = now;
                    postBridge({ type: 'boundaryBeep' });
                }
            }
        }

        function cancelScrollAnimation() {
            if (state.scrollAnim) {
                cancelAnimationFrame(state.scrollAnim);
                state.scrollAnim = null;
            }
            state.scrollTargetY = null;
        }

        function stepContinuousScroll(deltaY, durationMs) {
            const scroller = document.scrollingElement || document.documentElement;
            const maxScroll = Math.max(0, scroller.scrollHeight - window.innerHeight);
            const current = state.scrollTargetY ?? window.scrollY;
            const target = Math.max(0, Math.min(maxScroll, current + deltaY));

            if (deltaY < 0 && window.scrollY <= 0.5 && (state.cfg?.chapterIndex ?? 0) === 0) {
                const now = performance.now();
                if (now - state.lastBoundaryBeepAt > 200) {
                    state.lastBoundaryBeepAt = now;
                    postBridge({ type: 'boundaryBeep' });
                }
                return;
            }
            if (deltaY > 0 && window.scrollY >= maxScroll - 0.5 && (state.cfg?.chapterIndex ?? 0) + 1 >= (state.cfg?.chapterCount ?? 1)) {
                const now = performance.now();
                if (now - state.lastBoundaryBeepAt > 200) {
                    state.lastBoundaryBeepAt = now;
                    postBridge({ type: 'boundaryBeep' });
                }
                return;
            }

            const reduce = state.cfg?.reduceMotion === true || durationMs <= 0;
            if (reduce) {
                cancelScrollAnimation();
                window.scrollTo(0, target);
                updateContinuousPageFromScroll();
                reportPageState(false);
                return;
            }

            // Latest target wins: do not queue animations.
            state.scrollTargetY = target;
            if (state.scrollAnim) cancelAnimationFrame(state.scrollAnim);
            const startY = window.scrollY;
            const diff = target - startY;
            if (Math.abs(diff) < 1) {
                window.scrollTo(0, target);
                state.scrollTargetY = null;
                return;
            }
            const start = performance.now();
            const tick = (now) => {
                const t = Math.min(1, (now - start) / durationMs);
                const eased = 1 - Math.pow(1 - t, 2);
                window.scrollTo(0, Math.round(startY + diff * eased));
                if (t < 1 && state.scrollTargetY === target) {
                    state.scrollAnim = requestAnimationFrame(tick);
                } else {
                    window.scrollTo(0, target);
                    state.scrollAnim = null;
                    state.scrollTargetY = null;
                    updateContinuousPageFromScroll();
                    reportPageState(false);
                }
            };
            state.scrollAnim = requestAnimationFrame(tick);
        }

        function reportPageState(includeCFI) {
            const cfi = includeCFI ? captureCFI() : null;
            state.lastReportedPage = state.currentPage;
            state.lastReportedTotal = state.totalPages;
            postBridge({
                type: 'pageState',
                pageInChapter: state.currentPage + 1,
                pagesInChapter: state.totalPages,
                isTwoUp: isTwoUpMode(state.effectiveMode),
                cfi: cfi || ''
            });
        }

        window.__ppApplyConfig = function(cfg) {
            const preservedCFI = cfg.targetCFI || (state.cfg ? captureCFI() : null);
            cfg.targetCFI = preservedCFI;
            state.cfg = cfg;
            state.isVerticalWriting = detectVerticalWriting();

            document.documentElement.dataset.epubLayout = cfg.displayMode;
            const themeStyle = ensureStyleElement('previewpp-epub-style');
            if (themeStyle) themeStyle.textContent = cfg.themeCSS || '';

            if (cfg.isFixedLayout) {
                applyFixedLayout(cfg);
            } else if (isPaginatedMode(cfg.displayMode)) {
                applyPaginatedLayout(cfg);
            } else {
                applyContinuousLayout(cfg);
            }
        };

        window.__ppScrollToPageInChapter = function(pageIndexZeroBased) {
            if (isPaginatedMode(state.effectiveMode)) {
                if (state.effectiveMode === 'twoUp') jumpToSpread(Math.floor(pageIndexZeroBased / 2), false);
                else jumpToPage(pageIndexZeroBased, false);
            } else {
                const scroller = document.scrollingElement || document.documentElement;
                const maxY = Math.max(0, scroller.scrollHeight - window.innerHeight);
                const ratio = state.totalPages > 1 ? pageIndexZeroBased / (state.totalPages - 1) : 0;
                window.scrollTo(0, Math.round(ratio * maxY));
                updateContinuousPageFromScroll();
                reportPageState(true);
            }
        };

        window.__ppMeasureChapterPages = function() {
            return Math.max(1, state.totalPages);
        };

        // Keyboard handler using single constant KEY_MAP.
        window.addEventListener('keydown', (event) => {
            if (event.defaultPrevented || event.isComposing || event.ctrlKey) return;
            const target = event.target;
            if (target instanceof Element &&
                target.closest('input, textarea, select, button, [contenteditable]:not([contenteditable="false"])')) return;

            const cfg = state.cfg;
            const dir = cfg?.isRTL ? 'rtl' : 'ltr';
            const group = KEY_MAP[dir];

            // Space / Shift+Space / PageUp / PageDown in paginated modes.
            if (isPaginatedMode(state.effectiveMode)) {
                if (event.key === ' ' && !event.metaKey && !event.altKey) {
                    event.preventDefault();
                    stepPaginated(event.shiftKey ? -1 : 1);
                    return;
                }
                if ((event.key === 'PageDown' || event.key === 'PageUp') && !event.metaKey && !event.altKey && !event.shiftKey) {
                    event.preventDefault();
                    stepPaginated(event.key === 'PageDown' ? 1 : -1);
                    return;
                }
            }

            // Shift+Arrow is reserved for selection extend; do not hijack.
            if (event.shiftKey) return;

            const isForward = group.forward.includes(event.key);
            const isBackward = group.backward.includes(event.key);
            if (!isForward && !isBackward) return;
            if (state.isVerticalWriting) return;

            const direction = isForward ? 1 : -1;

            // Cmd + Arrow: chapter start / end
            if (event.metaKey && !event.altKey) {
                event.preventDefault();
                if (isPaginatedMode(state.effectiveMode)) {
                    const lastIdx = state.effectiveMode === 'twoUp' ? state.totalSpreads - 1 : state.totalPages - 1;
                    if (state.effectiveMode === 'twoUp') jumpToSpread(direction > 0 ? lastIdx : 0, true);
                    else jumpToPage(direction > 0 ? lastIdx : 0, true);
                } else {
                    const scroller = document.scrollingElement || document.documentElement;
                    const maxScroll = Math.max(0, scroller.scrollHeight - window.innerHeight);
                    window.scrollTo(0, direction > 0 ? maxScroll : 0);
                    updateContinuousPageFromScroll();
                    reportPageState(true);
                }
                return;
            }

            if (event.metaKey) return;

            event.preventDefault();

            if (isPaginatedMode(state.effectiveMode)) {
                const now = performance.now();
                if (event.repeat && (now - state.lastFlipAt) < 166) return;
                state.lastFlipAt = now;
                stepPaginated(direction);
                return;
            }

            // Continuous modes: option = full viewport, plain = 15% viewport height with 100ms smooth step.
            const stepPx = event.altKey
                ? Math.max(100, window.innerHeight - 24)
                : Math.max(24, Math.round(window.innerHeight * 0.15));
            stepContinuousScroll(direction * stepPx, 100);
        }, { capture: true });

        // Stop continuous smooth scroll immediately on arrow key release.
        window.addEventListener('keyup', (event) => {
            if (['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(event.key)) {
                cancelScrollAnimation();
                updateContinuousPageFromScroll();
                reportPageState(false);
            }
        }, { capture: true });

        // Single-page edge click zones (left 15% / right 15%) and link cursor hints.
        window.addEventListener('mousemove', (event) => {
            if (state.effectiveMode !== 'singlePage') {
                if (document.documentElement.style.cursor) document.documentElement.style.cursor = '';
                return;
            }
            const t = event.target;
            if (t instanceof Element && t.closest('a, button, input, select')) {
                document.documentElement.style.cursor = '';
                return;
            }
            const w = window.innerWidth;
            if (event.clientX <= w * 0.15) {
                document.documentElement.style.cursor = state.cfg?.isRTL ? 'e-resize' : 'w-resize';
            } else if (event.clientX >= w * 0.85) {
                document.documentElement.style.cursor = state.cfg?.isRTL ? 'w-resize' : 'e-resize';
            } else {
                document.documentElement.style.cursor = '';
            }
        }, { passive: true });

        window.addEventListener('click', (event) => {
            if (state.effectiveMode !== 'singlePage') return;
            const sel = window.getSelection();
            if (sel && !sel.isCollapsed) return;
            const t = event.target;
            if (t instanceof Element && t.closest('a, button, input, select, summary')) return;
            const w = window.innerWidth;
            const rtlSign = state.cfg?.isRTL ? -1 : 1;
            if (event.clientX <= w * 0.15) {
                stepPaginated(-1 * rtlSign);
            } else if (event.clientX >= w * 0.85) {
                stepPaginated(1 * rtlSign);
            }
        });

        // Trackpad horizontal swipe flips one page/spread per gesture in paginated modes.
        window.addEventListener('wheel', (event) => {
            if (!isPaginatedMode(state.effectiveMode)) return;
            if (Math.abs(event.deltaX) <= Math.abs(event.deltaY) || Math.abs(event.deltaX) < 12) return;
            event.preventDefault();
            const now = performance.now();
            if (now < state.wheelLockedUntil) return;
            state.wheelLockedUntil = now + 260;
            const rtlSign = state.cfg?.isRTL ? -1 : 1;
            stepPaginated((event.deltaX > 0 ? 1 : -1) * rtlSign);
        }, { passive: false });

        // Continuous scroll position tracking + 150ms debounced resize re-pagination.
        let scrollReportTimer = null;
        window.addEventListener('scroll', () => {
            if (isPaginatedMode(state.effectiveMode)) return;
            updateContinuousPageFromScroll();
            if (!scrollReportTimer) {
                scrollReportTimer = setTimeout(() => {
                    scrollReportTimer = null;
                    reportPageState(true);
                }, 120);
            }
        }, { passive: true });

        window.addEventListener('resize', () => {
            if (!state.cfg) return;
            clearTimeout(state.resizeTimer);
            state.resizeTimer = setTimeout(() => {
                if (state.cfg) window.__ppApplyConfig(state.cfg);
            }, 150);
        });
    })();
    """#
}
