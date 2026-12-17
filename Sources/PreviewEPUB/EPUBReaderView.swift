import AppKit
import Observation
import PreviewCore
import SwiftUI
import WebKit

/// Native WebKit-based EPUB reader with 4 display modes, KEY_MAP navigation, CFI position preservation,
/// live chapter page estimation, Go-to-Page popover, and Apple Books-inspired appearance themes.
public struct EPUBReaderView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let document: EPUBDocument
    @Binding public var chapterIndex: Int
    public var displayMode: DefaultPDFDisplayMode
    public var zoomMode: TabZoomMode
    private let externalZoomScale: Binding<Double>?
    private let externalAppearance: Binding<EPUBAppearanceSettings>?
    private let isFocused: Bool
    private let initialCFI: String?
    private let onDocumentClick: (() -> Void)?
    private let revealRequest: EPUBTextRevealRequest?
    private let onPositionChanged: ((Int, String?) -> Void)?
    private let onResetAppearance: (() -> Void)?

    @State private var localZoomScale: Double = 1.0
    @State private var localAppearance: EPUBAppearanceSettings = .default
    @State private var hoverPreviewTheme: EPUBTheme?
    @State private var isAppearancePopoverPresented = false
    @State private var isGoToPagePresented = false
    @State private var goToPageInput = ""
    @State private var pendingLandAtEnd = false
    @State private var pendingTargetCFI: String?
    @State private var pendingScrollToPageInChapter: Int?
    @State private var currentPageInChapter = 1
    @State private var currentChapterPageCount = 1
    @State private var estimator = EPUBPageCountEstimator()
    @State private var hoveredScrubberChapterIndex: Int?

    public init(
        document: EPUBDocument,
        chapterIndex: Binding<Int>,
        displayMode: DefaultPDFDisplayMode = .singlePageContinuous,
        zoomScale: Binding<Double>? = nil,
        zoomMode: TabZoomMode = .fitPage,
        appearance: Binding<EPUBAppearanceSettings>? = nil,
        initialCFI: String? = nil,
        isFocused: Bool = true,
        onDocumentClick: (() -> Void)? = nil,
        revealRequest: EPUBTextRevealRequest? = nil,
        onPositionChanged: ((Int, String?) -> Void)? = nil,
        onResetAppearance: (() -> Void)? = nil
    ) {
        self.document = document
        self._chapterIndex = chapterIndex
        self.displayMode = displayMode
        self.externalZoomScale = zoomScale
        self.zoomMode = zoomMode
        self.externalAppearance = appearance
        self.initialCFI = initialCFI
        self.isFocused = isFocused
        self.onDocumentClick = onDocumentClick
        self.revealRequest = revealRequest
        self.onPositionChanged = onPositionChanged
        self.onResetAppearance = onResetAppearance
        self._pendingTargetCFI = State(initialValue: initialCFI)
    }

    private var appearanceBinding: Binding<EPUBAppearanceSettings> {
        externalAppearance ?? $localAppearance
    }

    private var effectiveAppearance: EPUBAppearanceSettings {
        var resolved = appearanceBinding.wrappedValue
        if let hoverPreviewTheme {
            resolved.selectTheme(hoverPreviewTheme)
        }
        return resolved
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

    private var globalPageOffsetBeforeCurrentChapter: Int {
        estimator.pagesBefore(chapterIndex: safeIndex)
    }

    private var globalCurrentPage: Int {
        globalPageOffsetBeforeCurrentChapter + max(1, currentPageInChapter)
    }

    private var globalTotalPages: Int {
        max(1, estimator.totalEstimatedPages(chapterCount: document.chapters.count, currentChapterIndex: safeIndex, currentChapterPages: currentChapterPageCount))
    }

    private var isTwoUpMode: Bool {
        displayMode == .twoUp || displayMode == .twoUpContinuous
    }

    public static func formattedPageIndicator(
        globalPage: Int,
        totalPages: Int,
        isEstimate: Bool,
        isTwoUp: Bool
    ) -> String {
        let prefixTotal = isEstimate ? "~\(max(1, totalPages))" : "\(max(1, totalPages))"
        let clampedStart = min(max(1, globalPage), max(1, totalPages))
        if isTwoUp, clampedStart < totalPages {
            let rightPage = min(totalPages, clampedStart + 1)
            return "Pages \(clampedStart)–\(rightPage) of \(prefixTotal)"
        }
        return "Page \(clampedStart) of \(prefixTotal)"
    }

    public static func parseGoToPageInput(_ raw: String, totalPages: Int) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, totalPages > 0 else { return nil }
        if trimmed.hasSuffix("%") {
            let numberPart = trimmed.dropLast().trimmingCharacters(in: .whitespaces)
            guard let pct = Double(numberPart), pct.isFinite else { return nil }
            let clampedPct = min(max(pct, 0), 100) / 100.0
            let page = Int((clampedPct * Double(totalPages)).rounded())
            return min(max(1, page), totalPages)
        }
        guard let page = Int(trimmed) else { return nil }
        return min(max(1, page), totalPages)
    }

    public var body: some View {
        VStack(spacing: 0) {
            readerToolbar

            Divider().opacity(0.45)

            if let chapter = currentChapter {
                EPUBWebView(
                    chapterURL: chapter.fileURL,
                    rootDirectoryURL: document.rootDirectoryURL,
                    fontScalePercent: fontScalePercent,
                    appearance: effectiveAppearance,
                    displayMode: displayMode,
                    zoomMode: zoomMode,
                    isSystemDark: colorScheme == .dark,
                    isHighContrast: contrast == .increased,
                    reduceMotion: reduceMotion,
                    isRTL: document.progressionDirection == .rtl,
                    isFixedLayout: document.isFixedLayout || chapter.properties.contains("rendition:layout-pre-paginated"),
                    renditionSpread: document.renditionSpread,
                    chapterIndex: safeIndex,
                    chapterCount: document.chapters.count,
                    landAtEnd: pendingLandAtEnd,
                    targetCFI: pendingTargetCFI,
                    scrollToPageInChapter: pendingScrollToPageInChapter,
                    isFocused: isFocused,
                    onDocumentClick: onDocumentClick,
                    revealRequest: revealRequest,
                    onPageState: { pageInChapter, pagesInChapter, cfi in
                        pendingLandAtEnd = false
                        pendingTargetCFI = nil
                        pendingScrollToPageInChapter = nil
                        currentPageInChapter = pageInChapter
                        currentChapterPageCount = max(1, pagesInChapter)
                        estimator.recordMeasuredPages(chapterIndex: safeIndex, pages: currentChapterPageCount, totalChapters: document.chapters.count)
                        onPositionChanged?(safeIndex, cfi)
                    },
                    onChapterStep: { delta, landAtEnd in
                        let next = safeIndex + delta
                        guard document.chapters.indices.contains(next) else { return }
                        pendingTargetCFI = nil
                        pendingLandAtEnd = landAtEnd
                        chapterIndex = next
                        onPositionChanged?(next, nil)
                    }
                )
                .task(id: estimationTaskKey) {
                    estimator.scheduleBackgroundEstimation(
                        chapters: document.chapters,
                        currentChapterIndex: safeIndex,
                        renderConfig: makeRenderConfiguration(chapterIndex: safeIndex)
                    )
                }
            } else {
                ContentUnavailableView("Empty EPUB", systemImage: "book.closed")
            }

            if document.chapters.count > 1 {
                Divider().opacity(0.35)
                chapterScrubberBar
            }
        }
    }

    private var estimationTaskKey: String {
        let app = effectiveAppearance
        return "\(document.sourceURL.path):\(displayMode.rawValue):\(fontScalePercent):\(app.theme.rawValue):\(app.fontFamily.rawValue):\(Int(app.fontSizePoints)):\(app.marginPreset.rawValue):\(app.showCoverAlone)"
    }

    private func makeRenderConfiguration(chapterIndex idx: Int) -> EPUBPaginationScript.RenderConfiguration {
        let ch = document.chapters.indices.contains(idx) ? document.chapters[idx] : nil
        return EPUBPaginationScript.RenderConfiguration(
            fontScalePercent: fontScalePercent,
            appearance: effectiveAppearance,
            displayMode: displayMode,
            zoomMode: zoomMode,
            isSystemDark: colorScheme == .dark,
            isHighContrast: contrast == .increased,
            reduceMotion: reduceMotion,
            isRTL: document.progressionDirection == .rtl,
            isFixedLayout: document.isFixedLayout || (ch?.properties.contains("rendition:layout-pre-paginated") ?? false),
            renditionSpread: document.renditionSpread,
            chapterIndex: idx,
            chapterCount: document.chapters.count,
            landAtEnd: false,
            targetCFI: nil
        )
    }

    private var readerToolbar: some View {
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
                Picker("Chapter", selection: Binding(
                    get: { chapterIndex },
                    set: { next in
                        pendingLandAtEnd = false
                        pendingTargetCFI = nil
                        chapterIndex = next
                        onPositionChanged?(next, nil)
                    }
                )) {
                    ForEach(Array(document.chapters.enumerated()), id: \.element.id) { idx, ch in
                        Text("\(idx + 1). \(ch.title)").tag(idx)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 200)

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

            Button {
                goToPageInput = "\(globalCurrentPage)"
                isGoToPagePresented = true
            } label: {
                Text(Self.formattedPageIndicator(
                    globalPage: globalCurrentPage,
                    totalPages: globalTotalPages,
                    isEstimate: !estimator.isComplete,
                    isTwoUp: isTwoUpMode
                ))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Go to Page or %")
            .popover(isPresented: $isGoToPagePresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Go to Page or %")
                        .font(.caption.weight(.semibold))
                    HStack(spacing: 6) {
                        TextField("e.g. 42 or 50%", text: $goToPageInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                            .onSubmit { submitGoToPage() }
                        Button("Go") { submitGoToPage() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    Text("Estimated total: \(globalTotalPages) pages")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }

            Divider().frame(height: 16)

            Button {
                isAppearancePopoverPresented.toggle()
            } label: {
                Text("Aa")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Themes & Reading Appearance")
            .popover(isPresented: $isAppearancePopoverPresented, arrowEdge: .bottom) {
                EPUBAppearancePanelView(
                    settings: appearanceBinding,
                    hoverPreviewTheme: $hoverPreviewTheme,
                    isFixedLayout: document.isFixedLayout,
                    onReset: {
                        if let onResetAppearance {
                            onResetAppearance()
                        } else {
                            appearanceBinding.wrappedValue = .default
                        }
                    }
                )
            }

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
    }

    private var chapterScrubberBar: some View {
        HStack(spacing: 10) {
            GeometryReader { geo in
                let count = max(1, document.chapters.count)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.12))
                        .frame(height: 4)

                    let progress = CGFloat(safeIndex + 1) / CGFloat(count)
                    Capsule()
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: max(6, geo.size.width * progress), height: 4)

                    ForEach(Array(document.chapters.enumerated()), id: \.element.id) { idx, _ in
                        let tickX = count > 1
                            ? (geo.size.width * CGFloat(idx) / CGFloat(count - 1))
                            : geo.size.width * 0.5
                        Circle()
                            .fill(idx <= safeIndex ? Color.accentColor : Color.secondary.opacity(0.45))
                            .frame(width: idx == safeIndex ? 7 : 4, height: idx == safeIndex ? 7 : 4)
                            .position(x: min(max(3, tickX), max(3, geo.size.width - 3)), y: geo.size.height / 2)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let ratio = min(max(0, loc.x / max(1, geo.size.width)), 1)
                        let idx = min(count - 1, Int((ratio * CGFloat(count - 1)).rounded()))
                        hoveredScrubberChapterIndex = idx
                    case .ended:
                        hoveredScrubberChapterIndex = nil
                    }
                }
                .onTapGesture { loc in
                    let ratio = min(max(0, loc.x / max(1, geo.size.width)), 1)
                    let idx = min(count - 1, Int((ratio * CGFloat(count - 1)).rounded()))
                    pendingLandAtEnd = false
                    pendingTargetCFI = nil
                    chapterIndex = idx
                    onPositionChanged?(idx, nil)
                }
            }
            .frame(height: 16)

            if let hovered = hoveredScrubberChapterIndex,
               document.chapters.indices.contains(hovered) {
                Text(document.chapters[hovered].title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private func submitGoToPage() {
        defer { isGoToPagePresented = false }
        guard let targetGlobal = Self.parseGoToPageInput(goToPageInput, totalPages: globalTotalPages) else { return }
        let target = estimator.location(forGlobalPage: targetGlobal, chapterCount: document.chapters.count, currentChapterIndex: safeIndex, currentChapterPages: currentChapterPageCount)
        pendingTargetCFI = nil
        pendingLandAtEnd = false
        pendingScrollToPageInChapter = target.pageInChapterZeroBased
        if target.chapterIndex != safeIndex {
            chapterIndex = target.chapterIndex
            onPositionChanged?(target.chapterIndex, nil)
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
        if document.chapters.indices.contains(next) {
            pendingLandAtEnd = false
            pendingTargetCFI = nil
            chapterIndex = next
            onPositionChanged?(next, nil)
        }
    }
}

struct EPUBWebView: NSViewRepresentable {
    let chapterURL: URL
    let rootDirectoryURL: URL
    let fontScalePercent: Int
    var appearance: EPUBAppearanceSettings = .default
    var displayMode: DefaultPDFDisplayMode = .singlePageContinuous
    var zoomMode: TabZoomMode = .fitPage
    var isSystemDark = false
    var isHighContrast = false
    var reduceMotion = false
    var isRTL = false
    var isFixedLayout = false
    var renditionSpread: String? = nil
    var chapterIndex = 0
    var chapterCount = 1
    var landAtEnd = false
    var targetCFI: String? = nil
    var scrollToPageInChapter: Int? = nil
    let isFocused: Bool
    var onDocumentClick: (() -> Void)? = nil
    var revealRequest: EPUBTextRevealRequest? = nil
    var onPageState: ((Int, Int, String?) -> Void)? = nil
    var onChapterStep: ((Int, Bool) -> Void)? = nil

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
        coordinator.onPageState = onPageState
        coordinator.onChapterStep = onChapterStep
        let becameFocused = isFocused && !coordinator.isFocused
        coordinator.isFocused = isFocused
        let revealChanged = coordinator.revealRequest != revealRequest
        coordinator.revealRequest = revealRequest

        let configChanged = coordinator.fontScalePercent != fontScalePercent
            || coordinator.displayMode != displayMode
            || coordinator.zoomMode != zoomMode
            || coordinator.appearance != appearance
            || coordinator.isSystemDark != isSystemDark
            || coordinator.isHighContrast != isHighContrast
            || coordinator.reduceMotion != reduceMotion
            || coordinator.isRTL != isRTL
            || coordinator.isFixedLayout != isFixedLayout
            || coordinator.chapterIndex != chapterIndex

        coordinator.fontScalePercent = fontScalePercent
        coordinator.displayMode = displayMode
        coordinator.zoomMode = zoomMode
        coordinator.appearance = appearance
        coordinator.isSystemDark = isSystemDark
        coordinator.isHighContrast = isHighContrast
        coordinator.reduceMotion = reduceMotion
        coordinator.isRTL = isRTL
        coordinator.isFixedLayout = isFixedLayout
        coordinator.renditionSpread = renditionSpread
        coordinator.chapterIndex = chapterIndex
        coordinator.chapterCount = chapterCount
        coordinator.landAtEnd = landAtEnd
        if let targetCFI, !targetCFI.isEmpty {
            coordinator.targetCFI = targetCFI
        }

        if coordinator.lastLoadedURL != chapterURL {
            coordinator.lastLoadedURL = chapterURL
            coordinator.chapterNavigation = webView.loadFileURL(chapterURL, allowingReadAccessTo: rootDirectoryURL)
        } else {
            if configChanged { coordinator.applyTypographyCSS(to: webView) }
            if let page = scrollToPageInChapter {
                coordinator.scrollToPageInChapter(page, in: webView)
            }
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
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: "epubBridge",
            contentWorld: Coordinator.readerWorld
        )
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let readerWorld = WKContentWorld.world(name: "PreviewPlusPlus.EPUB")

        var lastLoadedURL: URL?
        var chapterNavigation: WKNavigation?
        var revealRequest: EPUBTextRevealRequest?
        var isFocused = false
        var fontScalePercent: Int = 100
        var appearance: EPUBAppearanceSettings = .default
        var displayMode: DefaultPDFDisplayMode = .singlePageContinuous
        var zoomMode: TabZoomMode = .fitPage
        var isSystemDark = false
        var isHighContrast = false
        var reduceMotion = false
        var isRTL = false
        var isFixedLayout = false
        var renditionSpread: String?
        var chapterIndex = 0
        var chapterCount = 1
        var landAtEnd = false
        var targetCFI: String?
        var clickMonitor: DocumentClickMonitor?
        var onPageState: ((Int, Int, String?) -> Void)?
        var onChapterStep: ((Int, Bool) -> Void)?

        func configure(_ controller: WKUserContentController) {
            controller.add(self, contentWorld: Self.readerWorld, name: "epubBridge")
            controller.addUserScript(WKUserScript(
                source: EPUBPaginationScript.runtimeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: Self.readerWorld
            ))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "epubBridge",
                  let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            switch type {
            case "pageState":
                let page = body["pageInChapter"] as? Int ?? 1
                let total = body["pagesInChapter"] as? Int ?? 1
                let cfi = (body["cfi"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                onPageState?(page, total, cfi)
            case "chapterStep":
                let delta = body["delta"] as? Int ?? 0
                let end = body["landAtEnd"] as? Bool ?? false
                if delta != 0 {
                    onChapterStep?(delta, end)
                }
            case "boundaryBeep":
                NSSound.beep()
            default:
                break
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url,
               navigationAction.navigationType == .linkActivated,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyTypographyCSS(to: webView)
            targetCFI = nil
            landAtEnd = false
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
            start.node.parentElement.scrollIntoView({ block: 'center', inline: 'center' });
            return true;
            """#, arguments: ["text": revealRequest.text, "occurrence": revealRequest.occurrence],
            in: nil, in: Self.readerWorld) { _ in }
        }

        func scrollToPageInChapter(_ pageZeroBased: Int, in webView: WKWebView) {
            webView.evaluateJavaScript(
                "window.__ppScrollToPageInChapter && window.__ppScrollToPageInChapter(\(pageZeroBased));",
                in: nil,
                in: Self.readerWorld
            )
        }

        func applyTypographyCSS(to webView: WKWebView) {
            let config = EPUBPaginationScript.RenderConfiguration(
                fontScalePercent: fontScalePercent,
                appearance: appearance,
                displayMode: displayMode,
                zoomMode: zoomMode,
                isSystemDark: isSystemDark,
                isHighContrast: isHighContrast,
                reduceMotion: reduceMotion,
                isRTL: isRTL,
                isFixedLayout: isFixedLayout,
                renditionSpread: renditionSpread,
                chapterIndex: chapterIndex,
                chapterCount: chapterCount,
                landAtEnd: landAtEnd,
                targetCFI: targetCFI
            )
            webView.evaluateJavaScript(
                Self.typographyScript(config),
                in: nil,
                in: Self.readerWorld
            )
        }

        static func typographyScript(
            _ fontScalePercent: Int,
            displayMode: DefaultPDFDisplayMode = .singlePageContinuous,
            zoomMode: TabZoomMode = .fitPage,
            appearance: EPUBAppearanceSettings = .default,
            isRTL: Bool = false,
            isFixedLayout: Bool = false,
            reduceMotion: Bool = false
        ) -> String {
            let config = EPUBPaginationScript.RenderConfiguration(
                fontScalePercent: fontScalePercent,
                appearance: appearance,
                displayMode: displayMode,
                zoomMode: zoomMode,
                isSystemDark: false,
                isHighContrast: false,
                reduceMotion: reduceMotion,
                isRTL: isRTL,
                isFixedLayout: isFixedLayout,
                renditionSpread: nil,
                chapterIndex: 0,
                chapterCount: 1,
                landAtEnd: false,
                targetCFI: nil
            )
            return typographyScript(config)
        }

        static func typographyScript(_ config: EPUBPaginationScript.RenderConfiguration) -> String {
            let ensureRuntime = """
            if (!window.__ppReaderInitialized) {
                \(EPUBPaginationScript.runtimeScript)
            }
            """
            return ensureRuntime + "\n" + EPUBPaginationScript.configurationScript(config)
        }
    }
}

@MainActor
@Observable
final class EPUBPageCountEstimator {
    private(set) var measuredPages: [Int: Int] = [:]
    private(set) var estimatedPages: [Int: Int] = [:]
    private(set) var isComplete = false
    @ObservationIgnored private var estimationTask: Task<Void, Never>?

    deinit {
        estimationTask?.cancel()
    }

    func recordMeasuredPages(chapterIndex: Int, pages: Int, totalChapters: Int) {
        measuredPages[chapterIndex] = max(1, pages)
        isComplete = totalChapters > 0 && measuredPages.count >= totalChapters
    }

    func pagesBefore(chapterIndex: Int) -> Int {
        var total = 0
        for idx in 0..<chapterIndex {
            total += measuredPages[idx] ?? estimatedPages[idx] ?? 1
        }
        return total
    }

    func totalEstimatedPages(chapterCount: Int, currentChapterIndex: Int, currentChapterPages: Int) -> Int {
        guard chapterCount > 0 else { return 1 }
        var total = 0
        for idx in 0..<chapterCount {
            if idx == currentChapterIndex {
                total += max(1, currentChapterPages)
            } else {
                total += measuredPages[idx] ?? estimatedPages[idx] ?? 1
            }
        }
        return max(1, total)
    }

    func location(
        forGlobalPage globalPage: Int,
        chapterCount: Int,
        currentChapterIndex: Int,
        currentChapterPages: Int
    ) -> (chapterIndex: Int, pageInChapterZeroBased: Int) {
        var remaining = max(1, globalPage)
        for idx in 0..<chapterCount {
            let count = idx == currentChapterIndex
                ? max(1, currentChapterPages)
                : (measuredPages[idx] ?? estimatedPages[idx] ?? 1)
            if remaining <= count || idx + 1 == chapterCount {
                return (idx, max(0, remaining - 1))
            }
            remaining -= count
        }
        return (0, 0)
    }

    func scheduleBackgroundEstimation(
        chapters: [EPUBChapter],
        currentChapterIndex: Int,
        renderConfig: EPUBPaginationScript.RenderConfiguration
    ) {
        estimationTask?.cancel()
        measuredPages.removeAll()
        estimatedPages.removeAll()
        isComplete = chapters.count <= 1

        // Seed instant lightweight estimates by file size relative to typical ~3 KB per page.
        for (idx, chapter) in chapters.enumerated() where idx != currentChapterIndex {
            let bytes = (try? FileManager.default.attributesOfItem(atPath: chapter.fileURL.path)[.size] as? Int) ?? 3072
            estimatedPages[idx] = max(1, Int((Double(bytes) / 3072.0).rounded(.up)))
        }

        guard chapters.count > 1 else {
            measuredPages[0] = 1
            isComplete = true
            return
        }

        estimationTask = Task { @MainActor [weak self] in
            // Delay slightly so active chapter render finishes uncontended.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }

            for (idx, chapter) in chapters.enumerated() {
                if Task.isCancelled { return }
                if self.measuredPages[idx] != nil { continue }
                let bytes = (try? FileManager.default.attributesOfItem(atPath: chapter.fileURL.path)[.size] as? Int) ?? 3072
                self.estimatedPages[idx] = max(1, Int((Double(bytes) / Double(max(1200, Int(2800 / max(0.5, Double(renderConfig.fontScalePercent) / 100.0))))).rounded(.up)))
                await Task.yield()
            }
            self.isComplete = !chapters.isEmpty && (self.measuredPages.count >= chapters.count)
        }
    }
}
