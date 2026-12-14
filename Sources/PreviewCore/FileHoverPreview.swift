import AppKit
import Quartz
import SwiftUI

/// A Quick Look popover that leaves keyboard focus in the document.
@MainActor
public final class FileHoverPreview {
    private var popover: NSPopover?
    private var url: URL?

    public init() {}

    public func show(_ file: URL, relativeTo rect: CGRect, in anchor: NSView) {
        guard url != file || popover?.isShown != true, anchor.window != nil else { return }
        dismiss()
        guard let preview = QLPreviewView(frame: CGRect(x: 0, y: 0, width: 420, height: 330), style: .normal) else {
            return
        }
        preview.autostarts = true
        preview.previewItem = file as NSURL
        let controller = NSViewController()
        controller.view = preview
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = controller
        popover.contentSize = preview.frame.size
        popover.animates = false
        self.popover = popover
        url = file
        popover.show(relativeTo: rect, of: anchor, preferredEdge: .maxX)
    }

    public func dismiss() {
        popover?.close()
        popover = nil
        url = nil
    }
}

public struct CommandFileHoverPreview: ViewModifier {
    let url: URL
    @State private var anchor: NSView?
    @State private var preview = FileHoverPreview()
    @State private var monitor: Any?
    @State private var hover = false

    public init(url: URL) { self.url = url }

    public func body(content: Content) -> some View {
        content
            .background(HoverPreviewAnchor { anchor = $0 }.allowsHitTesting(false))
            .onHover { inside in
                hover = inside
                if inside {
                    update(NSEvent.modifierFlags)
                    if let existing = monitor {
                        NSEvent.removeMonitor(existing)
                        monitor = nil
                    }
                    monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                        update(event.modifierFlags)
                        return event
                    }
                } else {
                    stop()
                }
            }
            .onDisappear { stop() }
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        if hover, flags.contains(.command), let anchor {
            preview.show(url, relativeTo: anchor.bounds, in: anchor)
        } else {
            preview.dismiss()
        }
    }

    private func stop() {
        preview.dismiss()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hover = false
    }
}

private struct HoverPreviewAnchor: NSViewRepresentable {
    let mounted: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { mounted(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
