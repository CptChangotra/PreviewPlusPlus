import AppKit
import PreviewCore

/// A picture of the page as it was, laid over the reader and wiped away from top to bottom, so a
/// change between light and dark reading styles comes on the way dark PDF pages do. WebKit repaints
/// in its own time, so the new style is only uncovered once it has been drawn.
@MainActor
final class EPUBPageWave {
    /// How long the old look stays if the page never says it has drawn the new one.
    static let deadline: Duration = .milliseconds(400)

    let cover: NSView
    private var isRevealing = false

    private final class Cover: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    init(over view: NSView, picture: NSImage?, background: NSColor) {
        let cover = Cover(frame: view.bounds)
        cover.autoresizingMask = [.width, .height]
        cover.wantsLayer = true
        // The page's own background shows through a picture that has none.
        cover.layer?.backgroundColor = background.cgColor
        if let picture {
            let image = NSImageView(frame: cover.bounds)
            image.autoresizingMask = [.width, .height]
            image.imageScaling = .scaleAxesIndependently
            image.image = picture
            cover.addSubview(image)
        }
        view.addSubview(cover)
        self.cover = cover
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.deadline)
            self?.reveal()
        }
    }

    func reveal() {
        guard !isRevealing, let layer = cover.layer, cover.superview != nil else { return }
        isRevealing = true
        AppearanceSweep.wipe(layer) { [weak self] in self?.remove() }
    }

    func remove() {
        cover.removeFromSuperview()
    }
}
