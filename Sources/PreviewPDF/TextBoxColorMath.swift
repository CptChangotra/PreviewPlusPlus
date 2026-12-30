import AppKit
import CoreText
import PDFKit

/// Perceptual CIE Lab (D65) delta-E and WCAG 2.1 contrast utilities for Text Box text/fill conflict resolution.
public enum TextBoxColorMath {
    public struct LabColor: Equatable, Sendable {
        public let l: Double
        public let a: Double
        public let b: Double
    }

    public static func sRGBComponents(_ color: NSColor) -> (r: Double, g: Double, b: Double, a: Double) {
        let converted = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB) ?? color
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        converted.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    public static func colorsEqual(_ lhs: NSColor, _ rhs: NSColor, tolerance: Double = 0.002) -> Bool {
        let c1 = sRGBComponents(lhs)
        let c2 = sRGBComponents(rhs)
        return abs(c1.r - c2.r) <= tolerance
            && abs(c1.g - c2.g) <= tolerance
            && abs(c1.b - c2.b) <= tolerance
            && abs(c1.a - c2.a) <= tolerance
    }

    public static func labColor(for color: NSColor) -> LabColor {
        let (r, g, b, _) = sRGBComponents(color)
        let rl = linearize(r)
        let gl = linearize(g)
        let bl = linearize(b)

        // sRGB D65 -> XYZ
        let x = 0.4124564 * rl + 0.3575761 * gl + 0.1804375 * bl
        let y = 0.2126729 * rl + 0.7151522 * gl + 0.0721750 * bl
        let z = 0.0193339 * rl + 0.1191920 * gl + 0.9503041 * bl

        // Reference white D65
        let fx = labF(x / 0.95047)
        let fy = labF(y / 1.00000)
        let fz = labF(z / 1.08883)

        return LabColor(
            l: 116.0 * fy - 16.0,
            a: 500.0 * (fx - fy),
            b: 200.0 * (fy - fz)
        )
    }

    public static func deltaE(_ lhs: NSColor, _ rhs: NSColor) -> Double {
        let c1 = labColor(for: lhs)
        let c2 = labColor(for: rhs)
        let dl = c1.l - c2.l
        let da = c1.a - c2.a
        let db = c1.b - c2.b
        return sqrt(dl * dl + da * da + db * db)
    }

    public static func relativeLuminance(_ color: NSColor) -> Double {
        let (r, g, b, _) = sRGBComponents(color)
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public static func wcagContrastRatio(_ lhs: NSColor, _ rhs: NSColor) -> Double {
        let l1 = relativeLuminance(lhs)
        let l2 = relativeLuminance(rhs)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func isConflict(textColor: NSColor, fill: NSColor?) -> Bool {
        guard let fill else { return false }
        let fillAlpha = sRGBComponents(fill).a
        guard fillAlpha > 0.01 else { return false }
        if colorsEqual(textColor, fill, tolerance: 0.005) { return true }
        return deltaE(textColor, fill) < 10.0
    }

    public static func resolveConflictColor(
        against fixedColor: NSColor,
        palette: [NSColor],
        using rng: inout some RandomNumberGenerator
    ) -> NSColor? {
        let strongWCAG = palette.filter { candidate in
            sRGBComponents(candidate).a > 0.01
                && deltaE(candidate, fixedColor) >= 30.0
                && wcagContrastRatio(candidate, fixedColor) >= 4.5
        }
        if !strongWCAG.isEmpty {
            return strongWCAG[Int.random(in: 0..<strongWCAG.count, using: &rng)]
        }

        let strongDelta = palette.filter { candidate in
            sRGBComponents(candidate).a > 0.01
                && deltaE(candidate, fixedColor) >= 30.0
        }
        if !strongDelta.isEmpty {
            return strongDelta[Int.random(in: 0..<strongDelta.count, using: &rng)]
        }

        let distinct = palette.filter { candidate in
            sRGBComponents(candidate).a > 0.01 && !colorsEqual(candidate, fixedColor, tolerance: 0.01)
        }
        if !distinct.isEmpty {
            return distinct[Int.random(in: 0..<distinct.count, using: &rng)]
        }

        let lum = relativeLuminance(fixedColor)
        return lum > 0.45 ? .black : .white
    }

    private static func linearize(_ channel: Double) -> Double {
        let c = max(0, min(1, channel))
        return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func labF(_ t: Double) -> Double {
        t > 0.008856 ? cbrt(t) : (7.787 * t + 16.0 / 116.0)
    }
}

/// FreeText annotation subclass that emits true PDF dashed border strokes (`[d g] 0 d`) into `/AP /N`
/// while preserving standard `/BS << /W ... /S /D /D [...] >>` dictionary metadata and native solid FreeText behavior.
public final class PDFFreeTextBoxAnnotation: PDFAnnotation {
    public var strokeBorderColor: NSColor?
    public var preservedAlignment: (observed: NSTextAlignment, exact: NSTextAlignment)?
    public var preservedFont: (observed: NSFont?, exact: NSFont)?

    private var dashPattern: [CGFloat] {
        guard let border, border.style == .dashed, border.lineWidth > 0 else { return [] }
        return border.dashPattern?.compactMap { value in
            guard let length = (value as? NSNumber)?.doubleValue, length > 0 else { return nil }
            return CGFloat(length)
        } ?? []
    }

    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let pattern = dashPattern
        guard !pattern.isEmpty, let lineWidth = border?.lineWidth else {
            super.draw(with: box, in: context)
            return
        }

        let rect = bounds
        context.saveGState()
        // Like PDFKit's own drawing, this starts from the page as shown, which may be cropped or rotated.
        if let page { context.concatenate(page.transform(for: box)) }

        if let fill = interiorColor, TextBoxColorMath.sRGBComponents(fill).a > 0.001 {
            context.setFillColor(fill.cgColor)
            context.fill(rect)
        }

        let inset = lineWidth / 2.0
        let strokeRect = rect.insetBy(dx: inset, dy: inset)
        if strokeRect.width > 0, strokeRect.height > 0 {
            let strokeColor = strokeBorderColor ?? fontColor ?? .black
            context.setStrokeColor(strokeColor.cgColor)
            context.setLineWidth(lineWidth)
            context.setLineDash(phase: 0, lengths: pattern)
            context.stroke(strokeRect)
        }

        let text = contents ?? ""
        if !text.isEmpty {
            let nsFont = font ?? NSFont(name: "Helvetica", size: 15) ?? .systemFont(ofSize: 15)
            let nsColor = fontColor ?? .black
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: nsFont,
                .foregroundColor: nsColor,
                .paragraphStyle: paragraph
            ]
            let drawRect = rect.insetBy(dx: TextBoxDraft.textInset.width, dy: TextBoxDraft.textInset.height)
            let attrStr = NSAttributedString(string: text, attributes: attributes)
            let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
            let path = CGPath(rect: drawRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, attrStr.length), path, nil)
            CTFrameDraw(frame, context)
        }

        context.restoreGState()
    }
}
