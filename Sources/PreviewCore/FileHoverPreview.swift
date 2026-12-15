import AppKit
import PDFKit
import Quartz
import QuartzCore
import SwiftUI

public enum HoverPreviewZone: Equatable, Sendable {
    case onAnchor
    case inBuffer
    case onPreview
    case outside
}

/// A hover preview popover powered by Preview++'s native document engines
/// that leaves keyboard focus in the document and maintains a continuous tracking zone.
@MainActor
public final class FileHoverPreview {
    private static weak var activeInstance: FileHoverPreview?
    private static var registeredRenderers: [DocumentKind: @MainActor (URL, CGRect) -> NSView?] = [:]
    private static let defaultPreviewSize = CGSize(width: 420, height: 330)

    private var popover: NSPopover?
    private var url: URL?
    private weak var anchorView: NSView?
    private var anchorRect: CGRect = .zero
    private weak var containerView: HoverPreviewContainerView?
    private var hasEnteredPreview = false
    nonisolated(unsafe) private var eventMonitor: Any?
    nonisolated(unsafe) private var resignObserver: NSObjectProtocol?

    public init() {}

    public static func registerRenderer(
        for kind: DocumentKind,
        _ builder: @escaping @MainActor (URL, CGRect) -> NSView?
    ) {
        registeredRenderers[kind] = builder
    }

    deinit {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
    }

    public static var preferredAnimationDuration: TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
    }

    public static func makePreviewContentView(for file: URL, frame: CGRect) -> NSView? {
        let kind = DocumentKind.detect(for: file)
        if let registered = registeredRenderers[kind], let view = registered(file, frame) {
            return view
        }
        switch kind {
        case .pdf:
            if let pdf = makePDFPreviewView(for: file, frame: frame) {
                return pdf
            }
        case .image:
            if let image = makeImagePreviewView(for: file, frame: frame) {
                return image
            }
        case .markdown:
            if let text = makePlainTextPreviewView(for: file, frame: frame) {
                return text
            }
        case .epub, .graph, .unsupported:
            break
        }
        guard let ql = QLPreviewView(frame: frame, style: .normal) else {
            return nil
        }
        ql.autostarts = true
        ql.previewItem = file as NSURL
        return ql
    }

    private static func makePDFPreviewView(for file: URL, frame: CGRect) -> NSView? {
        guard let document = PDFDocument(url: file) else { return nil }
        let pdfView = PDFView(frame: frame)
        pdfView.document = document
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.autoScales = true
        pdfView.backgroundColor = .clear
        return pdfView
    }

    private static func makeImagePreviewView(for file: URL, frame: CGRect) -> NSView? {
        guard let image = NSImage(contentsOf: file) else { return nil }
        let imageView = NSImageView(frame: frame)
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyDown
        imageView.animates = true
        return imageView
    }

    private static func makePlainTextPreviewView(for file: URL, frame: CGRect) -> NSView? {
        guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let excerpt = raw.count > 16_000 ? String(raw.prefix(16_000)) : raw
        let scrollView = NSScrollView(frame: frame)
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        let textView = NSTextView(frame: CGRect(origin: .zero, size: frame.size))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.string = excerpt
        scrollView.documentView = textView
        return scrollView
    }

    public func show(_ file: URL, relativeTo rect: CGRect, in anchor: NSView) {
        guard url != file || popover?.isShown != true, anchor.window != nil else { return }
        if let active = Self.activeInstance, active !== self {
            active.dismiss(animated: false)
        }
        dismiss(animated: false)
        let previewFrame = CGRect(origin: .zero, size: Self.defaultPreviewSize)
        guard let preview = Self.makePreviewContentView(for: file, frame: previewFrame) else {
            return
        }

        let container = HoverPreviewContainerView(frame: previewFrame)
        preview.frame = container.bounds
        preview.autoresizingMask = [.width, .height]
        container.addSubview(preview)
        container.onPointerEvent = { [weak self] modifiers in
            self?.reevaluateTrackingZone(modifiers: modifiers)
        }

        let duration = Self.preferredAnimationDuration
        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = controller
        popover.contentSize = previewFrame.size
        popover.animates = duration > 0

        self.popover = popover
        self.url = file
        self.anchorView = anchor
        self.anchorRect = rect
        self.containerView = container
        self.hasEnteredPreview = false
        Self.activeInstance = self

        installTrackingMonitors()
        popover.show(relativeTo: rect, of: anchor, preferredEdge: .maxX)
        animateAppearance(container: container, duration: duration)
        reevaluateTrackingZone()
    }

    public func dismiss(animated: Bool = true) {
        removeTrackingMonitors()
        if let popover {
            popover.animates = animated && Self.preferredAnimationDuration > 0
            popover.close()
        }
        popover = nil
        containerView = nil
        anchorView = nil
        anchorRect = .zero
        url = nil
        hasEnteredPreview = false
        if Self.activeInstance === self {
            Self.activeInstance = nil
        }
    }

    private func animateAppearance(container: NSView, duration: TimeInterval) {
        guard duration > 0, let popoverWindow = container.window else { return }
        popoverWindow.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.0)
            popoverWindow.animator().alphaValue = 1
        }
    }

    public func dismissIfOutsideTrackingZone(modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        reevaluateTrackingZone(modifiers: modifiers)
    }

    public func reevaluateTrackingZone(
        at screenPoint: CGPoint = NSEvent.mouseLocation,
        modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags
    ) {
        guard let popover, popover.isShown,
              let anchorView, let anchorWindow = anchorView.window,
              let containerView, let popoverWindow = containerView.window else {
            if popover != nil {
                dismiss()
            }
            return
        }

        let anchorScreenRect = anchorWindow.convertToScreen(anchorView.convert(anchorRect, to: nil))
        let previewScreenRect = popoverWindow.convertToScreen(containerView.convert(containerView.bounds, to: nil))
        let zone = Self.trackingZone(for: screenPoint, anchorRect: anchorScreenRect, previewRect: previewScreenRect)

        if zone == .onPreview {
            hasEnteredPreview = true
        }
        if !Self.shouldKeepOpen(
            zone: zone,
            commandHeld: modifiers.contains(.command),
            hasEnteredPreview: hasEnteredPreview
        ) {
            dismiss()
        }
    }

    public static func trackingZone(
        for point: CGPoint,
        anchorRect: CGRect,
        previewRect: CGRect,
        anchorPadding: CGFloat = 6
    ) -> HoverPreviewZone {
        if previewRect.contains(point) {
            return .onPreview
        }
        if anchorRect.contains(point) {
            return .onAnchor
        }
        if isPointInBuffer(point, between: anchorRect, and: previewRect, anchorPadding: anchorPadding) {
            return .inBuffer
        }
        return .outside
    }

    public static func shouldKeepOpen(
        zone: HoverPreviewZone,
        commandHeld: Bool,
        hasEnteredPreview: Bool
    ) -> Bool {
        switch zone {
        case .onPreview:
            return true
        case .inBuffer:
            return commandHeld || hasEnteredPreview
        case .onAnchor:
            return commandHeld
        case .outside:
            return false
        }
    }

    private static func isPointInBuffer(
        _ point: CGPoint,
        between anchorRect: CGRect,
        and previewRect: CGRect,
        anchorPadding: CGFloat
    ) -> Bool {
        guard !anchorRect.isEmpty, !previewRect.isEmpty else { return false }

        // Popover to the right of anchor
        if previewRect.minX >= anchorRect.maxX {
            let startX = anchorRect.maxX
            let endX = previewRect.minX
            guard point.x >= startX, point.x <= endX else { return false }
            let t = endX > startX ? (point.x - startX) / (endX - startX) : 0
            let minY = lerp(anchorRect.minY - anchorPadding, previewRect.minY, t: t)
            let maxY = lerp(anchorRect.maxY + anchorPadding, previewRect.maxY, t: t)
            return point.y >= minY && point.y <= maxY
        }

        // Popover to the left of anchor
        if previewRect.maxX <= anchorRect.minX {
            let startX = anchorRect.minX
            let endX = previewRect.maxX
            guard point.x <= startX, point.x >= endX else { return false }
            let t = startX > endX ? (startX - point.x) / (startX - endX) : 0
            let minY = lerp(anchorRect.minY - anchorPadding, previewRect.minY, t: t)
            let maxY = lerp(anchorRect.maxY + anchorPadding, previewRect.maxY, t: t)
            return point.y >= minY && point.y <= maxY
        }

        // Popover above anchor (in screen coordinates, +Y is up)
        if previewRect.minY >= anchorRect.maxY {
            let startY = anchorRect.maxY
            let endY = previewRect.minY
            guard point.y >= startY, point.y <= endY else { return false }
            let t = endY > startY ? (point.y - startY) / (endY - startY) : 0
            let minX = lerp(anchorRect.minX - anchorPadding, previewRect.minX, t: t)
            let maxX = lerp(anchorRect.maxX + anchorPadding, previewRect.maxX, t: t)
            return point.x >= minX && point.x <= maxX
        }

        // Popover below anchor
        if previewRect.maxY <= anchorRect.minY {
            let startY = anchorRect.minY
            let endY = previewRect.maxY
            guard point.y <= startY, point.y >= endY else { return false }
            let t = startY > endY ? (startY - point.y) / (startY - endY) : 0
            let minX = lerp(anchorRect.minX - anchorPadding, previewRect.minX, t: t)
            let maxX = lerp(anchorRect.maxX + anchorPadding, previewRect.maxX, t: t)
            return point.x >= minX && point.x <= maxX
        }

        return false
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, t: CGFloat) -> CGFloat {
        a + (b - a) * min(1, max(0, t))
    }

    private func installTrackingMonitors() {
        removeTrackingMonitors()
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown
        ]
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown:
                if event.keyCode == 53 {
                    dismiss()
                }
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                if let containerView, let popoverWindow = containerView.window {
                    let previewScreenRect = popoverWindow.convertToScreen(
                        containerView.convert(containerView.bounds, to: nil)
                    )
                    if !previewScreenRect.contains(NSEvent.mouseLocation) {
                        dismiss()
                    }
                } else {
                    dismiss()
                }
            case .mouseMoved, .flagsChanged:
                reevaluateTrackingZone(modifiers: event.modifierFlags)
            default:
                break
            }
            return event
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss()
            }
        }
    }

    private func removeTrackingMonitors() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}

private final class HoverPreviewContainerView: NSView {
    var onPointerEvent: ((NSEvent.ModifierFlags) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerEvent?(event.modifierFlags)
        super.mouseEntered(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerEvent?(event.modifierFlags)
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        onPointerEvent?(event.modifierFlags)
        super.mouseExited(with: event)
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
                    clearTriggerMonitor()
                    preview.dismissIfOutsideTrackingZone(modifiers: NSEvent.modifierFlags)
                }
            }
            .onDisappear { stop() }
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        if hover, flags.contains(.command), let anchor {
            preview.show(url, relativeTo: anchor.bounds, in: anchor)
        } else {
            preview.dismissIfOutsideTrackingZone(modifiers: flags)
        }
    }

    private func clearTriggerMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func stop() {
        preview.dismiss()
        clearTriggerMonitor()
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
