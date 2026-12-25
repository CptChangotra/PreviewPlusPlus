import AppKit
import PDFKit
import PreviewCore

/// The place a link leads to, at the width of the text and scrolled to the right line.
///
/// This is a drawing of the page instead of a second PDFView. A PDFView would take over the page overlays
/// and links of the document being read, and it always starts from a whole page.
final class PDFLinkPeekView: NSScrollView {
    /// Room above the target, so a line or a figure does not touch the edge.
    static let leadingSpace: CGFloat = 24

    private let target: CGPoint
    nonisolated(unsafe) private(set) var rendering: Task<Void, Never>?

    init(_ target: PDFLinkTarget, usesDarkPages: Bool) {
        self.target = target.positionFromTopLeft
        let page = PDFLinkPeekPage(page: target.page, isDark: usesDarkPages)
        let shown = page.shownSize
        let limit = FileHoverPreview.defaultPreviewSize
        // A slide is wider than it is tall and would leave an empty strip below it.
        let height = shown.width > 0 ? min(limit.height, max(120, limit.width * shown.height / shown.width)) : limit.height
        super.init(frame: CGRect(x: 0, y: 0, width: limit.width, height: height))
        hasVerticalScroller = true
        autohidesScrollers = true
        backgroundColor = usesDarkPages ? NSColor(cgColor: PDFPageRendering.darkPaperColor) ?? .black : .white
        documentView = FileHoverPreview.makeLoadingPlaceholderView(frame: bounds)
        let label = target.page.label ?? target.page.document.map { "\($0.index(for: target.page) + 1)" } ?? ""
        setAccessibilityLabel("Preview of page \(label)")

        rendering = Task { [weak self] in
            // PDFKit draws its own tiles away from the main thread as well.
            let picture = await Task.detached(priority: .userInitiated) { page.picture() }.value
            guard !Task.isCancelled, let self, let picture else { return }
            show(picture, of: shown)
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit { rendering?.cancel() }

    private func show(_ picture: PDFLinkPeekPicture, of shown: CGSize) {
        let scale = bounds.width / picture.columns.length
        let page = PDFLinkPeekPageView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: shown.height * scale))
        page.image = picture.image
        page.imageFrame = CGRect(
            x: -picture.columns.start * scale, y: 0, width: shown.width * scale, height: shown.height * scale
        )
        documentView = page
        let lowest = max(0, page.frame.height - bounds.height)
        contentView.scroll(to: CGPoint(x: 0, y: min(max(0, target.y * scale - Self.leadingSpace), lowest)))
        reflectScrolledClipView(contentView)
    }
}

private final class PDFLinkPeekPageView: NSView {
    var image: CGImage?
    var imageFrame: CGRect = .zero

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        context.translateBy(x: imageFrame.minX, y: imageFrame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: imageFrame.size))
    }
}

struct PDFLinkPeekPicture: @unchecked Sendable {
    let image: CGImage
    /// The part of the page's width that has something on it, in points.
    let columns: (start: CGFloat, length: CGFloat)
}

/// Draws the document's own page in the background, as PDFKit does for its tiles. The page is only read.
struct PDFLinkPeekPage: @unchecked Sendable {
    /// Margins are cut to make the text larger, up to this much.
    static let largestMagnification: CGFloat = 1.5
    /// Empty space kept on both sides of the text, in points.
    static let margin: CGFloat = 12

    let page: PDFPage
    let isDark: Bool
    /// A page does not keep its document, and the tab can close while the page is being drawn.
    private let document: PDFDocument?

    init(page: PDFPage, isDark: Bool) {
        self.page = page
        self.isDark = isDark
        document = page.document
    }

    var shownSize: CGSize {
        page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).size
    }

    func picture() -> PDFLinkPeekPicture? {
        let shown = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox))
        guard shown.width > 0, shown.height > 0 else { return nil }
        // Two pixels a point on a Retina screen, at the largest size the page can appear.
        // A very long page gets fewer, to stay within reasonable memory.
        let width = FileHoverPreview.defaultPreviewSize.width * Self.largestMagnification * 2
        let scale = min(width / shown.width, 8192 / shown.height)
        let pixels = (width: max(1, Int(shown.width * scale)), height: max(1, Int(shown.height * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: CGFloat(pixels.width) / shown.width, y: CGFloat(pixels.height) / shown.height)
        context.translateBy(x: -shown.minX, y: -shown.minY)
        PDFPageRendering(isDark: isDark).draw(page, to: context)
        let columns = usedColumns(in: context, pageWidth: shown.width)
        return context.makeImage().map { PDFLinkPeekPicture(image: $0, columns: columns) }
    }

    /// Finds the side margins in the drawing, where text, figures and scans all count alike.
    private func usedColumns(in context: CGContext, pageWidth: CGFloat) -> (start: CGFloat, length: CGFloat) {
        let whole = (start: CGFloat(0), length: pageWidth)
        guard let data = context.data else { return whole }
        let rowLength = context.bytesPerRow / 4
        let pixels = data.assumingMemoryBound(to: UInt32.self)
        let paper = Int(((isDark ? PDFDarkPalette.paper : 1) * 255).rounded())
        var first = context.width, last = -1
        for y in stride(from: 0, to: context.height, by: 2) {
            let row = pixels + y * rowLength
            func isUsed(_ x: Int) -> Bool {
                let pixel = row[x]
                return [16, 8, 0].contains { abs(Int(pixel >> $0 & 0xFF) - paper) > 24 }
            }
            if let x = (0..<first).first(where: isUsed) { first = x }
            if let x = (max(0, last + 1)..<context.width).last(where: isUsed) { last = x }
        }
        guard first <= last else { return whole }
        let points = pageWidth / CGFloat(context.width)
        let start = max(0, CGFloat(first) * points - Self.margin)
        let end = min(pageWidth, CGFloat(last + 1) * points + Self.margin)
        let length = max(end - start, pageWidth / Self.largestMagnification)
        // Narrow content keeps its place in the middle of what is shown.
        return (min(max(0, (start + end - length) / 2), pageWidth - length), length)
    }
}
