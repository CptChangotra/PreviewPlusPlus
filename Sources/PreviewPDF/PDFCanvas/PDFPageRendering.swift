import CoreGraphics
import PDFKit

/// The screen renderer operates on PDFKit's tile context at the requested zoom and backing scale.
struct PDFPageRendering: Sendable {
    let isDark: Bool

    static let darkPaperColor: CGColor = {
        let gray = 30.0 / 255.0
        return CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)
    }()

    func draw(_ page: PDFPage, to context: CGContext) {
        // The reading canvas uses PDFView's default crop box. Tile workers must not
        // access main-actor view state while rendering.
        let box = PDFDisplayBox.cropBox
        // PDFPage applies the display-box transform when it draws. Use the same
        // transform for the paper and the blend, including rotated and cropped pages.
        var pageTransform = page.transform(for: box)
        let paper = page.bounds(for: box).applying(pageTransform)
        let white = CGColor(gray: 1, alpha: 1)

        context.saveGState()
        context.setFillColor(white)
        context.fill(paper)
        page.draw(with: box, to: context)

        if isDark {
            context.clip(to: paper)
            if let images = PDFImageRegions.path(for: page), !images.isEmpty,
               let placedImages = images.copy(using: &pageTransform) {
                context.beginPath()
                context.addRect(paper)
                context.addPath(placedImages)
                context.clip(using: .evenOdd)
            }

            context.setBlendMode(.difference)
            context.setFillColor(white)
            context.fill(paper)

            // Lift inverted black to the paper color while retaining highlights and tonal detail.
            context.setBlendMode(.screen)
            context.setFillColor(Self.darkPaperColor)
            context.fill(paper)
        }
        context.restoreGState()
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
}
