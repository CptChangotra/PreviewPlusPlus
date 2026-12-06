import AppKit

/// Observes clicks on the native document view without consuming their events.
@MainActor
public final class DocumentClickMonitor {
    public var onClick: (() -> Void)?

    private weak var view: NSView?
    nonisolated(unsafe) private var monitor: Any?

    public init(view: NSView, onClick: (() -> Void)?) {
        self.view = view
        self.onClick = onClick
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func handle(_ event: NSEvent) -> NSEvent {
        guard event.type == .leftMouseDown, let view, let window = view.window,
              event.window === window, window.attachedSheet == nil,
              !view.isHiddenOrHasHiddenAncestor,
              view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }

        if let content = window.contentView {
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            if let hit = content.hitTest(point), hit !== view,
               !hit.isDescendant(of: view), !view.isDescendant(of: hit) {
                return event
            }
        }

        onClick?()
        return event
    }
}
