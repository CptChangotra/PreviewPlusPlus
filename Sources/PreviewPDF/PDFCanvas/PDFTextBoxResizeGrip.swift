import AppKit
import PDFKit

enum PDFTextBoxResizeHandle: CaseIterable {
    case left, right, bottomRight

    func position(in bounds: CGRect) -> CGPoint {
        switch self {
        case .left: CGPoint(x: bounds.minX, y: bounds.midY)
        case .right: CGPoint(x: bounds.maxX, y: bounds.midY)
        case .bottomRight: CGPoint(x: bounds.maxX, y: bounds.minY)
        }
    }

    func resizedBounds(_ original: CGRect, delta: CGPoint, within page: CGRect) -> CGRect {
        let minWidth = min(50, original.width)
        let minHeight = min(24, original.height)
        let left = self == .left ? max(page.minX, min(original.maxX - minWidth, original.minX + delta.x)) : original.minX
        let right = self == .left ? original.maxX : min(page.maxX, max(original.minX + minWidth, original.maxX + delta.x))
        let bottom = self == .bottomRight
            ? max(page.minY, min(original.maxY - minHeight, original.minY + delta.y))
            : original.minY
        return CGRect(x: left, y: bottom, width: right - left, height: original.maxY - bottom)
    }
}

final class PDFTextBoxResizeGrip: NSView {
    let handle: PDFTextBoxResizeHandle
    var onMouseDown: ((NSEvent) -> Void)?
    var onMouseDragged: ((NSEvent) -> Void)?
    var onMouseUp: ((NSEvent) -> Void)?
    private var trackingArea: NSTrackingArea?

    private var cursor: NSCursor {
        handle == .bottomRight ? .crosshair : .resizeLeftRight
    }

    init(handle: PDFTextBoxResizeHandle) {
        self.handle = handle
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: cursor)
    }

    func setResizeCursor() { cursor.set() }

    override func cursorUpdate(with event: NSEvent) { setResizeCursor() }
    override func mouseEntered(with event: NSEvent) { setResizeCursor() }
    override func mouseMoved(with event: NSEvent) { setResizeCursor() }

    override func mouseDown(with event: NSEvent) { onMouseDown?(event) }
    override func mouseDragged(with event: NSEvent) { onMouseDragged?(event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(event) }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        NSColor.controlAccentColor.setFill()
        dot.fill()
        NSColor.white.setStroke()
        dot.lineWidth = 1
        dot.stroke()
    }
}
