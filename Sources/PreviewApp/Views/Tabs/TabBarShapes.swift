import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

private func makeChromeTabPath(
    in rect: CGRect,
    topRadius: CGFloat,
    flareRadius: CGFloat,
    closed: Bool
) -> Path {
    let w = rect.width
    let h = rect.height
    let flare = min(flareRadius, max(2, w * 0.14))
    let topR = min(topRadius, max(2, (w - flare * 2) * 0.35), h * 0.45)

    var path = Path()
    path.move(to: CGPoint(x: 0, y: h))
    path.addQuadCurve(
        to: CGPoint(x: flare, y: h - flare),
        control: CGPoint(x: flare, y: h)
    )
    path.addLine(to: CGPoint(x: flare, y: topR))
    path.addQuadCurve(
        to: CGPoint(x: flare + topR, y: 0),
        control: CGPoint(x: flare, y: 0)
    )
    path.addLine(to: CGPoint(x: w - flare - topR, y: 0))
    path.addQuadCurve(
        to: CGPoint(x: w - flare, y: topR),
        control: CGPoint(x: w - flare, y: 0)
    )
    path.addLine(to: CGPoint(x: w - flare, y: h - flare))
    path.addQuadCurve(
        to: CGPoint(x: w, y: h),
        control: CGPoint(x: w - flare, y: h)
    )
    if closed {
        path.closeSubpath()
    }
    return path
}

/// Chrome-style protruding tab shape: rounded at the top, flaring outward smoothly onto the bottom seam.
struct ChromeTabShape: Shape {
    var topRadius: CGFloat = 8
    var flareRadius: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        makeChromeTabPath(in: rect, topRadius: topRadius, flareRadius: flareRadius, closed: true)
    }
}

/// Top + side outline only (omitting the bottom seam) so the active Chrome tab blends into the canvas.
struct ChromeTabOutlineShape: Shape {
    var topRadius: CGFloat = 8
    var flareRadius: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        makeChromeTabPath(in: rect, topRadius: topRadius, flareRadius: flareRadius, closed: false)
    }
}
