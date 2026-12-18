import AppKit
import CoreGraphics
import PDFKit

/// The screen renderer operates on PDFKit's tile context at the requested zoom and backing scale.
struct PDFPageRendering: Sendable {
    let isDark: Bool

    static let darkPaperLevel: CGFloat = 30.0 / 255.0
    static let darkPaperColor = CGColor(
        srgbRed: darkPaperLevel, green: darkPaperLevel, blue: darkPaperLevel, alpha: 1
    )

    func draw(_ page: PDFPage, to context: CGContext) {
        // The reading canvas uses PDFView's default crop box. Tile workers must not
        // access main-actor view state while rendering.
        let box = PDFDisplayBox.cropBox
        // PDFPage applies the display-box transform when it draws. Use the same
        // transform for the paper and the blend, including rotated and cropped pages.
        let pageTransform = page.transform(for: box)
        let paper = page.bounds(for: box).applying(pageTransform)
        let white = CGColor(gray: 1, alpha: 1)

        context.saveGState()
        context.setFillColor(white)
        context.fill(paper)

        if isDark, drawDarkPagePreservingTextColors(page, box: box, paper: paper, transform: pageTransform, to: context) {
            context.restoreGState()
            return
        }
        page.draw(with: box, to: context)

        if isDark {
            Self.applyDarkAppearance(
                to: context, in: paper, preserving: PDFImageRegions.path(for: page), transform: pageTransform
            )
        }
        context.restoreGState()
    }

    private func drawDarkPagePreservingTextColors(
        _ page: PDFPage, box: PDFDisplayBox, paper: CGRect, transform: CGAffineTransform, to context: CGContext
    ) -> Bool {
        guard page.displaysAnnotations else { return false }
        var pageAnnotations: [PDFAnnotation] = []
        var coloredText: [PDFAnnotation] = []
        for annotation in page.annotations where annotation.shouldDisplay {
            if annotation.type == "FreeText", let color = annotation.fontColor,
               PDFPageAppearance.preservesTextHue(color) {
                coloredText.append(annotation)
            } else {
                pageAnnotations.append(annotation)
            }
        }
        guard !coloredText.isEmpty else { return false }

        // PDFKit draws the page and its annotations together. Draw the colored text
        // after the dark-page blend so PDFKit can retain its native appearance stream.
        context.clip(to: paper)
        context.saveGState()
        context.concatenate(transform)
        if let pageRef = page.pageRef {
            context.drawPDFPage(pageRef)
        }
        context.restoreGState()

        for annotation in pageAnnotations {
            Self.drawAnnotation(annotation, box: box, transform: transform, in: context)
        }

        context.saveGState()
        Self.applyDarkAppearance(to: context, in: paper, preserving: PDFImageRegions.path(for: page), transform: transform)
        context.restoreGState()

        for annotation in coloredText {
            Self.drawAnnotation(annotation, box: box, transform: transform, in: context)
        }
        return true
    }

    private static func drawAnnotation(
        _ annotation: PDFAnnotation, box: PDFDisplayBox, transform: CGAffineTransform, in context: CGContext
    ) {
        context.saveGState()
        // Custom dashed drawing uses page coordinates directly without calling super.draw;
        // native PDFAnnotation.draw(with:in:) applies page.transform(for: box) itself.
        if (annotation as? PDFFreeTextBoxAnnotation)?.drawsDashedBorderInPageCoordinates == true {
            context.concatenate(transform)
        }
        annotation.draw(with: box, in: context)
        context.restoreGState()
    }

    // The caller restores the graphics state after applying the palette.
    static func applyDarkAppearance(to context: CGContext, in paper: CGRect, preserving images: CGPath?, transform: CGAffineTransform) {
        context.clip(to: paper)
        var imageTransform = transform
        if let images, !images.isEmpty,
           let placedImages = images.copy(using: &imageTransform) {
            context.beginPath()
            context.addRect(paper)
            context.addPath(placedImages)
            context.clip(using: .evenOdd)
        }

        context.setBlendMode(.difference)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(paper)

        // Lift inverted black to the paper color while retaining highlights and tonal detail.
        context.setBlendMode(.screen)
        context.setFillColor(darkPaperColor)
        context.fill(paper)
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
        let scale = 1 - PDFPageRendering.darkPaperLevel
        return NSColor(
            srgbRed: 1 - scale * rgb.redComponent,
            green: 1 - scale * rgb.greenComponent,
            blue: 1 - scale * rgb.blueComponent,
            alpha: rgb.alphaComponent
        )
    }

    public static func textBoxDisplayColor(_ color: NSColor, usesDarkPages: Bool) -> NSColor {
        guard usesDarkPages, !preservesTextHue(color) else { return color }
        return displayColor(color, usesDarkPages: true)
    }

    static func preservesTextHue(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return false }
        let low = min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        let high = max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        return high - low > 1.0 / 255.0
    }
}
