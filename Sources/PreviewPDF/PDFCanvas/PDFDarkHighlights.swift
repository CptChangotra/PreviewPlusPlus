import AppKit
import PDFKit

/// Gives highlights their dark page colors.
///
/// PDFKit shows highlights as layers above the page tiles that multiply their color with what is below. On dark
/// paper that hides the highlight and tints its text. Here they lighten with the dark palette's color instead,
/// which leaves white text white.
@MainActor
enum PDFDarkHighlights {
    private static let multiply = "multiplyBlendMode"
    private static let lighten = "lightenBlendMode"
    private static var key: UInt8 = 0

    /// Remembers the color PDFKit gave a mark, and watches for the next one: PDFKit sets it again after a document
    /// is reattached or a highlight changes color, without telling the view.
    @MainActor
    private final class Mark {
        weak var layer: CALayer?
        var isDark = false
        var paperColor: CGColor?
        var darkColor: CGColor?
        var observation: NSKeyValueObservation?

        init(_ layer: CALayer) { self.layer = layer }

        func apply() {
            guard let layer, let color = layer.backgroundColor else { return }
            if color != darkColor { paperColor = color }
            guard let paperColor else { return }
            darkColor = isDark ? NSColor(cgColor: paperColor).map {
                PDFPageAppearance.displayColor($0, usesDarkPages: true).cgColor
            } : nil
            let shown = darkColor ?? paperColor
            guard shown != color else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.backgroundColor = shown
            CATransaction.commit()
        }
    }

    static func update(in pageLayer: CALayer, isDark: Bool) {
        // Page layer, content (-801), effects, one layer for each highlight, its marks.
        let content = pageLayer.sublayers?.filter { $0.zPosition == -801 } ?? []
        for highlight in content.flatMap({ $0.sublayers ?? [] }).flatMap({ $0.sublayers ?? [] }) {
            guard let filter = highlight.compositingFilter as? String, filter == multiply || filter == lighten else { continue }
            let wanted = isDark ? lighten : multiply
            if filter != wanted { highlight.compositingFilter = wanted }
            for layer in highlight.sublayers ?? [] { update(layer, isDark: isDark) }
        }
    }

    private static func update(_ layer: CALayer, isDark: Bool) {
        let mark: Mark
        if let existing = objc_getAssociatedObject(layer, &key) as? Mark {
            mark = existing
        } else {
            guard isDark else { return }
            mark = Mark(layer)
            objc_setAssociatedObject(layer, &key, mark, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            mark.observation = layer.observe(\.backgroundColor) { [weak mark] _, _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated { mark?.apply() }
            }
        }
        mark.isDark = isDark
        mark.apply()
    }
}
