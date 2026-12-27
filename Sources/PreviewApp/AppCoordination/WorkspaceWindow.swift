import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

@MainActor
final class WorkspaceWindow: NSWindow, NSWindowDelegate {
    weak var session: WorkspaceSessionController?
    var onFullScreenTransitionFailed: (() -> Void)?
    /// The title bar was laid out again: its title, edited dot, file or style changed.
    var onTitleBarChanged: (() -> Void)?
    var onLayoutCompleted: (() -> Void)?
    private var consumesTextBoxDismissal = false
    private var titleBarDrag: (mouse: NSPoint, origin: NSPoint)?

    /// Focus Mode fades the window buttons away with the tab strip. They end up `isHidden`, which is
    /// what places them and answers clicks, not just transparent.
    var hidesWindowButtons = false {
        didSet {
            guard hidesWindowButtons != oldValue else { return }
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { standardWindowButton($0) }
            let hides = hidesWindowButtons
            if !hides { buttons.forEach { $0.isHidden = false } }
            NSAnimationContext.runAnimationGroup { context in
                let isInstant = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !isVisible
                context.duration = isInstant ? 0 : 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                buttons.forEach { $0.animator().alphaValue = hides ? 0 : 1 }
            } completionHandler: { [weak self] in
                // The pointer may have come back in the meantime, so check the current state.
                MainActor.assumeIsolated {
                    if self?.hidesWindowButtons == true { buttons.forEach { $0.isHidden = true } }
                }
            }
            if !hides { onTitleBarChanged?() }
        }
    }

    override var title: String {
        didSet {
            guard title != oldValue else { return }
            onTitleBarChanged?()
        }
    }

    // AppKit puts the traffic lights back where it wants them after each of these, without reporting every button it moves.
    override var isDocumentEdited: Bool {
        didSet { onTitleBarChanged?() }
    }

    override var representedURL: URL? {
        didSet { onTitleBarChanged?() }
    }

    override var styleMask: NSWindow.StyleMask {
        didSet { onTitleBarChanged?() }
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        onLayoutCompleted?()
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            titleBarDrag = nil
            consumesTextBoxDismissal = false
            let point = NSPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if handleTextBoxClickAway(event, workspacePoint: point) {
                consumesTextBoxDismissal = true
                return
            }
            if attachedSheet == nil, !isPointInTrafficLights(event.locationInWindow) {
                if !styleMask.contains(.fullScreen),
                   !event.modifierFlags.contains(.control),
                   let session,
                   session.tabDragController.handleMouseDown(
                       atTitleBarPoint: point,
                       screenPoint: NSEvent.mouseLocation,
                       window: self,
                       session: session
                   ) {
                    makeKeyAndOrderFront(nil)
                    return
                }
                if event.clickCount == 1, !styleMask.contains(.fullScreen),
                   session?.canDragWindow(at: point) == true {
                    titleBarDrag = (convertPoint(toScreen: event.locationInWindow), frame.origin)
                    makeKeyAndOrderFront(nil)
                    return
                }
            }
        case .rightMouseDown, .otherMouseDown:
            let point = NSPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            _ = handleTextBoxClickAway(event, workspacePoint: point)
        case .leftMouseDragged:
            if consumesTextBoxDismissal { return }
            if let session, session.tabDragController.isTrackingMouse {
                session.tabDragController.handleMouseDragged(
                    screenPoint: NSEvent.mouseLocation,
                    window: self,
                    session: session
                )
                return
            }
            if let drag = titleBarDrag {
                let point = convertPoint(toScreen: event.locationInWindow)
                setFrameOrigin(NSPoint(x: drag.origin.x + point.x - drag.mouse.x,
                                       y: drag.origin.y + point.y - drag.mouse.y))
                return
            }
        case .leftMouseUp:
            if consumesTextBoxDismissal {
                consumesTextBoxDismissal = false
                return
            }
            if let session, session.tabDragController.isTrackingMouse {
                session.tabDragController.handleMouseUp(session: session)
                return
            }
            if titleBarDrag != nil {
                titleBarDrag = nil
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func handleTextBoxClickAway(_ event: NSEvent, workspacePoint: NSPoint) -> Bool {
        guard let session, !session.textBoxInspectorFrame.contains(workspacePoint) else { return false }
        let editing = session.activeFreeTextSession
        let selection = session.textBoxController.selection
        guard editing != nil || selection != nil else { return false }

        let canvas = pdfCanvas(at: event.locationInWindow)
        if let editing {
            if let canvas, canvas.document === editing.page.document,
               canvas.isTextBoxEditingControl(atWindowPoint: event.locationInWindow) { return false }
            session.dismissTextBoxSelection()
            canvas?.dismissTextBoxInput()
            return canvas != nil && event.type == .leftMouseDown
        }

        if let canvas, let tabID = selection?.tabID,
           let document = session.pdfDocuments[tabID], canvas.document === document {
            return canvas.dismissTextBoxSelectionOnClick(event)
        }
        session.textBoxController.clearSelection()
        return false
    }

    private func pdfCanvas(at point: NSPoint) -> InteractivePDFView? {
        guard let contentView else { return nil }
        let local = contentView.superview?.convert(point, from: nil) ?? point
        var view = contentView.hitTest(local)
        while let current = view {
            if current is NSScroller { return nil }
            if let canvas = current as? InteractivePDFView { return canvas }
            view = current.superview
        }
        return nil
    }

    func isPointInTrafficLights(_ point: NSPoint) -> Bool {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains { type in
            guard let button = standardWindowButton(type), button.window === self, !button.isHiddenOrHasHiddenAncestor else {
                return false
            }
            return button.bounds.contains(button.convert(point, from: nil))
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session?.textBoxController.cancelEditing()
        return session?.flushAutosaves() ?? true
    }

    func windowDidResignKey(_ notification: Notification) {
        // Utility panels can become key while their target document remains main.
        if !isMainWindow || !NSApp.isActive { session?.dismissTextBoxSelection() }
        _ = session?.flushAutosaves()
    }

    func windowDidResignMain(_ notification: Notification) {
        session?.dismissTextBoxSelection()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        onFullScreenTransitionFailed?()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        onFullScreenTransitionFailed?()
    }
}
