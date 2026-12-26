import AppKit
import PreviewCore

/// Holds a document's old look while macOS switches between light and dark, then wipes it away.
/// The app reports the new appearance before its views are drawn again, so a picture taken as the
/// change arrives still shows the old one.
@MainActor
final class SystemAppearanceWave {
    /// Time for the view to draw its new look behind the picture.
    static let redrawDelay: Duration = .milliseconds(80)

    private weak var view: NSView?
    private var observation: NSKeyValueObservation?
    private(set) var cover: NSView?
    private var wasDark = false
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private final class Cover: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    init(over view: NSView) {
        self.view = view
        observation = NSApplication.shared.observe(\.effectiveAppearance, options: [.prior]) { [weak self] _, change in
            let isPrior = change.isPrior
            MainActor.assumeIsolated {
                if isPrior { self?.takePicture() } else { self?.reveal() }
            }
        }
    }

    private var isDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func takePicture() {
        remove()
        guard !reducesMotion(), let view, view.window != nil, !view.isHiddenOrHasHiddenAncestor,
              !view.bounds.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        let cover = Cover(frame: view.bounds)
        cover.autoresizingMask = [.width, .height]
        cover.imageScaling = .scaleAxesIndependently
        cover.image = image
        cover.wantsLayer = true
        view.addSubview(cover)
        self.cover = cover
        wasDark = isDark
    }

    private func reveal() {
        guard let cover else { return }
        // A change that keeps the page as light or as dark as it was, such as raised contrast, shows at once.
        guard isDark != wasDark else { return remove() }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.redrawDelay)
            guard let self, self.cover === cover, let layer = cover.layer else { return }
            AppearanceSweep.wipe(layer) { [weak self] in
                if self?.cover === cover { self?.remove() }
            }
        }
    }

    func remove() {
        cover?.removeFromSuperview()
        cover = nil
    }
}
