import AppKit
import PDFKit

/// Gives highlights, underlines, selected text and search hits their dark page colors.
///
/// PDFKit shows them as layers above the page tiles that multiply their color with what is below. On dark paper
/// that hides the mark and tints its text. Here they lighten with the dark palette's color instead, which leaves
/// white text white.
///
/// PDFKit adds these layers and sets their colors whenever it likes, without telling the view. So while pages are
/// dark, this looks at them once per run loop turn, just before Core Animation shows the changes. PDFKit keeps
/// layers for a few pages only, however long the document is.
@MainActor
final class PDFDarkHighlights {
    private static let multiply = "multiplyBlendMode"
    private static let lighten = "lightenBlendMode"
    private static var key: UInt8 = 0

    /// The color PDFKit gave a mark, and the one shown instead.
    private final class Colors {
        let paper: CGColor
        let dark: CGColor
        init(paper: CGColor, dark: CGColor) { self.paper = paper; self.dark = dark }
    }

    private weak var view: PDFView?
    private var observer: CFRunLoopObserver?

    init(view: PDFView) { self.view = view }

    var isRunning: Bool { observer != nil }

    func start() {
        guard observer == nil else { return }
        // Core Animation commits at 2,000,000.
        observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity([.beforeWaiting, .exit]).rawValue, true, 1_999_000
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update(isDark: true) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    func stop() {
        guard let observer else { return }
        CFRunLoopObserverInvalidate(observer)
        self.observer = nil
    }

    func update(isDark: Bool) {
        // Document, pages, content (-801), effects, one layer for each mark.
        for page in view?.documentView?.layer?.sublayers ?? [] {
            for content in page.sublayers ?? [] where content.zPosition == -801 {
                for effects in content.sublayers ?? [] {
                    for effect in effects.sublayers ?? [] {
                        Self.update(effect, isDark: isDark)
                        // Selections and search hits have one more layer in between.
                        effect.sublayers?.forEach { Self.update($0, isDark: isDark) }
                    }
                }
            }
        }
    }

    private static func update(_ layer: CALayer, isDark: Bool) {
        guard let filter = layer.compositingFilter as? String, filter == multiply || filter == lighten else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let wanted = isDark ? lighten : multiply
        if filter != wanted { layer.compositingFilter = wanted }
        for mark in layer.sublayers ?? [] {
            guard let color = mark.backgroundColor else { continue }
            let known = objc_getAssociatedObject(mark, &key) as? Colors
            if isDark {
                guard color != known?.dark, let original = NSColor(cgColor: color) else { continue }
                let dark = PDFPageAppearance.displayColor(original, usesDarkPages: true).cgColor
                objc_setAssociatedObject(mark, &key, Colors(paper: color, dark: dark), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                mark.backgroundColor = dark
            } else if let known {
                if color == known.dark { mark.backgroundColor = known.paper }
                objc_setAssociatedObject(mark, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }
}
