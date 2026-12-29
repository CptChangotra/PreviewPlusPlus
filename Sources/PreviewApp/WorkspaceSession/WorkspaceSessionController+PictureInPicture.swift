import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewMarkdown
import SwiftUI

/// One document in a small window that floats over every app.
///
/// It stays on its document when the tab moves on to another file or closes, so it keeps the last
/// content it saw. While a tab shows the same file, it follows that tab live.
@MainActor
@Observable
final class PictureInPicture: NSObject, Identifiable, NSWindowDelegate {
    nonisolated let id = UUID()
    /// The tab as it last showed this document.
    private(set) var tab: TabState
    private(set) var pdf: PDFDocument?
    private(set) var text = ""
    private(set) var richText: NSAttributedString?
    private(set) var epub: EPUBDocument?
    private(set) var error: String?
    private(set) var resolveImage: (@Sendable (String, Bool) -> URL?)?
    private(set) var resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)?
    private(set) var imageRoots: [URL]?
    var chapterIndex = 0

    @ObservationIgnored let controller = MarkdownEditorController()
    @ObservationIgnored private(set) weak var session: WorkspaceSessionController?
    @ObservationIgnored private var panel: PictureInPicturePanel?

    init(tab: TabState, session: WorkspaceSessionController) {
        self.tab = tab
        self.session = session
        super.init()
        chapterIndex = session.epubChapterIndices[tab.id, default: 0]
        sync()
    }

    /// The tab that shows this document now, if any.
    var liveTab: TabState? {
        guard let session else { return nil }
        if let same = session.tabs.first(where: { $0.id == tab.id }), same.kind == tab.kind {
            if same.filePath == tab.filePath || tab.isUntitled { return same }
            // Renamed, and not merely showing another file.
            if !FileManager.default.fileExists(atPath: tab.filePath) { return same }
        }
        return tab.isUntitled ? nil : session.tabs.first { $0.filePath == tab.filePath && $0.kind == tab.kind }
    }

    /// Takes over what the tab shows. Views call it through `LiveContent` whenever that changes.
    func sync() {
        guard let session, let live = liveTab else { return }
        if tab != live { tab = live }
        error = session.documentLoadErrors[live.id]
        switch live.kind {
        case .pdf:
            if let document = session.pdfDocuments[live.id], pdf !== document { pdf = document }
        case .markdown, .text, .json:
            if let current = session.markdownTexts[live.id], text != current { text = current }
            if live.kind == .markdown {
                resolveImage = session.makeMarkdownImageResolver(for: live.id)
                resolveLinkMeta = session.makeMarkdownLinkMetaResolver(for: live.id)
                imageRoots = session.allowedMarkdownImageRoots(for: live.id)
            }
        case .rtf:
            if let document = session.rtfDocuments[live.id] { richText = NSAttributedString(attributedString: document.storage) }
        case .epub:
            if let document = session.epubDocuments[live.id] { epub = document }
        case .image, .graph, .translation, .unsupported:
            break
        }
    }

    /// With no tab on it, the file itself is the only source left.
    func reloadIfChangedOnDisk() {
        guard liveTab == nil, !tab.isUntitled else { return }
        let url = tab.fileURL, kind = tab.kind
        guard [.markdown, .text, .json].contains(kind) else { return }
        Task {
            let fresh = await Task.detached(priority: .utility) { try? String(contentsOf: url, encoding: .utf8) }.value
            if let fresh, liveTab == nil, fresh != text { text = fresh }
        }
    }

    // MARK: - Window

    private var sizeKey: String { "pictureInPicture.size.\(tab.kind.rawValue)" }

    func show() {
        guard let session else { return }
        let source = session.coordinator.window(forSession: session)
        let screen = source?.screen ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = preferredSize(in: area.size)
        // Further ones step up and left, so none hides another.
        let step = CGFloat(session.pictures.count - 1) * 28
        let frame = NSRect(
            x: max(area.minX, area.maxX - size.width - 24 - step), y: min(area.maxY - size.height, area.minY + 24 + step),
            width: size.width, height: size.height
        )
        let panel = PictureInPicturePanel(contentRect: frame)
        panel.title = tab.title
        panel.onClose = { [weak self] in self.map { $0.session?.closePicture($0.id) } }
        panel.delegate = self
        let host = NSHostingView(rootView: PictureInPictureView(picture: self, session: session).environment(session.coordinator))
        host.sizingOptions = []
        let handles = PictureInPictureResizeView()
        handles.onResizeEnd = { [weak self] in self?.rememberSize() }
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        for view in [host, handles] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        panel.contentView = content
        panel.setFrame(frame, display: true)
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func close() {
        let closing = panel
        panel = nil
        releaseKey()
        closing?.delegate = nil
        closing?.onClose = nil
        closing?.orderOut(nil)
        // Dropping the content ends its web views and timers at once.
        closing?.contentView = nil
        closing?.close()
    }

    var window: NSWindow? { panel }

    func preferredSize(in area: CGSize) -> CGSize {
        let limit = CGSize(width: area.width * 0.8, height: area.height * 0.8)
        var size = CGSize(width: 380, height: 480)
        var ratio: CGFloat?
        switch tab.kind {
        case .image:
            if let image = NSImageRep(contentsOf: tab.fileURL), image.pixelsWide > 0 {
                ratio = CGFloat(image.pixelsHigh) / CGFloat(image.pixelsWide)
            }
        case .pdf:
            if let page = pdf?.page(at: tab.pdfPageIndex) {
                let bounds = page.bounds(for: .cropBox).size
                let turned = page.rotation % 180 != 0
                if bounds.width > 0, bounds.height > 0 { ratio = turned ? bounds.width / bounds.height : bounds.height / bounds.width }
            }
        default: break
        }
        let stored = UserDefaults.standard.string(forKey: sizeKey).map(NSSizeFromString)
        if let stored, stored.width >= PictureInPicturePanel.minimumSize.width { size = stored }
        if let ratio, tab.kind == .image || stored == nil {
            // A page or picture starts whole, at the chosen width.
            size.height = size.width * ratio
            let shrink = min(1, 560 / size.height)
            size = CGSize(width: size.width * shrink, height: size.height * shrink)
        }
        return CGSize(
            width: min(limit.width, max(PictureInPicturePanel.minimumSize.width, size.width)).rounded(),
            height: min(limit.height, max(PictureInPicturePanel.minimumSize.height, size.height)).rounded()
        )
    }

    func windowDidBecomeKey(_ notification: Notification) { session?.coordinator.keyPictureID = id }

    func windowDidResignKey(_ notification: Notification) { releaseKey() }

    private func releaseKey() {
        guard let coordinator = session?.coordinator, coordinator.keyPictureID == id else { return }
        coordinator.keyPictureID = nil
    }

    func windowDidEndLiveResize(_ notification: Notification) { rememberSize() }

    private func rememberSize() {
        guard let panel else { return }
        UserDefaults.standard.set(NSStringFromSize(panel.frame.size), forKey: sizeKey)
    }
}

/// Floats over other apps and full-screen spaces, and never takes the focus from the app in front.
final class PictureInPicturePanel: NSPanel {
    static let minimumSize = CGSize(width: 200, height: 130)
    var onClose: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect, styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        minSize = Self.minimumSize
        isRestorable = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onClose?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "w" {
            onClose?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Resize handles along the edges of the floating window. AppKit takes only the outer 3 points of a
/// borderless window, where the document sets its own pointer, so in practice only the corners could be grabbed.
final class PictureInPictureResizeView: NSView {
    static let edgeWidth: CGFloat = 6
    static let cornerSize: CGFloat = 16

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }

    var onResizeEnd: (() -> Void)?
    private var drag: (edges: Edges, frame: NSRect, mouse: NSPoint)?

    /// The edges a press at `point` moves: two in a corner, one along a side, none further in.
    static func edges(at point: NSPoint, in size: NSSize) -> Edges {
        let nearLeft = point.x < cornerSize, nearRight = point.x > size.width - cornerSize
        let nearBottom = point.y < cornerSize, nearTop = point.y > size.height - cornerSize
        if (nearLeft || nearRight) && (nearBottom || nearTop) {
            return [nearLeft ? .left : .right, nearBottom ? .bottom : .top]
        }
        if point.x < edgeWidth { return .left }
        if point.x > size.width - edgeWidth { return .right }
        if point.y < edgeWidth { return .bottom }
        if point.y > size.height - edgeWidth { return .top }
        return []
    }

    /// The window frame after the pointer moved `delta`. The opposite edges stay where they are.
    static func frame(from start: NSRect, dragging edges: Edges, by delta: NSSize, minimum: NSSize) -> NSRect {
        var frame = start
        if edges.contains(.right) { frame.size.width = max(minimum.width, start.width + delta.width) }
        if edges.contains(.left) {
            frame.size.width = max(minimum.width, start.width - delta.width)
            frame.origin.x = start.maxX - frame.width
        }
        if edges.contains(.top) { frame.size.height = max(minimum.height, start.height + delta.height) }
        if edges.contains(.bottom) {
            frame.size.height = max(minimum.height, start.height - delta.height)
            frame.origin.y = start.maxY - frame.height
        }
        return frame
    }

    private static func cursor(for edges: Edges) -> NSCursor {
        let position: NSCursor.FrameResizePosition = switch edges {
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        case [.left, .top]: .topLeft
        case [.right, .top]: .topRight
        case [.left, .bottom]: .bottomLeft
        default: .bottomRight
        }
        return .frameResize(position: position, directions: .all)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local), !Self.edges(at: local, in: bounds.size).isEmpty else { return nil }
        // A scroll bar against the edge stays usable, as in any Mac window.
        let isScrollBar = superview?.subviews.contains { $0 !== self && $0.hitTest(point) is NSScroller } ?? false
        return isScrollBar ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let width = bounds.width, height = bounds.height
        let edge = Self.edgeWidth, corner = Self.cornerSize
        let zones: [(Edges, NSRect)] = [
            (.left, NSRect(x: 0, y: corner, width: edge, height: height - corner * 2)),
            (.right, NSRect(x: width - edge, y: corner, width: edge, height: height - corner * 2)),
            (.bottom, NSRect(x: corner, y: 0, width: width - corner * 2, height: edge)),
            (.top, NSRect(x: corner, y: height - edge, width: width - corner * 2, height: edge)),
            ([.left, .bottom], NSRect(x: 0, y: 0, width: corner, height: corner)),
            ([.right, .bottom], NSRect(x: width - corner, y: 0, width: corner, height: corner)),
            ([.left, .top], NSRect(x: 0, y: height - corner, width: corner, height: corner)),
            ([.right, .top], NSRect(x: width - corner, y: height - corner, width: corner, height: corner))
        ]
        for (edges, rect) in zones { addCursorRect(rect, cursor: Self.cursor(for: edges)) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    // The document below sets its own pointer as the mouse moves, so this sets it again along the edges.
    override func mouseMoved(with event: NSEvent) {
        let edges = Self.edges(at: convert(event.locationInWindow, from: nil), in: bounds.size)
        if !edges.isEmpty { Self.cursor(for: edges).set() }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let edges = Self.edges(at: convert(event.locationInWindow, from: nil), in: bounds.size)
        drag = (edges, window.frame, NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let drag else { return }
        let mouse = NSEvent.mouseLocation
        let delta = NSSize(width: mouse.x - drag.mouse.x, height: mouse.y - drag.mouse.y)
        window.setFrame(Self.frame(from: drag.frame, dragging: drag.edges, by: delta, minimum: window.minSize), display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        onResizeEnd?()
    }
}

extension WorkspaceSessionController {
    public func canShowPictureInPicture(for tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }), documentLoadErrors[tab.id] == nil else { return false }
        if tab.kind == .pdf {
            if let document = pdfDocuments[tab.id] { return !document.isLocked }
            return true
        }
        return tab.kind.isFile && tab.kind != .unsupported
    }

    public var canShowPictureInPicture: Bool {
        guard let tab = activeTab else { return false }
        return canShowPictureInPicture(for: tab.id)
    }

    func picture(for tabID: UUID) -> PictureInPicture? {
        pictures.first { $0.liveTab?.id == tabID }
    }

    var activePicture: PictureInPicture? {
        guard let tab = activeTab else { return nil }
        return picture(for: tab.id)
    }

    public func isTabInPicture(_ tabID: UUID) -> Bool { picture(for: tabID) != nil }

    public func isFileInPicture(_ url: URL) -> Bool {
        let stdPath = url.standardizedFileURL.path
        return pictures.contains { URL(fileURLWithPath: $0.tab.filePath).standardizedFileURL.path == stdPath }
    }

    public func canShowPictureInPicture(for url: URL) -> Bool {
        let stdPath = url.standardizedFileURL.path
        if let existingTab = tabs.first(where: { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == stdPath }) {
            return canShowPictureInPicture(for: existingTab.id)
        }
        let kind = DocumentKind.detect(for: url)
        return kind != .graph && kind != .unsupported
    }

    /// Lifts a file into a floating window (opening a tab if needed without switching away), or closes it.
    public func togglePictureInPicture(for url: URL) {
        let stdPath = url.standardizedFileURL.path
        if let existingTab = tabs.first(where: { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == stdPath }) {
            togglePictureInPicture(for: existingTab.id)
            return
        }
        if let existingPicture = pictures.first(where: { URL(fileURLWithPath: $0.tab.filePath).standardizedFileURL.path == stdPath }) {
            closePicture(existingPicture.id)
            return
        }
        let kind = DocumentKind.detect(for: url)
        guard kind != .graph, kind != .unsupported else { return }
        let previousActiveID = activeTab?.id
        openFile(url, inNewTab: true)
        if let openedTab = tabs.first(where: { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == stdPath }) {
            if let previousActiveID, previousActiveID != openedTab.id {
                selectTab(previousActiveID)
            }
            togglePictureInPicture(for: openedTab.id)
        }
    }

    public var isActiveDocumentInPicture: Bool { activePicture != nil }

    /// Lifts the given tab's document into a floating window, or puts it back.
    public func togglePictureInPicture(for tabID: UUID) {
        if let existing = picture(for: tabID) { return closePicture(existing.id) }
        guard canShowPictureInPicture(for: tabID),
              let tab = tabs.first(where: { $0.id == tabID }) else { return }
        loadDocumentIfNeeded(for: tab.id)
        let picture = PictureInPicture(tab: tab, session: self)
        pictures.append(picture)
        picture.show()
    }

    /// Lifts the active document into a floating window, or puts it back.
    public func togglePictureInPicture() {
        guard let tab = activeTab else { return }
        togglePictureInPicture(for: tab.id)
    }

    func closePicture(_ id: UUID) {
        guard let index = pictures.firstIndex(where: { $0.id == id }) else { return }
        pictures.remove(at: index).close()
    }

    func closeAllPictures() {
        pictures.forEach { $0.close() }
        pictures.removeAll()
    }

    /// Brings the document back to its tab, opening one if it is gone.
    func returnPictureToTab(_ picture: PictureInPicture) {
        if let live = picture.liveTab {
            selectTab(live.id)
        } else if !picture.tab.isUntitled {
            openFile(picture.tab.fileURL, inNewTab: true)
        }
        closePicture(picture.id)
        NSApp.activate()
        coordinator.window(forSession: self)?.makeKeyAndOrderFront(nil)
    }
}
