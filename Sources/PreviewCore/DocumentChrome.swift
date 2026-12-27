import AppKit
import SwiftUI

extension EnvironmentValues {
    /// Height of the controls floating over the top of a document. Documents fill the whole canvas,
    /// rest below this line, and scroll underneath it.
    @Entry public var documentTopInset: CGFloat = 0

    /// The document is in the small floating window, which has no room for counts and settings.
    @Entry public var isPictureInPicture = false
}

extension NSScrollView {
    private static var holdsScrollUntil = ContinuousClock.now

    /// Call when chrome is about to come or go. The pane's top edge then moves along with the inset,
    /// so AppKit's habit of keeping the same line below the controls would move the text twice as far.
    public static func holdScrollPositionThroughInsetChanges() {
        holdsScrollUntil = .now + .milliseconds(500)
    }

    /// Reserves room for floating controls, keeping a document that is scrolled to its top there.
    public func setDocumentTopInset(_ inset: CGFloat) {
        guard automaticallyAdjustsContentInsets || contentInsets.top != inset else { return }
        let wasAtTop = abs(contentView.bounds.minY - topOrigin.y) < 1
        let origin = contentView.bounds.origin
        automaticallyAdjustsContentInsets = false
        contentInsets.top = inset
        guard wasAtTop || .now < Self.holdsScrollUntil else { return }
        contentView.scroll(to: wasAtTop ? topOrigin : origin)
        reflectScrolledClipView(contentView)
    }

    /// Scrolls at once, without animating, and stops at either end of the document.
    public func scrollDown(by distance: CGFloat) {
        let clip = contentView
        let isFlipped = documentView?.isFlipped ?? true
        // A zoomed document counts in units of its own.
        let length = clip.convert(CGSize(width: 0, height: distance), from: self).height
        let step = abs(length) * (distance < 0 ? -1 : 1) * (isFlipped ? 1 : -1)
        // Only the two ends are asked for. On macOS 26 PDFKit pulls anything near a page's top back to it.
        let ends = [-1_000_000, 1_000_000].map {
            clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: $0), size: clip.bounds.size)).minY
        }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(clip.bounds.minY + step, ends[0]), ends[1])))
        reflectScrolledClipView(clip)
    }

    /// The clip origin that shows the start of the document, with any content inset above it.
    public var topOrigin: NSPoint {
        let clip = contentView
        let isFlipped = documentView?.isFlipped ?? true
        let far: CGFloat = isFlipped ? -1_000_000 : 1_000_000
        return clip.constrainBoundsRect(CGRect(origin: CGPoint(x: clip.bounds.minX, y: far), size: clip.bounds.size)).origin
    }
}

/// One Liquid Glass capsule for every document toolbar control, so they read as a set.
/// The hairline keeps the capsule visible on a plain document background, where glass has nothing to refract.
public struct ToolbarGlassPill: ViewModifier {
    public nonisolated static let height: CGFloat = 26

    public nonisolated static let hairline = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let alpha: CGFloat = highContrast ? 0.30 : (isDark ? 0.12 : 0.10)
        return isDark
            ? NSColor(calibratedWhite: 1.0, alpha: alpha)
            : NSColor(calibratedWhite: 0.0, alpha: alpha)
    })

    public init() {}

    public func body(content: Content) -> some View {
        content
            .frame(height: Self.height)
            .contentShape(Capsule())
            .glassEffect(.regular.tint(Color.primary.opacity(0.05)).interactive(), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Self.hairline, lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

/// The reading theme as the app shell needs it: an EPUB's tab and pills take on the page's colour.
extension EPUBThemePalette {
    public var background: Color { Color(epubHex: backgroundHex) }
    public var colorScheme: ColorScheme { isDark ? .dark : .light }
}

extension Color {
    public init(epubHex: String) {
        let cleaned = epubHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}
