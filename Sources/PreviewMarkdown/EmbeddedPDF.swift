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
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .min {
                let left = distance($0), right = distance($1)
                return left == right ? $0.path.localizedStandardCompare($1.path) == .orderedAscending : left < right
            }
    }

    private func existingPDF(_ url: URL) -> URL? {
        let file = url.standardizedFileURL
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return file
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
    let highlights: [Int: [CGRect]]
}

@MainActor
final class EmbeddedPDFBlockView: NSView {
    private let titleButton = NSButton()
    private let copyButton = NSButton()
    private let pageLabel = NSTextField(labelWithString: "")
    private let placeholder = NSTextField(wrappingLabelWithString: "")
    private let grip = PDFEmbedResizeGrip(frame: .zero)
    private var pdfView: PDFView?
    private var watcher: (any DispatchSourceFileSystemObject)?
    private var currentURL: URL?
    private var embed: MarkdownPDFEmbed?
    private var openedVersion: DocumentFileVersion?
    private var highlights: [PDFSelection] = []
    private var pageObserver: NSObjectProtocol?
    private var scrollMonitor: Any?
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

    required init?(coder: NSCoder) { nil }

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
            navigate(to: next.page)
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
            anchor: destination.point, zoom: view.scaleFactor, highlights: rectangles
        )
    }

    func restore(_ viewport: EmbeddedPDFViewport) {
        guard viewport.sourceURL == currentURL, viewport.requestedPage == embed?.page,
              let view = pdfView, let document = view.document, let page = document.page(at: viewport.page)
        else { return }
        view.autoScales = false
        view.scaleFactor = viewport.zoom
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
        if !highlights.isEmpty, let currentURL { openedVersion = try? DocumentFileVersion.read(at: currentURL) }
    }

    override func layout() {
        super.layout()
        let visibleHeight = targetHeight ?? bounds.height
        let content = CGRect(x: 0, y: 10, width: bounds.width, height: max(1, visibleHeight - 37))
        pdfView?.frame = content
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
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let pdfView, event.window === window,
                  pdfView.bounds.contains(pdfView.convert(event.locationInWindow, from: nil)),
                  !event.modifierFlags.contains(.command),
                  let scrollView = Self.scrollView(in: pdfView), let documentView = scrollView.documentView else { return event }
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

    func stopMonitoring() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        pageObserver = nil
        watcher?.cancel()
        watcher = nil
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func reload(preservePage: Bool) {
        let pageIndex = preservePage ? pdfView?.currentPage.flatMap { pdfView?.document?.index(for: $0) } : nil
        let scale = preservePage ? pdfView?.scaleFactor : nil
        if let pageObserver { NotificationCenter.default.removeObserver(pageObserver) }
        pageObserver = nil
        watcher?.cancel()
        watcher = nil
        pdfView?.removeFromSuperview()
        pdfView = nil
        pageLabel.stringValue = ""
        guard let url = currentURL else {
            showPlaceholder("PDF not found: \(embed?.path ?? "")")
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
        let view = EmbeddedPDFKitView(frame: CGRect(x: 0, y: 10, width: bounds.width, height: max(1, bounds.height - 37)))
        view.block = self
        view.displaysPageBreaks = true
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = true
        if let scale { view.scaleFactor = scale }
        addSubview(view, positioned: .below, relativeTo: titleButton)
        pdfView = view
        openedVersion = nil
        highlights = []
        pageObserver = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePageLabel() }
        }
        navigate(to: pageIndex.map { $0 + 1 } ?? embed?.page ?? 1)
        if scale == nil {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, view === pdfView, view.autoScales, let page = view.currentPage else { return }
                let width = page.bounds(for: view.displayBox).width
                if width > 0 { view.scaleFactor = max(view.minScaleFactor, min(view.maxScaleFactor, (view.bounds.width - 18) / width)) }
            }
        }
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
private final class EmbeddedPDFKitView: PDFView {
    weak var block: EmbeddedPDFBlockView?

    override func menu(for event: NSEvent) -> NSMenu? {
        let custom = block?.menu(for: event)
        if let standard = super.menu(for: event), let custom {
            let menu = standard.copy() as? NSMenu ?? NSMenu()
            menu.addItem(.separator())
            for item in custom.items {
                if let copy = item.copy() as? NSMenuItem { menu.addItem(copy) }
            }
            return menu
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
