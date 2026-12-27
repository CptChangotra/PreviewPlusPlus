import AppKit
import ImageIO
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
    public nonisolated static let defaultPreviewSize = CGSize(width: 420, height: 330)

    /// Tests put the pointer over a preview without moving the one on screen.
    static var pointer: () -> (location: CGPoint, modifiers: NSEvent.ModifierFlags) = {
        (NSEvent.mouseLocation, NSEvent.modifierFlags)
    }

    private var popover: NSPopover?
    private var item: AnyHashable?
    private weak var anchorView: NSView?
    private var anchorRect: CGRect = .zero
    private weak var containerView: HoverPreviewContainerView?
    private var hasEnteredPreview = false
    nonisolated(unsafe) private var eventMonitor: Any?
    nonisolated(unsafe) private var resignObserver: NSObjectProtocol?
    nonisolated(unsafe) private var loadTask: Task<Void, Never>?

    public init() {}

    public static func registerRenderer(
        for kind: DocumentKind,
        _ builder: @escaping @MainActor (URL, CGRect) -> NSView?
    ) {
        registeredRenderers[kind] = builder
    }

    deinit {
        loadTask?.cancel()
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
        case .markdown, .text, .json:
            if let text = makePlainTextPreviewView(for: file, frame: frame) {
                return text
            }
        case .rtf, .epub, .graph, .translation, .unsupported:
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
        pdfView.delegate = PDFLinkGuard.shared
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

    public var isShown: Bool {
        popover?.isShown == true
    }

    /// Shows a view that is not a file, such as a place in a document, under the same rules as a file.
    /// `item` identifies what is previewed, so moving within the same anchor does not build it again.
    public func show(
        _ item: AnyHashable, relativeTo rect: CGRect, in anchor: NSView, content: () -> NSView
    ) {
        guard self.item != item || popover?.isShown != true, anchor.window != nil else { return }
        closeAnyPreview()
        present(content(), for: item, relativeTo: rect, in: anchor)
    }

    public func show(_ file: URL, relativeTo rect: CGRect, in anchor: NSView) {
        guard item != AnyHashable(file) || popover?.isShown != true, anchor.window != nil else { return }
        closeAnyPreview()
        let previewFrame = CGRect(origin: .zero, size: Self.defaultPreviewSize)
        let kind = DocumentKind.detect(for: file)
        let fileSize = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let shouldLoadAsync = Self.registeredRenderers[kind] == nil
            && (kind == .pdf || kind == .image)
            && fileSize > 512 * 1024

        let initialView: NSView
        if shouldLoadAsync {
            initialView = Self.makeLoadingPlaceholderView(frame: previewFrame)
        } else {
            guard let preview = Self.makePreviewContentView(for: file, frame: previewFrame) else {
                return
            }
            initialView = preview
        }

        initialView.frame = previewFrame
        present(initialView, for: file, relativeTo: rect, in: anchor)

        if shouldLoadAsync {
            loadTask = Task { @MainActor [weak self] in
                let loadedView: NSView?
                switch kind {
                case .pdf:
                    let data = await Task.detached(priority: .userInitiated) {
                        try? Data(contentsOf: file, options: [.mappedIfSafe])
                    }.value
                    if let data, let doc = PDFDocument(data: data) {
                        let pdfView = PDFView(frame: previewFrame)
                        pdfView.delegate = PDFLinkGuard.shared
                        pdfView.document = doc
                        pdfView.displayMode = .singlePageContinuous
                        pdfView.displaysPageBreaks = true
                        pdfView.autoScales = true
                        pdfView.backgroundColor = .clear
                        loadedView = pdfView
                    } else {
                        loadedView = nil
                    }
                case .image:
                    let cgImage = await Task.detached(priority: .userInitiated) {
                        Self.loadThumbnailCGImage(at: file, maxPixelSize: 1200)
                    }.value
                    if let cgImage {
                        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                        let imageView = NSImageView(frame: previewFrame)
                        imageView.image = image
                        imageView.imageScaling = .scaleProportionallyDown
                        imageView.animates = true
                        loadedView = imageView
                    } else {
                        loadedView = nil
                    }
                default:
                    loadedView = Self.makePreviewContentView(for: file, frame: previewFrame)
                }

                guard !Task.isCancelled,
                      let self,
                      self.item == AnyHashable(file),
                      self.popover?.isShown == true,
                      let container = self.containerView,
                      let loadedView else { return }

                for subview in container.subviews {
                    subview.removeFromSuperview()
                }
                loadedView.frame = container.bounds
                loadedView.autoresizingMask = [.width, .height]
                container.addSubview(loadedView)
            }
        }
    }

    private func closeAnyPreview() {
        if let active = Self.activeInstance, active !== self {
            active.dismiss(animated: false)
        }
        dismiss(animated: false)
    }

    private func present(_ content: NSView, for item: AnyHashable, relativeTo rect: CGRect, in anchor: NSView) {
        let container = HoverPreviewContainerView(frame: CGRect(origin: .zero, size: content.frame.size))
        content.frame = container.bounds
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        container.onPointerEvent = { [weak self] modifiers in
            self?.reevaluateTrackingZone(modifiers: modifiers)
        }

        let duration = Self.preferredAnimationDuration
        let controller = NSViewController()
        controller.view = container
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = controller
        popover.contentSize = content.frame.size
        popover.animates = duration > 0

        self.popover = popover
        self.item = item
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

    public static func makeLoadingPlaceholderView(frame: CGRect) -> NSView {
        let host = NSView(frame: frame)
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.sizeToFit()
        spinner.frame.origin = CGPoint(
            x: (frame.width - spinner.frame.width) * 0.5,
            y: (frame.height - spinner.frame.height) * 0.5
        )
        spinner.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        spinner.startAnimation(nil)
        host.addSubview(spinner)
        return host
    }

    nonisolated private static func loadThumbnailCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    public func dismiss(animated: Bool = true) {
        loadTask?.cancel()
        loadTask = nil
        removeTrackingMonitors()
        if let popover {
            popover.animates = animated && Self.preferredAnimationDuration > 0
            popover.close()
        }
        popover = nil
        containerView = nil
        anchorView = nil
        anchorRect = .zero
        item = nil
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

    public func dismissIfOutsideTrackingZone(modifiers: NSEvent.ModifierFlags? = nil) {
        reevaluateTrackingZone(modifiers: modifiers)
    }

    public func reevaluateTrackingZone(
        at screenPoint: CGPoint? = nil,
        modifiers: NSEvent.ModifierFlags? = nil
    ) {
        let pointer = Self.pointer()
        let screenPoint = screenPoint ?? pointer.location
        let modifiers = modifiers ?? pointer.modifiers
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

enum FileRowHoverPresentation: Equatable {
    case none
    case fileName
    case preview

    init(
        isHovering: Bool, modifiers: NSEvent.ModifierFlags, isNameDismissed: Bool = false, isMenuOpen: Bool = false
    ) {
        if !isHovering || isMenuOpen {
            self = .none
        } else if modifiers.contains(.command) {
            self = .preview
        } else {
            self = isNameDismissed ? .none : .fileName
        }
    }

    /// An open menu keeps the main run loop in this mode until it closes.
    @MainActor static var isMenuOpen: Bool { RunLoop.main.currentMode == .eventTracking }
}

public struct CommandFileHoverPreview: ViewModifier {
    let url: URL
    @State private var anchor: NSView?
    @State private var preview = FileHoverPreview()
    @State private var fileNamePopover: NSPopover?
    @State private var presentation: FileRowHoverPresentation = .none
    @State private var monitor: Any?
    @State private var hover = false
    @State private var isAnchorMounted = false
    /// A click or a menu puts the name away until the pointer comes back to the row.
    @State private var isNameDismissed = false

    public init(url: URL) { self.url = url }

    public func body(content: Content) -> some View {
        content
            .background {
                if isAnchorMounted {
                    HoverPreviewAnchor { view in
                        anchor = view
                        update(NSEvent.modifierFlags)
                    }
                    .allowsHitTesting(false)
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                        stop()
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                        dismissFileName()
                    }
                }
            }
            .onHover { inside in
                hover = inside
                if inside {
                    isNameDismissed = false
                    isAnchorMounted = true
                    update(NSEvent.modifierFlags)
                    if let existing = monitor {
                        NSEvent.removeMonitor(existing)
                        monitor = nil
                    }
                    monitor = NSEvent.addLocalMonitorForEvents(
                        matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
                    ) { event in
                        if event.type == .flagsChanged {
                            update(event.modifierFlags)
                        } else {
                            dismissFileName()
                        }
                        return event
                    }
                } else {
                    clearTriggerMonitor()
                    update(NSEvent.modifierFlags)
                }
            }
            .task(id: presentation) {
                guard presentation == .fileName else { return }
                do {
                    try await Task.sleep(for: .milliseconds(700))
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      presentation == .fileName,
                      !FileRowHoverPresentation.isMenuOpen,
                      !NSEvent.modifierFlags.contains(.command),
                      let anchor, let window = anchor.window,
                      NSApplication.shared.isActive else { return }
                let anchorOnScreen = window.convertToScreen(anchor.convert(anchor.visibleRect, to: nil))
                guard anchorOnScreen.contains(NSEvent.mouseLocation) else { return }
                showFileName(in: anchor)
            }
            .onDisappear { stop() }
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        let next = FileRowHoverPresentation(
            isHovering: hover, modifiers: flags,
            isNameDismissed: isNameDismissed, isMenuOpen: FileRowHoverPresentation.isMenuOpen
        )
        if presentation != next {
            presentation = next
        }
        if next != .fileName {
            closeFileName()
        }
        if next == .preview {
            if let anchor {
                preview.show(url, relativeTo: anchor.bounds, in: anchor)
            }
        } else {
            preview.dismissIfOutsideTrackingZone(modifiers: flags)
            if !hover && !preview.isShown {
                isAnchorMounted = false
                anchor = nil
            }
        }
    }

    private func showFileName(in anchor: NSView) {
        guard fileNamePopover?.isShown != true, !preview.isShown else { return }
        // Use an anchored AppKit popover so the name can extend beyond the sidebar
        // and close immediately on Command, independent of the system help-tag delay.
        let maxWidth = Self.maxFileNameWidth(
            besideAnchorEndingAt: anchor.window?.convertToScreen(anchor.convert(anchor.bounds, to: nil)).maxX,
            screenMaxX: anchor.window?.screen?.visibleFrame.maxX
        )
        let content = Self.makeFileNamePopoverContent(for: url.lastPathComponent, maxWidth: maxWidth)

        let controller = NSViewController()
        controller.view = content
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = content.frame.size
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        fileNamePopover = popover
    }

    /// The name stays on one line for as long as the screen has room beside the row.
    static func maxFileNameWidth(besideAnchorEndingAt anchorMaxX: CGFloat?, screenMaxX: CGFloat?) -> CGFloat {
        guard let anchorMaxX, let screenMaxX else { return 260 }
        // The popover's arrow, its padding and a margin to the screen's edge.
        return max(260, screenMaxX - anchorMaxX - 50)
    }

    static func makeFileNamePopoverContent(for fileName: String, maxWidth: CGFloat) -> NSView {
        let label = NSTextField(wrappingLabelWithString: fileName)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byCharWrapping
        label.preferredMaxLayoutWidth = maxWidth
        // sizeThatFits includes NSTextFieldCell's horizontal padding, whereas
        // intrinsicContentSize omits it and wraps the final character onto a clipped line.
        let size = label.sizeThatFits(NSSize(width: maxWidth, height: .greatestFiniteMagnitude))
        let labelWidth = ceil(size.width)
        let labelHeight = ceil(size.height)
        // Any shorter and NSPopover squashes its left arrow against the rounded corners.
        let contentHeight = max(46, labelHeight + 16)
        label.frame = CGRect(x: 10, y: floor((contentHeight - labelHeight) / 2), width: labelWidth, height: labelHeight)
        let content = NSView(frame: CGRect(x: 0, y: 0, width: labelWidth + 20, height: contentHeight))
        content.addSubview(label)
        return content
    }

    private func dismissFileName() {
        isNameDismissed = true
        if presentation == .fileName { presentation = .none }
        closeFileName()
    }

    private func closeFileName() {
        fileNamePopover?.close()
        fileNamePopover = nil
    }

    private func clearTriggerMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func stop() {
        preview.dismiss()
        closeFileName()
        clearTriggerMonitor()
        hover = false
        presentation = .none
        isAnchorMounted = false
        anchor = nil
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
