import AppKit
import PDFKit
import PreviewCore

struct MarkdownPDFEmbed: Equatable, Sendable {
    let source: String
    let path: String
    let isWiki: Bool
    let page: Int
    let height: Int
    let range: NSRange

    private static let syntax = try! NSRegularExpression(
        pattern: #"(?<!\\)!\[\[([^\[\]\n]+)\]\]|(?<!\\)!\[[^\[\]\n]*\]\((<[^<>\n]+>|[^\s()\n]+)\)"#
    )

    static func parse(_ markdown: String, ignoring codeRanges: [NSRange]? = nil) -> [Self] {
        guard markdown.localizedCaseInsensitiveContains(".pdf"), markdown.contains("![") else { return [] }
        let ignored = codeRanges ?? WorkspaceLinkParser.parse(markdown: markdown).codeBlockRanges
        let text = markdown as NSString
        return syntax.matches(in: markdown, range: NSRange(location: 0, length: text.length)).compactMap { match in
            guard !ignored.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { return nil }
            let wiki = match.range(at: 1).location != NSNotFound
            var destination = text.substring(with: match.range(at: wiki ? 1 : 2))
            if destination.hasPrefix("<"), destination.hasSuffix(">") {
                destination = String(destination.dropFirst().dropLast())
            }
            let parts = destination.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let rawPath = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let path = rawPath.removingPercentEncoding ?? rawPath
            guard (path as NSString).pathExtension.lowercased() == "pdf", !path.hasPrefix("/"),
                  URL(string: rawPath)?.scheme == nil else { return nil }
            let params = parts.count == 2 ? parts[1].split(separator: "&") : []
            func parameter(_ name: String) -> Int? {
                for item in params where item.hasPrefix(name + "=") {
                    if let value = Int(item.dropFirst(name.count + 1)) { return value }
                }
                return nil
            }
            return Self(
                source: text.substring(with: match.range), path: path, isWiki: wiki,
                page: max(1, parameter("page") ?? 1), height: min(1200, max(120, parameter("height") ?? 400)),
                range: match.range
            )
        }
    }

    func resizing(to height: Int) -> String {
        let clamped = min(1200, max(120, height))
        if let range = source.range(of: #"(?<=[#&])height=[^&\]>)]*"#, options: .regularExpression) {
            return source.replacingCharacters(in: range, with: "height=\(clamped)")
        }
        let endingCount = isWiki || source.hasSuffix(">)") ? 2 : 1
        let insert = source.index(source.endIndex, offsetBy: -endingCount)
        return source[..<insert] + (source[..<insert].contains("#") ? "&" : "#") + "height=\(clamped)" + source[insert...]
    }
}

@MainActor
final class MarkdownPDFResolver {
    private var workspace: URL?
    private var base: URL?
    private var revision: Int?
    private var candidates: [String: [URL]]?

    func configure(base: URL?, workspace: URL?, revision: Int) {
        if self.workspace != workspace || self.revision != revision { candidates = nil }
        self.workspace = workspace
        self.base = base
        self.revision = revision
    }

    func resolve(_ embed: MarkdownPDFEmbed) -> URL? {
        let path = embed.path
        guard let base else { return nil }
        if let direct = existingPDF(base.appendingPathComponent(path)) { return direct }
        guard let workspace else { return nil }
        if !embed.isWiki { return existingPDF(workspace.appendingPathComponent(path)) }
        if candidates == nil {
            let files = FileSystemService().listSupportedFiles(at: workspace, maxDepth: 64)
                .filter { $0.pathExtension.lowercased() == "pdf" }
            candidates = Dictionary(grouping: files, by: { $0.lastPathComponent.lowercased() })
        }
        let baseParts = base.standardizedFileURL.pathComponents
        func distance(_ file: URL) -> Int {
            let parts = file.deletingLastPathComponent().standardizedFileURL.pathComponents
            let shared = zip(baseParts, parts).prefix { $0 == $1 }.count
            return baseParts.count + parts.count - 2 * shared
        }
        return candidates?[URL(fileURLWithPath: path).lastPathComponent.lowercased()]?
            .filter { FileManager.default.fileExists(atPath: $0.path) && isAllowed($0) }
            .min {
                let left = distance($0), right = distance($1)
                return left == right ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : left < right
            }
    }

    private func existingPDF(_ url: URL) -> URL? {
        let file = url.standardizedFileURL
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, isAllowed(file) else { return nil }
        return file
    }

    /// A note in a workspace only shows PDFs from that workspace. A note opened on its own has no such boundary.
    private func isAllowed(_ file: URL) -> Bool {
        guard let workspace else { return true }
        return WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: workspace)
    }
}

@MainActor
private final class SharedEmbeddedPDFDocuments {
    static let shared = SharedEmbeddedPDFDocuments()
    private let documents = NSMapTable<NSURL, PDFDocument>.strongToWeakObjects()
    private var dates: [URL: Date] = [:]

    func document(at url: URL) -> PDFDocument? {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let date, dates[url] == date, let document = documents.object(forKey: url as NSURL) { return document }
        let document = PDFDocument(url: url)
        if let document, let date {
            if dates.count > 256 { dates.removeAll() }
            documents.setObject(document, forKey: url as NSURL)
            dates[url] = date
        }
        return document
    }
}

struct EmbeddedPDFViewport {
    let sourceURL: URL
    let requestedPage: Int
    let page: Int
    let anchor: CGPoint
    let zoom: CGFloat
    let fitsWidth: Bool
    let highlights: [Int: [CGRect]]
}

@MainActor
final class EmbeddedPDFBlockView: NSView {
    private let titleButton = NSButton()
    private let copyButton = NSButton()
    private let pageLabel = NSTextField(labelWithString: "")
    private let zoomPane = NSView()
    private let zoomOutButton = NSButton()
    private let zoomInButton = NSButton()
    private let zoomLabel = NSTextField(labelWithString: "")
    private let fitWidthButton = NSButton()
    private var usesDefaultFit = true
    private var lastFittedSize: CGSize = .zero
    private var initialDisplayedPageIndex = 0
    private var pendingMagnification: CGFloat = 1
    private var isTrackingMagnification = false
    nonisolated(unsafe) private var queuedZoomTask: Task<Void, Never>?
    nonisolated(unsafe) private var scaleObserver: NSObjectProtocol?
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let grip = PDFEmbedResizeGrip(frame: .zero)
    private var pdfView: PDFView?
    nonisolated(unsafe) private var watcher: (any DispatchSourceFileSystemObject)?
    private var currentURL: URL?
    private var embed: MarkdownPDFEmbed?
    private var openedVersion: DocumentFileVersion?
    private var highlights: [PDFSelection] = []
    nonisolated(unsafe) private var pageObserver: NSObjectProtocol?
    nonisolated(unsafe) private var scrollMonitor: Any?
    private var targetHeight: CGFloat?
    private var hasConfigured = false
    private var pointerTracking: NSTrackingArea?
    var onOpen: ((URL) -> Void)?
    var onResize: ((MarkdownPDFEmbed, Int) -> Void)?
    var onScrollPastEdge: ((NSEvent) -> Void)?
    var onEditSource: ((MarkdownPDFEmbed) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        titleButton.target = self
        titleButton.action = #selector(openPDF)
        titleButton.bezelStyle = .inline
        titleButton.setButtonType(.momentaryPushIn)
        titleButton.alignment = .left
        titleButton.lineBreakMode = .byTruncatingMiddle
        titleButton.image = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: "Open PDF")
        titleButton.imagePosition = .imageLeading
        copyButton.target = self
        copyButton.action = #selector(copyLink)
        copyButton.bezelStyle = .inline
        if let icon = NSImage(systemSymbolName: "link", accessibilityDescription: "Copy PDF Link") { copyButton.image = icon }
        copyButton.toolTip = "Copy PDF Link"
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.textColor = .secondaryLabelColor
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        [titleButton, pageLabel, copyButton, placeholder, grip].forEach { addSubview($0) }
        zoomPane.wantsLayer = true
        zoomPane.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        configureZoomButton(zoomOutButton, symbol: "minus", title: "Zoom Out", action: #selector(zoomOut))
        configureZoomButton(zoomInButton, symbol: "plus", title: "Zoom In", action: #selector(zoomIn))
        configureZoomButton(fitWidthButton, symbol: "arrow.left.and.right", title: "Fit", action: #selector(resetFit))
        zoomLabel.alignment = .center
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomLabel.setAccessibilityLabel("Embedded PDF Zoom")
        for control in [zoomOutButton, zoomLabel, zoomInButton, fitWidthButton] { zoomPane.addSubview(control) }
        addSubview(zoomPane)
        zoomPane.isHidden = true

        grip.onChange = { [weak self] delta, finished in
            guard let self, let embed else { return }
            let height = min(1200, max(120, embed.height + Int(delta.rounded())))
            if finished {
                targetHeight = nil
                onResize?(embed, height)
            } else {
                targetHeight = CGFloat(height)
            }
            needsLayout = true
        }
    }

    private func configureZoomButton(_ button: NSButton, symbol: String, title: String, action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .inline
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        queuedZoomTask?.cancel()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        if let scaleObserver { NotificationCenter.default.removeObserver(scaleObserver) }
        watcher?.cancel()
    }

    func configure(_ next: MarkdownPDFEmbed, url: URL?) {
        let oldPage = embed?.page
        let oldURL = currentURL
        embed = next
        currentURL = url
        titleButton.title = URL(fileURLWithPath: next.path).lastPathComponent
        titleButton.isEnabled = url != nil
        if !hasConfigured || oldURL != url {
            hasConfigured = true
            if oldURL != url { highlights = [] }
            reload(preservePage: false)
        } else if oldPage != next.page {
            let count = max(1, pdfView?.document?.pageCount ?? 1)
            initialDisplayedPageIndex = min(count - 1, max(0, next.page - 1))
            navigate(to: next.page)
            if usesDefaultFit {
                lastFittedSize = .zero
                scheduleDefaultFit()
            }
        }
    }

    func viewport() -> EmbeddedPDFViewport? {
        guard let currentURL, let embed, let view = pdfView, let document = view.document,
              let destination = view.currentDestination, let page = destination.page else { return nil }
        var rectangles: [Int: [CGRect]] = [:]
        for selection in highlights {
            for selectedPage in selection.pages {
                rectangles[document.index(for: selectedPage), default: []].append(selection.bounds(for: selectedPage))
            }
        }
        return EmbeddedPDFViewport(
            sourceURL: currentURL, requestedPage: embed.page, page: document.index(for: page),
            anchor: destination.point, zoom: view.scaleFactor, fitsWidth: usesDefaultFit, highlights: rectangles
        )
    }

    func restore(_ viewport: EmbeddedPDFViewport) {
        guard viewport.sourceURL == currentURL, viewport.requestedPage == embed?.page,
              let view = pdfView, let document = view.document, let page = document.page(at: viewport.page)
        else { return }
        usesDefaultFit = viewport.fitsWidth
        initialDisplayedPageIndex = min(max(0, document.pageCount - 1), max(0, viewport.requestedPage - 1))
        view.minScaleFactor = min(0.1, Self.constrainedScale(viewport.zoom))
        view.scaleFactor = Self.constrainedScale(viewport.zoom)
        lastFittedSize = usesDefaultFit ? .zero : view.bounds.size
        view.go(to: PDFDestination(page: page, at: viewport.anchor))
        highlights = viewport.highlights.flatMap { index, rectangles -> [PDFSelection] in
            guard let page = document.page(at: index) else { return [] }
            return rectangles.compactMap { bounds in
                let selection = page.selection(for: bounds)
                selection?.color = NSColor.systemYellow.withAlphaComponent(0.55)
                return selection
            }
        }
        view.highlightedSelections = highlights
        updatePageLabel()
        updateZoomPane()
        if !highlights.isEmpty, let currentURL { openedVersion = try? DocumentFileVersion.read(at: currentURL) }
    }

    override func layout() {
        super.layout()
        let visibleHeight = targetHeight ?? bounds.height
        let contentBottom: CGFloat = pdfView == nil ? 10 : 36
        let content = CGRect(x: 0, y: contentBottom, width: bounds.width, height: max(1, visibleHeight - contentBottom - 27))
        if let pdfView {
            if pdfView.frame != content { pdfView.frame = content }
            if usesDefaultFit,
               abs(content.width - lastFittedSize.width) > 0.5 || abs(content.height - lastFittedSize.height) > 0.5 {
                scheduleDefaultFit()
            }
        }
        zoomPane.frame = CGRect(x: 0, y: 10, width: bounds.width, height: 26)
        let zoomStart = max(0, (bounds.width - 126) / 2)
        zoomOutButton.frame = CGRect(x: zoomStart, y: 2, width: 24, height: 22)
        zoomLabel.frame = CGRect(x: zoomStart + 25, y: 5, width: 51, height: 16)
        zoomInButton.frame = CGRect(x: zoomStart + 77, y: 2, width: 24, height: 22)
        fitWidthButton.frame = CGRect(x: zoomStart + 102, y: 2, width: 24, height: 22)
        placeholder.frame = CGRect(x: 10, y: content.midY - 12, width: max(0, content.width - 20), height: 24)
        grip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 10)
        titleButton.frame = CGRect(x: 8, y: visibleHeight - 26, width: max(0, bounds.width - 120), height: 24)
        pageLabel.frame = CGRect(x: max(10, bounds.width - 92), y: visibleHeight - 23, width: 58, height: 18)
        copyButton.frame = CGRect(x: max(0, bounds.width - 30), y: visibleHeight - 26, width: 25, height: 24)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTracking { removeTrackingArea(pointerTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        pointerTracking = area
        let inside = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        updateToolbar(inside: inside)
    }

    override func mouseEntered(with event: NSEvent) { updateToolbar(inside: true) }
    override func mouseExited(with event: NSEvent) { updateToolbar(inside: false) }

    private func updateToolbar(inside: Bool) {
        copyButton.isHidden = !inside
        pageLabel.isHidden = !inside
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopMonitoring(); return }
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify, .leftMouseDown]) { [weak self] event in
            guard let self, let pdfView, event.window === window else { return event }
            if event.type == .leftMouseDown {
                guard event.clickCount == 2 else { return event }
                let local = convert(event.locationInWindow, from: nil)
                let point = pdfView.convert(event.locationInWindow, from: nil)
                guard pdfView.bounds.contains(point),
                      !pdfView.areaOfInterest(for: point).contains(.textArea),
                      !zoomPane.frame.contains(local),
                      !titleButton.frame.contains(local),
                      !grip.frame.contains(local) else {
                    return event
                }
                resetFit()
                return nil
            }
            let point = pdfView.convert(event.locationInWindow, from: nil)
            guard pdfView.bounds.contains(point) || (event.type == .magnify && isTrackingMagnification) else { return event }
            // Keep AppKit's PDFKit gesture recognizer out of the nested editor/WebKit view.
            // Apply one scale change when a pinch finishes so no PDF layout runs mid-gesture.
            if event.type == .magnify {
                if event.phase.contains(.began) {
                    pendingMagnification = 1
                    isTrackingMagnification = true
                }
                pendingMagnification *= max(0.1, 1 + event.magnification)
                if event.phase.contains(.cancelled) {
                    pendingMagnification = 1
                    isTrackingMagnification = false
                } else if event.phase.contains(.ended) || event.phase.isEmpty {
                    queueZoom(by: pendingMagnification)
                    pendingMagnification = 1
                    isTrackingMagnification = false
                }
                return nil
            }
            if event.type == .smartMagnify {
                resetFit()
                return nil
            }
            if event.modifierFlags.contains(.command) {
                let delta = max(-40, min(40, event.scrollingDeltaY))
                if delta != 0 { queueZoom(by: exp(delta * 0.025)) }
                return nil
            }
            guard let scrollView = Self.scrollView(in: pdfView), let documentView = scrollView.documentView else { return event }
            let clip = scrollView.contentView.bounds
            let document = documentView.frame
            let atTop = documentView.isFlipped ? clip.minY <= document.minY + 1 : clip.maxY >= document.maxY - 1
            let atBottom = documentView.isFlipped ? clip.maxY >= document.maxY - 1 : clip.minY <= document.minY + 1
            guard (event.scrollingDeltaY > 0 && atTop) || (event.scrollingDeltaY < 0 && atBottom) else { return event }
            if let onScrollPastEdge {
                onScrollPastEdge(event)
            } else {
                enclosingScrollView?.scrollWheel(with: event)
            }
            return nil
        }
    }

    static func constrainedScale(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1 }
        return max(0.1, min(5, scale))
    }

    static func displayedPageSize(of page: PDFPage, displayBox: PDFDisplayBox = .cropBox) -> CGSize {
        let raw = page.pageRef?.getBoxRect(displayBox == .mediaBox ? .mediaBox : .cropBox)
        let bounds = raw ?? page.bounds(for: displayBox)
        if raw != nil && abs(page.rotation) % 180 == 90 {
            return CGSize(width: bounds.height, height: bounds.width)
        }
        return bounds.size
    }

    static func shouldFitHeight(for page: PDFPage, displayBox: PDFDisplayBox = .cropBox) -> Bool {
        let size = displayedPageSize(of: page, displayBox: displayBox)
        return size.height > size.width
    }

    static func defaultFitScale(
        for page: PDFPage,
        displayBox: PDFDisplayBox = .cropBox,
        viewportSize: CGSize,
        horizontalPadding: CGFloat = 18,
        verticalPadding: CGFloat = 12
    ) -> CGFloat {
        let pageSize = displayedPageSize(of: page, displayBox: displayBox)
        guard pageSize.width.isFinite, pageSize.height.isFinite,
              pageSize.width > 0, pageSize.height > 0,
              viewportSize.width.isFinite, viewportSize.height.isFinite,
              viewportSize.width > 0, viewportSize.height > 0 else {
            return 1
        }
        let raw: CGFloat
        if pageSize.height > pageSize.width {
            let availHeight = max(1, viewportSize.height - verticalPadding)
            raw = availHeight / pageSize.height
        } else {
            let availWidth = max(1, viewportSize.width - horizontalPadding)
            raw = availWidth / pageSize.width
        }
        return constrainedScale(raw)
    }

    @objc private func zoomOut() { queueZoom(by: 1 / 1.2) }
    @objc private func zoomIn() { queueZoom(by: 1.2) }

    @objc func resetFit() {
        cancelScheduledZoom()
        usesDefaultFit = true
        lastFittedSize = .zero
        if let view = pdfView, view.bounds.width > 0, view.bounds.height > 0 {
            applyDefaultFit(to: view)
        } else {
            scheduleDefaultFit()
        }
    }

    private func scheduleDefaultFit() {
        guard queuedZoomTask == nil, let view = pdfView else { return }
        queuedZoomTask = Task { @MainActor [weak self, weak view] in
            guard !Task.isCancelled, let self else { return }
            queuedZoomTask = nil
            guard usesDefaultFit, let view, view === pdfView else { return }
            applyDefaultFit(to: view)
        }
    }

    private func applyDefaultFit(to view: PDFView) {
        guard usesDefaultFit, let document = view.document, document.pageCount > 0 else { return }
        let clampedIndex = min(document.pageCount - 1, max(0, initialDisplayedPageIndex))
        guard let referencePage = document.page(at: clampedIndex) ?? view.currentPage ?? document.page(at: 0) else {
            return
        }
        let scrollContent = Self.scrollView(in: view)?.contentSize ?? .zero
        let viewportSize = (scrollContent.width > 0 && scrollContent.height > 0) ? scrollContent : view.bounds.size
        guard viewportSize.width > 0, viewportSize.height > 0 else { return }
        let targetScale = Self.defaultFitScale(
            for: referencePage,
            displayBox: view.displayBox,
            viewportSize: viewportSize
        )
        lastFittedSize = view.bounds.size
        view.minScaleFactor = min(0.1, targetScale)
        if abs(view.scaleFactor - targetScale) > 0.001 {
            view.scaleFactor = targetScale
        }
        let pageBounds = referencePage.bounds(for: view.displayBox)
        if Self.shouldFitHeight(for: referencePage, displayBox: view.displayBox) {
            view.go(to: PDFDestination(page: referencePage, at: NSPoint(x: pageBounds.minX, y: pageBounds.maxY)))
        } else if let destination = view.currentDestination,
                  destination.point.x.isFinite, destination.point.y.isFinite, destination.page != nil {
            view.go(to: destination)
        } else {
            view.go(to: referencePage)
        }
        updateZoomPane()
    }

    private var queuedZoomFactor: CGFloat = 1

    private func queueZoom(by factor: CGFloat) {
        guard let view = pdfView, factor.isFinite, factor > 0 else { return }
        usesDefaultFit = false
        queuedZoomFactor = max(0.03, min(34, queuedZoomFactor * factor))
        queuedZoomTask?.cancel()
        queuedZoomTask = Task { @MainActor [weak self, weak view] in
            guard !Task.isCancelled, let self else { return }
            queuedZoomTask = nil
            let factor = queuedZoomFactor
            queuedZoomFactor = 1
            guard let view, view === pdfView else { return }
            applyScale(view.scaleFactor * factor, to: view)
        }
    }

    private func applyScale(_ scale: CGFloat, to view: PDFView) {
        let target = Self.constrainedScale(scale)
        guard abs(view.scaleFactor - target) > 0.001 else { updateZoomPane(); return }
        let destination = view.currentDestination
        view.scaleFactor = target
        if let destination, destination.point.x.isFinite, destination.point.y.isFinite,
           destination.page != nil {
            view.go(to: destination)
        }
        updateZoomPane()
    }

    private func updateZoomPane() {
        guard let pdfView else { zoomPane.isHidden = true; return }
        let scale = Self.constrainedScale(pdfView.scaleFactor)
        zoomPane.isHidden = false
        zoomLabel.stringValue = "\(Int((scale * 100).rounded()))%"
        zoomOutButton.isEnabled = scale > 0.101
        zoomInButton.isEnabled = scale < 4.999
    }

    private func cancelScheduledZoom() {
        queuedZoomTask?.cancel()
        queuedZoomTask = nil
        queuedZoomFactor = 1
        pendingMagnification = 1
        isTrackingMagnification = false
    }

    public func hideImmediatelyForTeardown() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isHidden = true
        pdfView?.isHidden = true
        CATransaction.commit()
        stopMonitoring()
    }

    func stopMonitoring() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pdfView?.isHidden = true
        CATransaction.commit()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        cancelScheduledZoom()
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        if let scaleObserver { NotificationCenter.default.removeObserver(scaleObserver) }
        pageObserver = nil
        scaleObserver = nil
        watcher?.cancel()
        watcher = nil
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func reload(preservePage: Bool) {
        let pageIndex = preservePage ? pdfView?.currentPage.flatMap { pdfView?.document?.index(for: $0) } : nil
        let scale = preservePage && !usesDefaultFit ? pdfView?.scaleFactor : nil
        usesDefaultFit = scale == nil
        lastFittedSize = .zero
        cancelScheduledZoom()
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        if let scaleObserver { NotificationCenter.default.removeObserver(scaleObserver) }
        pageObserver = nil
        scaleObserver = nil
        watcher?.cancel()
        watcher = nil
        pdfView?.removeFromSuperview()
        pdfView = nil
        updateZoomPane()
        pageLabel.stringValue = ""
        guard let url = currentURL else {
            showPlaceholder("PDF not found or outside the workspace: \(embed?.path ?? "")")
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            showPlaceholder("PDF not found: \(embed?.path ?? url.lastPathComponent)")
            return
        }
        beginWatching(url)
        guard let document = SharedEmbeddedPDFDocuments.shared.document(at: url) else {
            showPlaceholder("Cannot render PDF")
            return
        }
        guard !document.isLocked else { showPlaceholder("Locked PDF"); return }
        placeholder.isHidden = true
        let view = EmbeddedPDFKitView(frame: CGRect(x: 0, y: 36, width: bounds.width, height: max(1, bounds.height - 63)))
        view.block = self
        view.delegate = PDFLinkGuard.shared
        view.displaysPageBreaks = true
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = false
        view.minScaleFactor = Self.constrainedScale(0)
        view.maxScaleFactor = Self.constrainedScale(10)
        if let scale { view.scaleFactor = Self.constrainedScale(scale) }
        addSubview(view, positioned: .below, relativeTo: titleButton)
        Self.scrollView(in: view)?.allowsMagnification = false
        pdfView = view
        openedVersion = nil
        highlights = []
        pageObserver = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePageLabel() }
        }
        let targetPageNumber = pageIndex.map { $0 + 1 } ?? embed?.page ?? 1
        initialDisplayedPageIndex = document.pageCount > 0
            ? min(document.pageCount - 1, max(0, targetPageNumber - 1))
            : 0
        navigate(to: targetPageNumber)
        scaleObserver = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateZoomPane() }
        }
        updateZoomPane()
        if usesDefaultFit { scheduleDefaultFit() }
        needsLayout = true
    }

    private func showPlaceholder(_ message: String) {
        placeholder.stringValue = message
        placeholder.isHidden = false
        needsLayout = true
    }

    private func navigate(to number: Int) {
        guard let view = pdfView, let document = view.document, document.pageCount > 0,
              let page = document.page(at: min(document.pageCount, max(1, number)) - 1) else { return }
        view.go(to: page)
        updatePageLabel()
    }

    private func updatePageLabel() {
        guard let view = pdfView, let document = view.document, let page = view.currentPage else { return }
        pageLabel.stringValue = "\(document.index(for: page) + 1) / \(document.pageCount)"
    }

    private func beginWatching(_ url: URL) {
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        source.setCancelHandler { Darwin.close(descriptor) }
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                guard let self, self.currentURL == url, self.window != nil else { return }
                self.reload(preservePage: true)
            }
        }
        watcher = source
        source.resume()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
        }
        menu.autoenablesItems = false
        add("Open PDF in Tab", #selector(openPDF), enabled: currentURL != nil)
        add("Copy PDF Link", #selector(copyLink))
        add("Edit Embed Syntax", #selector(editSource))
        add("Highlight Selection", #selector(highlightSelection), enabled: pdfView?.currentSelection != nil)
        add("Write Highlights to Source PDF", #selector(writeHighlights), enabled: !highlights.isEmpty)
        return menu
    }

    @objc private func openPDF() { if let currentURL { onOpen?(currentURL) } }
    @objc private func editSource() { if let embed { onEditSource?(embed) } }
    @objc private func copyLink() {
        guard let embed else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(embed.source, forType: .string)
    }

    @objc private func highlightSelection() {
        guard let selection = pdfView?.currentSelection else { return }
        selection.color = NSColor.systemYellow.withAlphaComponent(0.55)
        highlights.append(selection)
        pdfView?.highlightedSelections = highlights
        pdfView?.clearSelection()
        if openedVersion == nil, let currentURL { openedVersion = try? DocumentFileVersion.read(at: currentURL) }
    }

    @objc private func writeHighlights() {
        guard let url = currentURL, let openedVersion, let source = pdfView?.document, !source.isEncrypted,
              let target = PDFDocument(url: url), !target.isLocked else { return }
        do {
            _ = try openedVersion.replacing(at: url) { destination in
                for selection in highlights {
                    for line in selection.selectionsByLine() {
                        for page in line.pages {
                            guard let targetPage = target.page(at: source.index(for: page)) else { continue }
                            let mark = PDFAnnotation(bounds: line.bounds(for: page), forType: .highlight, withProperties: nil)
                            mark.color = .systemYellow.withAlphaComponent(0.55)
                            targetPage.addAnnotation(mark)
                        }
                    }
                }
                guard let data = target.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: destination, options: .atomic)
            }
            reload(preservePage: true)
        } catch {
            let alert = NSAlert(error: error)
            if let window { alert.beginSheetModal(for: window) }
        }
    }
}

@MainActor
final class EmbeddedPDFKitView: PDFView {
    weak var block: EmbeddedPDFBlockView?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let block {
            let point = convert(event.locationInWindow, from: nil)
            if !areaOfInterest(for: point).contains(.textArea) {
                block.resetFit()
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let custom = block?.menu(for: event)
        if let standard = super.menu(for: event), let custom {
            if !standard.items.isEmpty { standard.addItem(.separator()) }
            for item in custom.items {
                custom.removeItem(item)
                standard.addItem(item)
            }
            return standard
        }
        return custom
    }
}

@MainActor
private final class PDFEmbedResizeGrip: NSView {
    var onChange: ((CGFloat, Bool) -> Void)?
    private var start: CGFloat = 0

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow.y }
    override func mouseDragged(with event: NSEvent) { onChange?(start - event.locationInWindow.y, false) }
    override func mouseUp(with event: NSEvent) { onChange?(start - event.locationInWindow.y, true) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX - 18, y: bounds.midY - 1, width: 36, height: 2), xRadius: 1, yRadius: 1).fill()
    }
}
