import AppKit
import Combine
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct SplitPaneResizeDivider: View {
    @Environment(\.chromeTint) private var chromeTint
    /// Called with the distance from where the drag began.
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void = {}

    @State var isActive = false

    var body: some View {
        // The layout leaves one point between panes. Anything wider would push the outer panes off the
        // edges, more with every pane, so the line and its handle lie over the panes instead.
        Color.primary.opacity(0.08)
            .frame(width: SplitPaneLayoutCalculator.defaultDividerWidth)
            .frame(maxHeight: .infinity)
            .overlay {
                if isActive { chromeTint.opacity(0.60).frame(width: 2).allowsHitTesting(false) }
            }
            .overlay {
                ResizeCursorDragHandle(onActiveChanged: { isActive = $0 }, onDrag: onDrag, onEnded: onEnded)
                    .frame(width: 7)
                    .frame(maxHeight: .infinity)
            }
            .zIndex(50)
    }
}

struct PaneResizeDivider: View {
    @Environment(\.chromeTint) private var chromeTint
    var width: CGFloat = AppGlassLayout.islandGap
    let isLeading: Bool
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void

    @State var isActive = false

    var body: some View {
        ZStack {
            if isActive {
                Capsule()
                    .fill(chromeTint.opacity(0.65))
                    .frame(width: 2.5, height: 36)
                    .allowsHitTesting(false)
            }
            ResizeCursorDragHandle(
                onActiveChanged: { isActive = $0 },
                onDrag: onDrag,
                onEnded: onEnded
            )
            .frame(width: width)
            .frame(maxHeight: .infinity)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .zIndex(50)
    }
}

/// Native AppKit drag handle that registers real cursor rects on hover and disables
/// competing window cursor rects while dragging so `NSCursor.resizeLeftRight` stays locked.
private struct ResizeCursorDragHandle: NSViewRepresentable {
    var onActiveChanged: (Bool) -> Void
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void

    func makeNSView(context: Context) -> ResizeDragNSView {
        let view = ResizeDragNSView()
        view.onActiveChanged = onActiveChanged
        view.onDrag = onDrag
        view.onEnded = onEnded
        return view
    }

    func updateNSView(_ nsView: ResizeDragNSView, context: Context) {
        nsView.onActiveChanged = onActiveChanged
        nsView.onDrag = onDrag
        nsView.onEnded = onEnded
    }

    final class ResizeDragNSView: NSView {
        var onActiveChanged: ((Bool) -> Void)?
        var onDrag: ((CGFloat) -> Void)?
        var onEnded: (() -> Void)?
        private var trackingArea: NSTrackingArea?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.invalidateCursorRects(for: self)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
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

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
            onActiveChanged?(true)
        }

        override func mouseMoved(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseExited(with event: NSEvent) {
            onActiveChanged?(false)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startX = NSEvent.mouseLocation.x
            onActiveChanged?(true)
            NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeWillStart, object: window)
            window.disableCursorRects()
            NSCursor.resizeLeftRight.push()
            NSCursor.resizeLeftRight.set()

            while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                NSCursor.resizeLeftRight.set()
                let delta = NSEvent.mouseLocation.x - startX
                if nextEvent.type == .leftMouseDragged {
                    onDrag?(delta)
                } else if nextEvent.type == .leftMouseUp {
                    onDrag?(delta)
                    break
                }
            }

            NSCursor.pop()
            window.enableCursorRects()
            window.resetCursorRects()
            onActiveChanged?(false)
            onEnded?()
            NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeDidEnd, object: window)
        }
    }
}
