import AppKit
import CoreGraphics
import PDFKit

/// The screen renderer operates on PDFKit's tile context at the requested zoom and backing scale.
struct PDFPageRendering: Sendable {
    let isDark: Bool

    static let darkPaperColor = CGColor(
        srgbRed: PDFDarkPalette.paper, green: PDFDarkPalette.paper, blue: PDFDarkPalette.paper, alpha: 1
    )

    func draw(_ page: PDFPage, to context: CGContext) {
        // The reading canvas uses PDFView's default crop box. Tile workers must not
        // access main-actor view state while rendering.
        let box = PDFDisplayBox.cropBox
        // PDFPage applies the display-box transform when it draws. Use the same
        // transform for the paper, including rotated and cropped pages.
        let pageTransform = page.transform(for: box)
        let paper = page.bounds(for: box).applying(pageTransform)

        if isDark {
            Self.drawDark(paper, preserving: PDFImageRegions.path(for: page), transform: pageTransform, to: context) {
                page.draw(with: box, to: $0)
            }
            return
        }
        context.saveGState()
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(paper)
        page.draw(with: box, to: context)
        context.restoreGState()
    }

    /// Draws content on white into a bitmap that matches the target's pixels, remaps its colours and
    /// copies it across. Quartz blend modes work on one channel at a time, so they can invert RGB but
    /// cannot keep a hue, and PDFKit has no dark rendering of its own.
    static func drawDark(
        _ paper: CGRect, preserving images: CGPath?, transform: CGAffineTransform,
        to context: CGContext, content: (CGContext) -> Void
    ) {
        let visible = context.boundingBoxOfClipPath.intersection(paper)
        guard !visible.isEmpty, !visible.isInfinite else { return }
        let toDevice = context.userSpaceToDeviceSpaceTransform
        let device = visible.applying(toDevice).integral
        context.saveGState()
        defer { context.restoreGState() }
        // Cover whole pixels: a soft edge would let PDFKit's white page show through as a hairline.
        context.clip(to: device.applying(toDevice.inverted()))
        guard device.width * device.height <= 120_000_000,
              let width = Int(exactly: device.width), let height = Int(exactly: device.height),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ), let data = bitmap.data else {
            context.setFillColor(darkPaperColor)
            context.fill(paper)
            return
        }
        bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Light pages get font smoothing, which gives thin strokes their full weight. Without it, small text
        // on dark pages is mostly gray edges and looks faint.
        bitmap.setShouldSmoothFonts(true)
        // Device space often counts rows from the top, which would draw the page upside down here. Quartz only
        // lines letters up with the pixels when they stand upright, so turn the page over first.
        let isFlipped = toDevice.a * toDevice.d - toDevice.b * toDevice.c < 0
        let toBitmap = CGAffineTransform(translationX: -device.minX, y: -device.minY)
            .concatenating(isFlipped ? CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: device.height) : .identity)
        bitmap.concatenate(toDevice.concatenating(toBitmap))
        content(bitmap)
        bitmap.flush()

        var imageTransform = transform
        let placedImages = images.flatMap { $0.isEmpty ? nil : $0.copy(using: &imageTransform) }
        let original = placedImages == nil ? nil : bitmap.makeImage()
        PDFDarkPalette.apply(
            to: data.assumingMemoryBound(to: UInt32.self),
            width: width, height: height, rowLength: bitmap.bytesPerRow / 4
        )
        guard let dark = bitmap.makeImage() else { return }

        context.interpolationQuality = .none
        let toUser = toBitmap.inverted().concatenating(toDevice.inverted())
        func place(_ image: CGImage) {
            context.saveGState()
            context.concatenate(toUser)
            context.draw(image, in: CGRect(origin: .zero, size: device.size))
            context.restoreGState()
        }
        place(dark)
        if let placedImages, let original {
            context.addPath(placedImages)
            context.clip()
            place(original)
        }
    }
}

public enum PDFPageAppearance: String, CaseIterable, Identifiable, Sendable {
    public static let defaultsKey = "pdfDarkMode"
    public static let defaultAppearance: Self = .alwaysLight

    case followSystem
    case alwaysLight
    case alwaysDark

    public var id: Self { self }

    public var title: String {
        switch self {
        case .followSystem: "Follow system"
        case .alwaysLight: "Always light"
        case .alwaysDark: "Always dark"
        }
    }

    public func usesDarkPages(systemIsDark: Bool) -> Bool {
        switch self {
        case .followSystem: systemIsDark
        case .alwaysLight: false
        case .alwaysDark: true
        }
    }

    /// Applies the page renderer's palette to colors in controls and editable overlays.
    public static func displayColor(_ color: NSColor, usesDarkPages: Bool) -> NSColor {
        guard usesDarkPages, let rgb = color.usingColorSpace(.sRGB) else { return color }
        let shown = PDFDarkPalette.color(.init(rgb.redComponent, rgb.greenComponent, rgb.blueComponent))
        return NSColor(srgbRed: shown.x, green: shown.y, blue: shown.z, alpha: rgb.alphaComponent)
    }
}
