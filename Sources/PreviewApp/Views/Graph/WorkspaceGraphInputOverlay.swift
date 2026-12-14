import AppKit
import PreviewCore
import SwiftUI

struct GraphInteractionOverlay: NSViewRepresentable {
    let controller: WorkspaceGraphController
    let reduceMotion: Bool
    let onOpenNode: (GraphNode, Bool) -> Void
    let onPositionsNeedSave: () -> Void

    func makeNSView(context: Context) -> GraphInteractionNSView {
        let view = GraphInteractionNSView(frame: .zero)
        view.controller = controller
        view.reduceMotion = reduceMotion
        view.onOpenNode = onOpenNode
        view.onPositionsNeedSave = onPositionsNeedSave
        return view
    }

    func updateNSView(_ nsView: GraphInteractionNSView, context: Context) {
        nsView.controller = controller
        nsView.reduceMotion = reduceMotion
        nsView.onOpenNode = onOpenNode
        nsView.onPositionsNeedSave = onPositionsNeedSave
    }

    static func dismantleNSView(_ nsView: GraphInteractionNSView, coordinator: ()) {
        nsView.tearDown()
    }
}

@MainActor
final class GraphInteractionNSView: NSView {
    weak var controller: WorkspaceGraphController?
    var reduceMotion = false
    var onOpenNode: ((GraphNode, Bool) -> Void)?
    var onPositionsNeedSave: (() -> Void)?

    private var trackingArea: NSTrackingArea?
    nonisolated(unsafe) private var occlusionObserver: NSObjectProtocol?

    private var draggedNode: GraphNode?
    private var dragStartScreenPoint: CGPoint = .zero
    private var lastPanScreenPoint: CGPoint = .zero
    private var lastPanTimestamp: TimeInterval = 0
    private var panVelocity: CGSize = .zero
    private var recentZoomRate: CGFloat = 0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    deinit {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    func tearDown() {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        if let trackingArea {
            removeTrackingArea(trackingArea)
            self.trackingArea = nil
        }
        if draggedNode != nil {
            draggedNode = nil
            controller?.endNodeDrag(didMove: true)
        }
        controller?.updateCursorPosition(nil, reduceMotion: reduceMotion)
        controller?.setVisibility(viewVisible: false, occluded: true)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && draggedNode != nil {
            draggedNode = nil
            controller?.endNodeDrag(didMove: true)
        }
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        syncVisibility()
        guard let window else { return }
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncVisibility()
            }
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncVisibility()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncVisibility()
    }

    func syncVisibility() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let hasWindow = self.window != nil
            let viewVisible = hasWindow && !self.isHiddenOrHasHiddenAncestor
            let occluded = hasWindow ? !(self.window?.occlusionState.contains(.visible) ?? true) : false
            self.controller?.setVisibility(viewVisible: viewVisible, occluded: occluded)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        if draggedNode != nil && (NSEvent.pressedMouseButtons & 1) == 0 {
            draggedNode = nil
            controller?.endNodeDrag(didMove: true)
        }
        let pt = convert(event.locationInWindow, from: nil)
        guard let controller else { return }
        let hit = controller.hitTestNode(at: pt)
        controller.setHoveredNode(hit?.id, at: hit != nil ? pt : nil, reduceMotion: reduceMotion)
        controller.updateCursorPosition(pt, reduceMotion: reduceMotion)
        updateCursor(forHit: hit != nil)
    }

    override func mouseExited(with event: NSEvent) {
        if draggedNode != nil && (NSEvent.pressedMouseButtons & 1) == 0 {
            draggedNode = nil
            controller?.endNodeDrag(didMove: true)
        }
        controller?.setHoveredNode(nil, at: nil, reduceMotion: reduceMotion)
        controller?.updateCursorPosition(nil, reduceMotion: reduceMotion)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let hit = controller.hitTestNode(at: pt)

        if hit == nil {
            controller.clearSelection(reduceMotion: reduceMotion)
        }

        if event.clickCount == 2 && hit == nil {
            controller.fitGraphToCanvas(animated: !reduceMotion, reduceMotion: reduceMotion)
            return
        }

        if let hit {
            draggedNode = hit
            dragStartScreenPoint = pt
            controller.updateCursorPosition(pt, reduceMotion: reduceMotion)
            controller.beginNodeDrag(id: hit.id, at: pt, reduceMotion: reduceMotion)
            NSCursor.closedHand.set()
        } else {
            draggedNode = nil
            lastPanScreenPoint = pt
            lastPanTimestamp = event.timestamp
            panVelocity = .zero
            controller.updateCursorPosition(nil, reduceMotion: reduceMotion)
            controller.beginPan()
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if draggedNode != nil {
            controller.updateCursorPosition(pt, reduceMotion: reduceMotion)
            controller.updateNodeDrag(to: pt)
            NSCursor.closedHand.set()
        } else if controller.isPanning {
            let delta = CGSize(width: pt.x - lastPanScreenPoint.x, height: pt.y - lastPanScreenPoint.y)
            let dt = max(0.004, event.timestamp - lastPanTimestamp)
            let instVx = delta.width / dt
            let instVy = delta.height / dt
            panVelocity = CGSize(
                width: panVelocity.width * 0.45 + instVx * 0.55,
                height: panVelocity.height * 0.45 + instVy * 0.55
            )
            lastPanScreenPoint = pt
            lastPanTimestamp = event.timestamp
            controller.pan(by: delta)
            NSCursor.closedHand.set()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let controller else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let node = draggedNode {
            let moved = hypot(pt.x - dragStartScreenPoint.x, pt.y - dragStartScreenPoint.y) >= 4.0
            controller.endNodeDrag(didMove: moved)
            draggedNode = nil
            if !moved {
                let isCmd = event.modifierFlags.contains(.command)
                onOpenNode?(node, isCmd)
            } else {
                onPositionsNeedSave?()
            }
        } else if controller.isPanning {
            let age = event.timestamp - lastPanTimestamp
            let releaseVel = age < 0.08 ? panVelocity : .zero
            controller.endPan(velocity: releaseVel, reduceMotion: reduceMotion)
        }
        controller.updateCursorPosition(pt, reduceMotion: reduceMotion)
        updateCursor(at: pt)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let controller else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            let deltaY = max(-40.0, min(40.0, event.scrollingDeltaY * scale))
            guard deltaY != 0 else {
                if event.phase.contains(.ended) && abs(recentZoomRate) > 0.05 {
                    controller.zoom(by: 1.0, around: pt, addInertiaVelocity: recentZoomRate, reduceMotion: reduceMotion)
                    recentZoomRate = 0
                }
                return
            }
            let logStep = deltaY * 0.012
            let factor = exp(logStep)
            recentZoomRate = logStep * 18.0
            let inertia = event.phase.contains(.ended) || event.momentumPhase.contains(.began) ? recentZoomRate : 0
            controller.zoom(by: factor, around: pt, addInertiaVelocity: inertia, reduceMotion: reduceMotion)
        } else {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
            let delta = CGSize(width: event.scrollingDeltaX * scale, height: event.scrollingDeltaY * scale)
            controller.pan(by: delta)
        }
    }

    override func magnify(with event: NSEvent) {
        guard let controller else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let factor = max(0.25, 1.0 + event.magnification)
        let logRate = log(factor) * 16.0
        let inertia = event.phase.contains(.ended) ? logRate : 0
        controller.zoom(by: factor, around: pt, addInertiaVelocity: inertia, reduceMotion: reduceMotion)
    }

    private func updateCursor(at pt: CGPoint) {
        guard let controller else {
            NSCursor.arrow.set()
            return
        }
        if draggedNode != nil || controller.isPanning {
            NSCursor.closedHand.set()
            return
        }
        let hit = controller.hitTestNode(at: pt)
        controller.setHoveredNode(hit?.id, at: hit != nil ? pt : nil, reduceMotion: reduceMotion)
        updateCursor(forHit: hit != nil)
    }

    private func updateCursor(forHit isOverNode: Bool) {
        if isOverNode {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }
}
