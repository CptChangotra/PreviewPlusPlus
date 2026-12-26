import AppKit
import PreviewCore
import SwiftUI

/// Where a dragged tab would go if it were released now.
enum TabDragDestination: Equatable {
    case source
    case window(Int)
    case newWindow
}

extension TabStripDragMath {
    /// The strip is at the top edge, so a tab has to leave its window by a margin before it is pulled out.
    static let windowExitMargin: CGFloat = 36

    static func destination(pointer: CGPoint, sourceFrame: CGRect, windowUnderPointer: Int?) -> TabDragDestination {
        if sourceFrame.insetBy(dx: -windowExitMargin, dy: -windowExitMargin).contains(pointer) { return .source }
        return windowUnderPointer.map { .window($0) } ?? .newWindow
    }

    /// The entry a tab would arrive before. A split counts as one entry.
    static func insertionIndex(at x: CGFloat, entryFrames: [CGRect]) -> Int {
        entryFrames.filter { $0.midX < x }.count
    }
}

/// The state of a tab held outside its window.
struct OutsideTabDrag {
    weak var target: WorkspaceSessionController?
    /// Position in the target's tabs. Nil means last.
    var index: Int?
    var destination: TabDragDestination
    var point: NSPoint
}

extension TabStripDragController {
    /// Follows the pointer outside the source window. Returns false while it is inside.
    func updateOutsideDrag(screenPoint: NSPoint, window: NSWindow, session: WorkspaceSessionController, tab: TabState) -> Bool {
        let label = dragLabel
        let under = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: label?.windowNumber ?? 0)
        let target = session.coordinator.sessions.values.first { other in
            other !== session && session.coordinator.window(forSession: other)?.windowNumber == under
        }
        let destination = TabStripDragMath.destination(
            pointer: screenPoint, sourceFrame: window.frame, windowUnderPointer: target == nil ? nil : under
        )
        guard destination != .source else {
            endOutsideDrag()
            return false
        }

        var index: Int?
        var lineEntry: Int?
        if tab.kind != .graph, let target, let targetWindow = session.coordinator.window(forSession: target) {
            let controller = target.tabDragController
            let point = targetWindow.convertPoint(fromScreen: screenPoint)
            let entries = controller.liveEntries
            var entry = entries.count
            // On the strip the tab goes where it points. Anywhere else in the window it goes last, as it
            // does while the strip is not on screen, whatever it last reported.
            let inTitleBar = CGPoint(x: point.x, y: targetWindow.frame.height - point.y)
            let isOnStrip = target.titleBarRegionsBox.allRegions.contains {
                $0.kind == .tabViewport && $0.frame.contains(inTitleBar)
            }
            if controller.isStripInteractive, isOnStrip {
                entry = TabStripDragMath.insertionIndex(at: point.x, entryFrames: controller.restingEntryFrames().map(\.frame))
                index = entries.prefix(entry).reduce(0) { $0 + $1.tabIDs.count }
            }
            lineEntry = entry
        }
        if let previous = outsideDrag?.target, previous !== target { previous.tabDragController.setIncomingEntry(nil) }
        target?.tabDragController.setIncomingEntry(lineEntry)
        outsideDrag = OutsideTabDrag(target: target, index: index, destination: destination, point: screenPoint)
        showLabel(for: tab, at: screenPoint, in: window)
        return true
    }

    /// Takes away the label and the insertion line.
    func endOutsideDrag() {
        outsideDrag?.target?.tabDragController.setIncomingEntry(nil)
        outsideDrag = nil
        dragLabel?.orderOut(nil)
        dragLabel = nil
    }

    private func showLabel(for tab: TabState, at point: NSPoint, in window: NSWindow) {
        let isGraph = tab.kind == .graph
        let panel = dragLabel ?? {
            let view = NSHostingView(rootView: TabDragCapsule(
                title: isGraph ? "Graph stays in its workspace" : tab.title, symbol: tab.kind.systemImage
            ).padding(12))
            let panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: view.fittingSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            panel.appearance = window.effectiveAppearance
            panel.contentView = view
            dragLabel = panel
            return panel
        }()
        panel.setFrameOrigin(NSPoint(x: point.x - panel.frame.width / 2, y: point.y - panel.frame.height - 8))
        panel.orderFront(nil)
    }
}
