import AppKit
import PDFKit
import PreviewCore

/// Hold `⌘` and point at a link to another place in the document to see that place without going there.
///
/// PDFKit follows such a link on click but has no preview of it. The macOS 27.2 headers offer none, and a plain
/// PDFView opens nothing while the pointer rests on one. The popover is the one files and `[[links]]` use.
extension InteractivePDFView {
    func updateLinkPeek(at viewPoint: CGPoint, modifiers: NSEvent.ModifierFlags) {
        observeScrollingForLinkPeek()
        watchCommandKeyForLinkPeek()
        guard canPeekAtLinks else {
            linkPeek.dismiss()
            return
        }
        if modifiers.contains(.command), let link = peekableLink(at: viewPoint) {
            linkPeek.show(ObjectIdentifier(link.annotation), relativeTo: link.rect, in: self) {
                PDFLinkPeekView(link.target, usesDarkPages: usesDarkPages.withLock { $0 })
            }
        } else {
            linkPeek.dismissIfOutsideTrackingZone(modifiers: modifiers)
        }
    }

    func endLinkPeek() {
        linkPeek.dismiss()
        linkPeekMonitor = nil
        linkPeekScrollObserver = nil
        linkPeekScrolledView = nil
    }

    /// Only while reading. An armed tool, an open editor or a pressed button has the pointer.
    private var canPeekAtLinks: Bool {
        interactionMode == .browse && !isPencilEraserActive && NSEvent.pressedMouseButtons == 0
            && activeAnnotationDrag == nil && activeTextBoxResize == nil && activeImageInteraction == nil
            && inlineTextEditor == nil && currentImageObjectDraft == nil && stickyNotePopover?.isShown != true
            && ProcessInfo.processInfo.systemUptime - linkPeekLastScroll > 0.15
    }

    /// The link a click here would follow, if it leads to a page of this document.
    func peekableLink(at viewPoint: CGPoint) -> (annotation: PDFAnnotation, rect: CGRect, target: PDFLinkTarget)? {
        guard let page = page(for: viewPoint, nearest: false),
              // Something drawn over a link takes the click, so PDFKit does not follow the link there.
              let annotation = page.annotation(at: convert(viewPoint, to: page)),
              let target = PDFLinkTarget(of: annotation, in: document) else { return nil }
        return (annotation, convert(annotation.bounds, from: page), target)
    }

    /// The page moves under the popover when it scrolls, zooms or jumps. PDFKit can replace its scroll
    /// view, so look for the current one each time the pointer moves.
    private func observeScrollingForLinkPeek() {
        guard let clipView = documentView?.enclosingScrollView?.contentView, clipView !== linkPeekScrolledView else { return }
        linkPeekScrolledView = clipView
        linkPeekScrollObserver = PDFLinkPeekObservation(NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clipView, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.linkPeekLastScroll = ProcessInfo.processInfo.systemUptime
                self?.linkPeek.dismiss()
            }
        }) { NotificationCenter.default.removeObserver($0) }
    }

    /// `flagsChanged` only reaches the focused view. The sidebar and the other half of a split can have the
    /// focus while the pointer rests on a link here.
    private func watchCommandKeyForLinkPeek() {
        guard linkPeekMonitor == nil, let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            // The popover covers part of the page, and the pointer may be on it.
            if let self, let window,
               NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber {
                let viewPoint = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if bounds.contains(viewPoint) { updateLinkPeek(at: viewPoint, modifiers: event.modifierFlags) }
            }
            return event
        }) else { return }
        linkPeekMonitor = PDFLinkPeekObservation(monitor) { NSEvent.removeMonitor($0) }
    }
}

/// Ends an observation when its view lets go of it.
final class PDFLinkPeekObservation {
    private let token: Any
    private let end: (Any) -> Void

    init(_ token: Any, end: @escaping (Any) -> Void) {
        self.token = token
        self.end = end
    }

    deinit { end(token) }
}

/// Where a link inside a document leads.
struct PDFLinkTarget {
    let page: PDFPage
    /// In the page's coordinates. Either value can be `kPDFDestinationUnspecifiedValue`.
    let point: CGPoint

    /// Nil for a web or file link, and for a link to a page the document does not have.
    init?(of annotation: PDFAnnotation, in document: PDFDocument?) {
        guard let document, annotation.type == "Link" else { return nil }
        // Never read `annotation.action` here. For a link that has only a destination, PDFKit answers by
        // writing a damaged action into the document, and the next save would keep it.
        // `destination` also covers a link whose action goes to a page.
        let action = annotation.value(forAnnotationKey: .action)
        guard action == nil || action is PDFActionGoTo, let destination = annotation.destination,
              let page = destination.page, page.document === document else { return nil }
        self.page = page
        point = destination.point
    }

    /// The point in the page as it is shown, cropped and rotated, measured from its top left corner.
    /// PDFKit starts at the edge of the page for a coordinate the link leaves out, so this does too.
    var positionFromTopLeft: CGPoint {
        let transform = page.transform(for: .cropBox)
        let shown = page.bounds(for: .cropBox).applying(transform)
        let isSideways = abs(transform.b) > abs(transform.a)
        let hasX = point.x != kPDFDestinationUnspecifiedValue, hasY = point.y != kPDFDestinationUnspecifiedValue
        let place = CGPoint(x: hasX ? point.x : 0, y: hasY ? point.y : 0).applying(transform)
        return CGPoint(
            x: (isSideways ? hasY : hasX) ? min(max(0, place.x - shown.minX), shown.width) : 0,
            y: (isSideways ? hasX : hasY) ? min(max(0, shown.maxY - place.y), shown.height) : 0
        )
    }
}
