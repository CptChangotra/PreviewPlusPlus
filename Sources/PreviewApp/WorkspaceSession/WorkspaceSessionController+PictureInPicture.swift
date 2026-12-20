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
        case .image, .graph, .unsupported:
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
        panel.contentView = host
        panel.setFrame(frame, display: true)
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func close() {
        let closing = panel
        panel = nil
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

    func windowDidEndLiveResize(_ notification: Notification) {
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

extension WorkspaceSessionController {
    public var canShowPictureInPicture: Bool {
        guard let tab = activeTab, documentLoadErrors[tab.id] == nil else { return false }
        if tab.kind == .pdf { return pdfDocuments[tab.id]?.isLocked == false }
        return tab.kind != .graph && tab.kind != .unsupported
    }

    var activePicture: PictureInPicture? {
        guard let tab = activeTab else { return nil }
        return pictures.first { $0.liveTab?.id == tab.id }
    }

    public var isActiveDocumentInPicture: Bool { activePicture != nil }

    /// Lifts the active document into a floating window, or puts it back.
    public func togglePictureInPicture() {
        if let activePicture { return closePicture(activePicture.id) }
        guard canShowPictureInPicture, let tab = activeTab else { return }
        loadDocumentIfNeeded(for: tab.id)
        let picture = PictureInPicture(tab: tab, session: self)
        pictures.append(picture)
        picture.show()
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
