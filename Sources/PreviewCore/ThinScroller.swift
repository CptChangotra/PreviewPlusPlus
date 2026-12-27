import AppKit

/// A slim scroll bar for people whose Mac keeps scroll bars visible, which is the default with a mouse.
///
/// `NSScroller` has no width setting, and its stock drawing is cut off when its frame is made narrower,
/// so the always-visible style draws its own knob here. The overlay style is already slim and stays native.
public final class ThinScroller: NSScroller {
    public nonisolated static let width: CGFloat = 9
    /// How strongly the knob stands out from the page. The book reader's web page draws the same one.
    public nonisolated static func knobOpacity(isHovered: Bool, isHighContrast: Bool) -> Double {
        (isHovered ? 0.45 : 0.26) + (isHighContrast ? 0.25 : 0)
    }
    private static let inset: CGFloat = 2
    private static let shortestKnob: CGFloat = 28

    private var isHovered = false { didSet { if oldValue != isHovered { needsDisplay = true } } }

    public override class var isCompatibleWithOverlayScrollers: Bool { true }

    public override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        scrollerStyle == .legacy ? width : super.scrollerWidth(for: controlSize, scrollerStyle: scrollerStyle)
    }

    public override func rect(for part: NSScroller.Part) -> NSRect {
        guard scrollerStyle == .legacy else { return super.rect(for: part) }
        let vertical = bounds.height >= bounds.width
        let length = vertical ? bounds.height : bounds.width
        let track = length - Self.inset * 2
        guard track > 0, knobProportion < 1 else { return part == .knobSlot ? bounds : .zero }
        let knob = min(track, max(Self.shortestKnob, track * knobProportion))
        let start = Self.inset + (track - knob) * CGFloat(min(max(doubleValue, 0), 1))

        func span(_ from: CGFloat, _ size: CGFloat) -> NSRect {
            vertical
                ? NSRect(x: 0, y: from, width: bounds.width, height: max(0, size))
                : NSRect(x: from, y: 0, width: max(0, size), height: bounds.height)
        }
        switch part {
        case .knob: return span(start, knob)
        case .knobSlot: return bounds
        case .decrementPage: return span(0, start)
        case .incrementPage: return span(start + knob, length - start - knob)
        default: return .zero
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard scrollerStyle == .legacy else { return super.draw(dirtyRect) }
        // No track: the document's own colour shows through the gutter.
        drawKnob()
    }

    public override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        guard scrollerStyle != .legacy else { return }
        super.drawKnobSlot(in: slotRect, highlight: flag)
    }

    public override func drawKnob() {
        guard scrollerStyle == .legacy else { return super.drawKnob() }
        let vertical = bounds.height >= bounds.width
        let knob = rect(for: .knob).insetBy(dx: vertical ? Self.inset : 0, dy: vertical ? 0 : Self.inset)
        guard !knob.isEmpty else { return }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let color: NSColor = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
        color.withAlphaComponent(Self.knobOpacity(isHovered: isHovered, isHighContrast: contrast)).setFill()
        let radius = min(knob.width, knob.height) / 2
        NSBezierPath(roundedRect: knob, xRadius: radius, yRadius: radius).fill()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.userInfo?["thin"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["thin": true]
        ))
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
    }

    /// Puts slim scroll bars on every scroll view, including those that SwiftUI and PDFKit create themselves
    /// and offer no way to configure. Runs once, from app launch.
    @MainActor public static func installEverywhere() { _ = installation }

    private static let installation: Void = {
        guard let original = class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.tile)),
              let replacement = class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.thin_tile)) else { return }
        method_exchangeImplementations(original, replacement)
    }()
}

private extension NSScrollView {
    @objc func thin_tile() {
        // Only the stock class: scrollers with their own behaviour keep it.
        if let scroller = verticalScroller, type(of: scroller) == NSScroller.self { verticalScroller = thinCopy(of: scroller) }
        if let scroller = horizontalScroller, type(of: scroller) == NSScroller.self { horizontalScroller = thinCopy(of: scroller) }
        thin_tile()
    }

    func thinCopy(of scroller: NSScroller) -> ThinScroller {
        let thin = ThinScroller(frame: scroller.frame)
        thin.scrollerStyle = scroller.scrollerStyle
        thin.controlSize = scroller.controlSize
        thin.knobStyle = scroller.knobStyle
        thin.isHidden = scroller.isHidden
        thin.alphaValue = scroller.alphaValue
        return thin
    }
}
