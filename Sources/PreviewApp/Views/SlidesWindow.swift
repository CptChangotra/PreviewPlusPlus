import AppKit
import PreviewMarkdown

/// Presents a note over the whole screen. Covering the screen instead of entering macOS full screen
/// starts and ends at once, and also works over a window that is in full screen itself.
final class SlidesWindow: NSWindow {
    let slides: MarkdownSlidesView
    private let onEnd: () -> Void
    private var hasEnded = false

    init(slides: MarkdownSlidesView, title: String, screen: NSScreen?, onEnd: @escaping () -> Void) {
        self.slides = slides
        self.onEnd = onEnd
        let frame = (screen ?? .main)?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        isRestorable = false
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        animationBehavior = .none
        slides.frame = NSRect(origin: .zero, size: frame.size)
        slides.autoresizingMask = [.width, .height]
        contentView = slides
        slides.onClick = { [weak self] in self.map { $0.slides.show($0.slides.index + 1) } }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present() {
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        makeKeyAndOrderFront(nil)
    }

    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        NSApp.presentationOptions = []
        orderOut(nil)
        // Ends its web view and players.
        contentView = nil
        close()
        onEnd()
    }

    override func resignKey() {
        super.resignKey()
        // Behind another app, the menu bar and Dock belong to that app again.
        NSApp.presentationOptions = []
    }

    override func becomeKey() {
        super.becomeKey()
        if !hasEnded { NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock] }
    }

    /// Before the slide sees the key, as a clicked video or PDF would keep the arrows for itself.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handle(event) { return }
        super.sendEvent(event)
    }

    func handle(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers == "w" {
            end()
            return true
        }
        guard modifiers.isEmpty || modifiers == .shift else { return false }
        switch event.specialKey {
        case .rightArrow, .downArrow, .pageDown, .carriageReturn, .enter: slides.show(slides.index + 1)
        case .leftArrow, .upArrow, .pageUp, .delete: slides.show(slides.index - 1)
        case .home: slides.show(0)
        case .end: slides.show(slides.count - 1)
        default:
            switch event.charactersIgnoringModifiers {
            case " ": slides.show(slides.index + (modifiers == .shift ? -1 : 1))
            case "\u{1b}": end()
            default: return false
            }
        }
        return true
    }
}

extension WorkspaceSessionController {
    func startSlides() {
        guard slidesWindow == nil, let slides = makeSlides(), let tab = activeTab else { return }
        let window = SlidesWindow(slides: slides, title: tab.title, screen: coordinator.window(forSession: self)?.screen) { [weak self] in
            guard let self else { return }
            slidesWindow = nil
            coordinator.window(forSession: self)?.makeKeyAndOrderFront(nil)
        }
        slidesWindow = window
        window.present()
    }

    func makeSlides() -> MarkdownSlidesView? {
        guard let tab = activeTab, tab.kind == .markdown, let text = markdownTexts[tab.id] else { return nil }
        let slides = MarkdownSlidesView(
            markdown: text, title: tab.title,
            context: MarkdownHTMLRenderContext(
                baseDirectoryURL: tab.isUntitled ? nil : tab.fileURL.deletingLastPathComponent(),
                workspaceRootURL: contentRoot(for: tab),
                isInsideWorkspace: isTabInsideWorkspace(tab),
                loadRemoteImages: shouldLoadRemoteMarkdownContent(for: tab.id),
                contentWidth: .fullWidth,
                renderHTML: coordinator.appSettings.renderHTMLInMarkdown,
                resolveImageURL: makeMarkdownImageResolver(for: tab.id),
                resolveLinkMeta: makeMarkdownLinkMetaResolver(for: tab.id)
            ),
            imageRoots: allowedMarkdownImageRoots(for: tab.id)
        )
        guard slides.count > 0 else {
            showStatus("This note is empty, so there is nothing to present.")
            return nil
        }
        return slides
    }
}
