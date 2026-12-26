import AppKit
import PreviewCore
import SwiftUI
import WebKit

/// `WKWebView` subclass for unified split scrolling: passes vertical scroll-wheel gestures directly
/// to the enclosing `NSScrollView` so Edit + Preview share a single native macOS scrollbar, while
/// letting horizontal gestures scroll wide `<pre>` code blocks and tables inside the preview.
final class NonScrollingMarkdownWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX), let scrollView = enclosingScrollView {
            scrollView.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}

/// Flipped document view inside a single `NSScrollView` hosting one persistent Markdown editor
/// across both Edit and Split modes. In Split mode it displays the non-scrolling WebKit preview
/// on the right separated by a crisp 1 pt divider.
final class MarkdownSplitContentView: NSView {
    let textView: MarkdownNSTextView
    private(set) var webView: NonScrollingMarkdownWebView?
    private(set) var showsPreview: Bool
    private(set) var measuredPreviewHeight: CGFloat = 0
    private var isUpdatingLayout = false

    override var isFlipped: Bool { true }

    init(textView: MarkdownNSTextView, showsPreview: Bool = false) {
        self.textView = textView
        self.showsPreview = showsPreview
        super.init(frame: .zero)
        wantsLayer = true
        textView.autoresizingMask = []
        textView.isVerticallyResizable = false
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func attachWebView(_ webView: NonScrollingMarkdownWebView) {
        guard self.webView !== webView else { return }
        self.webView?.removeFromSuperview()
        webView.autoresizingMask = []
        webView.isHidden = !showsPreview
        self.webView = webView
        addSubview(webView)
        updateLayout()
    }

    func setShowsPreview(_ visible: Bool) {
        guard showsPreview != visible else { return }
        showsPreview = visible
        webView?.isHidden = !visible
        updateLayout()
    }

    func updatePreviewHeight(_ height: CGFloat) {
        let clamped = max(0, ceil(height))
        guard abs(clamped - measuredPreviewHeight) > 0.5 else { return }
        measuredPreviewHeight = clamped
        needsMapping = true
        if showsPreview {
            updateLayout()
        }
    }

    var contentWidth: MarkdownContentWidth = .readable
    var readableWidth: CGFloat = 700
    var ratio: CGFloat = 0.5
    var onRatioChange: ((CGFloat) -> Void)?
    var onColumnChange: (() -> Void)?
    var onResizeEnd: (() -> Void)?
    private var resizeTask: Task<Void, Never>?
    private var editorHeight: CGFloat = 0
    private var lastViewportHeight: CGFloat = 0
    private var dividerX: CGFloat = 0
    private var dragging = false
    private let dragIndicator = NSBox()
    private(set) var measurementCount = 0
    var resizing: Bool { resizeTask != nil }
    var splitVisible: Bool { showsPreview && dividerX > 0 }

    private var lastResize = TimeInterval.zero
    private var isMounting = false
    func viewportChanged() {
        guard let viewport = enclosingScrollView?.contentView.bounds else { return }
        resizeTask?.cancel()
        resizeTask = nil
        // SwiftUI mounts a view at zero size before giving it its real frame. Wrapping a finished
        // note to that width, and back, would style and lay it out twice more.
        if viewport.width < 1, editorHeight > 0 {
            isMounting = true
            return
        }
        if isMounting {
            isMounting = false
            updateLayout()
            onResizeEnd?()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let single = now - lastResize > 0.18 && !inLiveResize && !dragging && !splitVisible
        lastResize = now
        if editorHeight == 0 || (single && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            updateLayout()
            onResizeEnd?()
            return
        }
        // Move an already laid-out column. Keep wrapping and WebKit geometry frozen
        // through a burst of clip-view notifications, including live window resize.
        if !splitVisible && contentWidth == .readable {
            textView.setFrameOrigin(NSPoint(x: max(0, floor((viewport.width - textView.frame.width) / 2)), y: 0))
        }
        resizeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            self?.resizeTask = nil
            self?.updateLayout()
            self?.onResizeEnd?()
        }
    }

    func prepareToPark() {
        resizeTask?.cancel()
        resizeTask = nil
        dragging = false
        dragIndicator.removeFromSuperview()
    }

    private var positions: [[Double]] = []
    private var anchors: [CGPoint] = []
    private var needsMapping = true
    private var mappedText: String?
    private var lineStarts: [Int] = []

    // Plain typing can bypass the parser. Updating the scroll map must not
    // force a new syntax tree just to recover the start of each source line.
    private func sourceLines() -> [Int] {
        let source = textView.string
        if mappedText?.utf8.elementsEqual(source.utf8) == true { return lineStarts }
        mappedText = source
        let ns = source as NSString
        lineStarts = [0]
        var offset = 0
        while offset < ns.length {
            var end = 0
            var contentsEnd = 0
            ns.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            if contentsEnd < end { lineStarts.append(end) }
            offset = end
        }
        return lineStarts
    }

    func setPositions(_ points: [[Double]]) {
        positions = points
        needsMapping = true
        syncPreview()
    }

    func reveal(line: Int) {
        let lines = sourceLines()
        guard line > 0, line <= lines.count else { return }
        let range = NSRange(location: lines[line - 1], length: 0)
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    // Both wheels drive one clip view. Translate the reading pane between corresponding
    // source blocks so unequal heading, table and math heights do not accumulate drift.
    func syncPreview() {
        guard splitVisible, !resizing, let webView, let clip = enclosingScrollView?.contentView,
              let layout = textView.layoutManager, !positions.isEmpty else { return }
        let limit = max(0, bounds.height - clip.bounds.height)
        let webLimit = max(0, measuredPreviewHeight - clip.bounds.height)
        if needsMapping {
            let lines = sourceLines()
            let length = textView.textStorage?.length ?? 0
            anchors = [.zero]
            for pair in positions where pair.count == 2 && pair[0] >= 1 && pair[0] <= Double(lines.count) {
                let index = lines[Int(pair[0]) - 1]
                guard index < length else { continue }
                let glyph = layout.glyphIndexForCharacter(at: index)
                guard glyph < layout.numberOfGlyphs else { continue }
                let x = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textView.textContainerOrigin.y
                let y = CGFloat(pair[1])
                if x < limit, y < webLimit, let last = anchors.last, x > last.x, y > last.y {
                    anchors.append(CGPoint(x: x, y: y))
                }
            }
            anchors.append(CGPoint(x: limit, y: webLimit))
            needsMapping = false
        }
        let top = min(limit, max(0, clip.bounds.minY))
        let i = anchors.firstIndex { $0.x >= top } ?? anchors.count - 1
        let a = anchors[max(0, i - 1)], b = anchors[i]
        let target = a.y + (top - a.x) * (b.y - a.y) / max(1, b.x - a.x)
        let origin = round(top - target)
        if webView.frame.minY != origin { webView.setFrameOrigin(NSPoint(x: webView.frame.minX, y: origin)) }
    }

    func invalidateHeight() {
        editorHeight = 0
        updateLayout()
    }

    func updateLayout() {
        guard !isUpdatingLayout, !resizing, !isMounting, let scrollView = enclosingScrollView else { return }
        isUpdatingLayout = true
        defer { isUpdatingLayout = false }
        let clip = scrollView.contentView
        let viewport = clip.bounds
        let total = max(200, viewport.width)
        let split = showsPreview && total >= 700
        dividerX = split ? min(total - 301, max(300, floor((total - 1) * ratio))) : 0
        let left = split ? dividerX : total
        let width = contentWidth == .readable ? min(left, readableWidth + textView.textContainerInset.width * 2) : left
        let x = floor((left - width) / 2)
        let changed = abs(textView.frame.width - width) > 0.5
        let anchor = changed && viewport.minY > 0 ? textView.scrollPosition : nil
        if changed {
            textView.setFrameSize(NSSize(width: width, height: max(viewport.height, textView.frame.height)))
            textView.textContainer?.containerSize = NSSize(width: max(1, width - textView.textContainerInset.width * 2), height: .greatestFiniteMagnitude)
            onColumnChange?()
        }
        let needsHeight = editorHeight == 0
        if changed || needsHeight, let layout = textView.layoutManager, let container = textView.textContainer {
            measurementCount += 1
            layout.ensureLayout(for: container)
            editorHeight = ceil(layout.usedRect(for: container).height + textView.textContainerInset.height * 2 + 24)
        }
        // A short note fills the area below the floating pills, so it has nothing to scroll.
        let height = max(viewport.height - scrollView.contentInsets.top, editorHeight, split ? measuredPreviewHeight : 0)
        let size = NSSize(width: total, height: height)
        if frame.size != size { setFrameSize(size) }
        let column = NSRect(x: x, y: 0, width: width, height: height)
        if textView.frame != column { textView.frame = column }
        webView?.isHidden = !split
        if split, let webView {
            let right = NSRect(x: left + 1, y: 0, width: total-left-1, height: height)
            if webView.frame != right { webView.frame = right }
        }
        if let anchor {
            textView.scroll(to: anchor)
        } else if changed, viewport.minY <= 0, clip.bounds.minY > viewport.minY {
            // NSTextView scrolls to its caret when its width changes; a note at the top stays there.
            clip.scroll(to: scrollView.topOrigin)
            scrollView.reflectScrolledClipView(clip)
        }
        if changed || needsHeight || lastViewportHeight != viewport.height { needsMapping = true }
        lastViewportHeight = viewport.height
        syncPreview()
        if changed { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if splitVisible && abs(local.x - dividerX) <= 4 && bounds.contains(local) { return self }
        return super.hitTest(point)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if splitVisible { addCursorRect(NSRect(x: dividerX - 4, y: 0, width: 9, height: bounds.height), cursor: .resizeLeftRight) }
    }

    override func mouseDown(with event: NSEvent) {
        dragging = splitVisible && abs(convert(event.locationInWindow, from: nil).x - dividerX) <= 4
        if !dragging { window?.makeFirstResponder(textView) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, bounds.width >= 700 else { return }
        ratio = max(300, min(bounds.width - 301, convert(event.locationInWindow, from: nil).x)) / (bounds.width - 1)
        if dragIndicator.superview == nil {
            dragIndicator.boxType = .custom
            dragIndicator.borderWidth = 0
            dragIndicator.fillColor = .controlAccentColor
            addSubview(dragIndicator)
        }
        dragIndicator.frame = CGRect(x: floor((bounds.width - 1) * ratio), y: visibleRect.minY,
                                     width: 2, height: visibleRect.height)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        resizeTask?.cancel()
        resizeTask = nil
        dragIndicator.removeFromSuperview()
        updateLayout()
        onResizeEnd?()
        onRatioChange?(ratio)
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        MarkdownStyle.background.setFill()
        dirtyRect.fill()
        guard splitVisible else { return }
        let dividerRect = NSRect(x: dividerX, y: dirtyRect.minY, width: 1, height: dirtyRect.height)
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        dividerRect.fill()
    }
}

/// Persistent host view for both Edit and Split modes. Keeps one `NSScrollView` + `MarkdownNSTextView`
/// alive across mode switches so caret, selection, scroll offset, text, and undo history never reset.
/// The right-pane `WKWebView` is allocated lazily on first entry into Split mode.
struct MarkdownSplitEditorView: NSViewRepresentable {
    let editor: MarkdownEditorView
    let preview: MarkdownWebPreviewView
    let showsPreview: Bool
    @Environment(\.documentTopInset) private var topInset
    @Environment(\.vimCursorColor) private var vimCursorColor

    var fileKey: String?

    private func configure(_ view: MarkdownSplitContentView) {
        view.textView.vimCursorColor = vimCursorColor ?? .controlAccentColor
        view.contentWidth = preview.contentWidth
        view.readableWidth = editor.style.readableWidth
        guard let fileKey else { return }
        let key = "markdown.split." + fileKey
        let stored = UserDefaults.standard.double(forKey: key)
        if stored > 0 && stored < 1 { view.ratio = stored }
        view.onRatioChange = { UserDefaults.standard.set(Double($0), forKey: key) }
    }

    func makeCoordinator() -> Coordinator {
        if let parked = editor.controller?.takeParkedEditor() {
            parked.coordinator.resumed = parked.scrollView
            return parked.coordinator
        }
        return Coordinator(
            editorCoordinator: editor.makeCoordinator(),
            previewCoordinator: preview.makeCoordinator()
        )
    }

    /// The viewport of the last editor on screen. Starting a new one at that size lets the first
    /// styling pass wrap at the real column width instead of being thrown away.
    private static var lastViewport = NSSize.zero

    private func resume(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let content = scrollView.documentView as? MarkdownSplitContentView else { return }
        let view = content.textView
        scrollView.isHidden = false
        view.isHidden = false
        configure(content)
        scrollView.setDocumentTopInset(topInset)
        coordinator.editorCoordinator.clickMonitor = DocumentClickMonitor(view: view, onClick: editor.onDocumentClick)
        editor.controller?.resumeEditor(view)
        view.delegate = coordinator.editorCoordinator
        editor.applyUpdates(to: view, coordinator: coordinator.editorCoordinator)
        if !coordinator.editorCoordinator.isStyled {
            coordinator.editorCoordinator.applyHighlighting(to: view, cursor: view.selectedRange().location)
        }
        coordinator.observeViewportResize(in: scrollView)
        coordinator.editorCoordinator.observeScrollView(scrollView)
        coordinator.editorCoordinator.observeUndoManager(view.isolatedUndoManager)
        DispatchQueue.main.async { [weak editorCoordinator = coordinator.editorCoordinator] in
            editorCoordinator?.layoutVisibleImageCards()
        }
        editor.controller?.editorDidMount()
    }

    func makeNSView(context: Context) -> NSScrollView {
        if let scrollView = context.coordinator.resumed {
            context.coordinator.resumed = nil
            resume(scrollView, coordinator: context.coordinator)
            return scrollView
        }
        let configuredEditor = editor
        let scrollView = NSScrollView(frame: NSRect(origin: .zero, size: Self.lastViewport))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = MarkdownStyle.background
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true

        let textView = configuredEditor.makeConfiguredTextView(coordinator: context.coordinator.editorCoordinator)
        context.coordinator.editorCoordinator.textView = textView
        context.coordinator.editorCoordinator.clickMonitor = DocumentClickMonitor(view: textView, onClick: configuredEditor.onDocumentClick)

        let contentView = MarkdownSplitContentView(textView: textView, showsPreview: showsPreview)
        configure(contentView)
        scrollView.documentView = contentView
        scrollView.setDocumentTopInset(topInset)
        contentView.onColumnChange = { [weak coordinator = context.coordinator] in
            coordinator?.editorCoordinator.relayoutLivePreviewHeightsAndCards()
        }
        contentView.onResizeEnd = { [weak coordinator = context.coordinator] in
            coordinator?.finishResize()
        }
        context.coordinator.contentView = contentView

        context.coordinator.editorCoordinator.onContentHeightChanged = { [weak contentView] in
            contentView?.invalidateHeight()
        }
        context.coordinator.previewCoordinator.onPositions = { [weak contentView] in contentView?.setPositions($0) }
        context.coordinator.previewCoordinator.onSourceClick = { [weak contentView] in contentView?.reveal(line: $0) }
        context.coordinator.previewCoordinator.onMeasuredContentHeight = { [weak contentView] height in
            contentView?.updatePreviewHeight(height)
        }

        if showsPreview {
            let webView = context.coordinator.ensureWebView(for: preview, in: contentView)
            var splitPreview = preview
            splitPreview.isUnifiedSplit = true
            splitPreview.configurePDFEmbeds(context.coordinator.previewCoordinator)
            splitPreview.loadHTML(into: webView, coordinator: context.coordinator.previewCoordinator, immediate: true)
        }

        context.coordinator.appearanceWave = SystemAppearanceWave(over: scrollView)
        context.coordinator.observeViewportResize(in: scrollView)
        context.coordinator.editorCoordinator.observeScrollView(scrollView)
        context.coordinator.editorCoordinator.observeUndoManager(textView.isolatedUndoManager)

        context.coordinator.editorCoordinator.applyHighlighting(to: textView, cursor: textView.selectedRange().location)
        contentView.updateLayout()
        editor.controller?.editorDidMount()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let contentView = scrollView.documentView as? MarkdownSplitContentView else { return }
        scrollView.setDocumentTopInset(topInset)
        contentView.textView.vimCursorColor = vimCursorColor ?? .controlAccentColor
        contentView.contentWidth = preview.contentWidth
        contentView.readableWidth = editor.style.readableWidth
        let modeChanged = contentView.showsPreview != showsPreview
        let previousSelection = contentView.textView.selectedRange()
        let previousOrigin = scrollView.contentView.bounds.origin
        let hadFirstResponder = contentView.textView.window?.firstResponder === contentView.textView

        let configuredEditor = editor
        context.coordinator.editorCoordinator.clickMonitor?.onClick = configuredEditor.onDocumentClick
        configuredEditor.applyUpdates(to: contentView.textView, coordinator: context.coordinator.editorCoordinator)

        if !showsPreview { context.coordinator.pendingPreview = nil }
        if showsPreview {
            let created = contentView.webView == nil
            let webView = context.coordinator.ensureWebView(for: preview, in: contentView)
            var splitPreview = preview
            splitPreview.isUnifiedSplit = true
            if created {
                splitPreview.configurePDFEmbeds(context.coordinator.previewCoordinator)
                splitPreview.loadHTML(into: webView, coordinator: context.coordinator.previewCoordinator, immediate: true)
            } else {
                if contentView.resizing {
                    context.coordinator.pendingPreview = splitPreview
                } else {
                    splitPreview.updateWebView(webView, coordinator: context.coordinator.previewCoordinator)
                }
            }
        }

        contentView.setShowsPreview(showsPreview)
        contentView.updateLayout()

        if modeChanged {
            let maxLoc = (contentView.textView.string as NSString).length
            let clampedLoc = min(previousSelection.location, maxLoc)
            let clampedLen = min(previousSelection.length, max(0, maxLoc - clampedLoc))
            contentView.textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))

            let maxY = max(0, contentView.frame.height - scrollView.contentView.bounds.height)
            let restoredOrigin = NSPoint(x: 0, y: min(max(scrollView.topOrigin.y, previousOrigin.y), maxY))
            scrollView.contentView.scroll(to: restoredOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)

            if hadFirstResponder {
                contentView.textView.window?.makeFirstResponder(contentView.textView)
            }
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.removeObservers()
        if scrollView.frame.width > 0 { lastViewport = scrollView.frame.size }
        if let content = scrollView.documentView as? MarkdownSplitContentView, content.webView == nil,
           let controller = coordinator.editorCoordinator.parent.controller,
           controller.park(ParkedMarkdownEditor(scrollView: scrollView, content: content, coordinator: coordinator)) {
            coordinator.editorCoordinator.suspend()
            content.prepareToPark()
            return
        }
        coordinator.editorCoordinator.tearDown(scrollView: scrollView)
        if let contentView = scrollView.documentView as? MarkdownSplitContentView {
            contentView.textView.delegate = nil
            coordinator.editorCoordinator.parent.controller?.detachEditor(contentView.textView)
            if let webView = contentView.webView {
                MarkdownWebPreviewView.dismantleNSView(webView, coordinator: coordinator.previewCoordinator)
            }
        }
        coordinator.editorCoordinator.clickMonitor = nil
        coordinator.editorCoordinator.onContentHeightChanged = nil
        coordinator.previewCoordinator.onMeasuredContentHeight = nil
    }

    @MainActor
    final class Coordinator {
        let editorCoordinator: MarkdownEditorView.Coordinator
        let previewCoordinator: MarkdownWebPreviewView.Coordinator
        weak var contentView: MarkdownSplitContentView?
        var appearanceWave: SystemAppearanceWave?
        /// A parked view on its way back to the screen, between `makeCoordinator` and `makeNSView`.
        var resumed: NSScrollView?
        nonisolated(unsafe) private var resizeObserver: NSObjectProtocol?

        init(editorCoordinator: MarkdownEditorView.Coordinator, previewCoordinator: MarkdownWebPreviewView.Coordinator) {
            self.editorCoordinator = editorCoordinator
            self.previewCoordinator = previewCoordinator
        }

        deinit {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
            }
        }

        func ensureWebView(
            for preview: MarkdownWebPreviewView,
            in contentView: MarkdownSplitContentView
        ) -> NonScrollingMarkdownWebView {
            if let existing = contentView.webView {
                return existing
            }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            let imageHandler = MarkdownLocalImages()
            imageHandler.setAllowedRoots(preview.effectiveAllowedRoots)
            previewCoordinator.imageHandler = imageHandler
            config.setURLSchemeHandler(imageHandler, forURLScheme: MarkdownLocalImages.scheme)
            MarkdownCodeCopy().install(in: config.userContentController)
            previewCoordinator.installDetailsStateHandler(in: config.userContentController)
            previewCoordinator.installSplitHeightHandler(in: config.userContentController)
            previewCoordinator.controller = preview.controller

            let webView = NonScrollingMarkdownWebView(frame: .zero, configuration: config)
            previewCoordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: preview.onDocumentClick)
            webView.setValue(false, forKey: "drawsBackground")
            webView.navigationDelegate = previewCoordinator
            preview.controller?.webView = webView
            previewCoordinator.pdfEmbeds.attach(to: webView)
            contentView.attachWebView(webView)
            return webView
        }

        var pendingPreview: MarkdownWebPreviewView?
        func finishResize() {
            guard let contentView, contentView.splitVisible, let web = contentView.webView else { return }
            pendingPreview?.updateWebView(web, coordinator: previewCoordinator)
            pendingPreview = nil
            previewCoordinator.reportUnifiedHeight(in: web)
        }

        func observeViewportResize(in scrollView: NSScrollView) {
            removeObservers()
            scrollView.contentView.postsFrameChangedNotifications = true
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let contentView = self.contentView else { return }
                    contentView.viewportChanged()
                }
            }
        }

        func removeObservers() {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
        }
    }
}
