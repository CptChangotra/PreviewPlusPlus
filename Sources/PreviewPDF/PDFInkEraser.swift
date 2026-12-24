import AppKit
import CoreGraphics
import PDFKit

public enum PDFEraserMode: String, CaseIterable, Identifiable, Sendable {
    case stroke
    case partial

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .stroke: "Stroke"
        case .partial: "Partial"
        }
    }

    public var toggled: PDFEraserMode {
        self == .stroke ? .partial : .stroke
    }
}

public enum PDFEraserPreferences {
    public static let sizeKey = "PreviewPlusPlus.pdfEraserSize"
    public static let defaultSize: Double = 16.0
    public static let minSize: Double = 4.0
    public static let maxSize: Double = 60.0
    public static let strokeHitTolerance: CGFloat = 6.0
    public static let minimumFragmentLength: CGFloat = 2.0

    public static func clampedSize(_ value: Double) -> Double {
        min(maxSize, max(minSize, value))
    }

    public static func loadSize(defaults: UserDefaults = .standard) -> Double {
        guard defaults.object(forKey: sizeKey) != nil else { return defaultSize }
        return clampedSize(defaults.double(forKey: sizeKey))
    }

    public static func saveSize(_ size: Double, defaults: UserDefaults = .standard) {
        defaults.set(clampedSize(size), forKey: sizeKey)
    }
}

public enum PDFInkEraser {
    public struct CachedStroke {
        public let annotation: PDFAnnotation
        public let bounds: CGRect
        public let lineWidth: CGFloat
        public let polylines: [[CGPoint]]
    }

    /// Samples points along the segment from `start` to `end` so consecutive points are at most `maxSpacing` apart.
    public static func samplePoints(from start: CGPoint, to end: CGPoint, maxSpacing: CGFloat = 2.0) -> [CGPoint] {
        let spacing = max(0.25, maxSpacing)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > spacing else { return [end] }
        let steps = Int(ceil(distance / spacing))
        var result: [CGPoint] = []
        result.reserveCapacity(steps)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            result.append(CGPoint(x: start.x + dx * t, y: start.y + dy * t))
        }
        return result
    }

    /// Extracts page-coordinate polylines from an Ink `PDFAnnotation`.
    public static func polylines(from annotation: PDFAnnotation) -> [[CGPoint]] {
        guard annotation.type == "Ink", let paths = annotation.paths, !paths.isEmpty else {
            return []
        }
        let origin = annotation.bounds.origin
        var result: [[CGPoint]] = []
        for bezier in paths {
            let flattened = bezier.flattened
            var current: [CGPoint] = []
            var points = [NSPoint](repeating: .zero, count: 3)
            for idx in 0..<flattened.elementCount {
                let element = flattened.element(at: idx, associatedPoints: &points)
                switch element {
                case .moveTo:
                    if current.count >= 2 {
                        result.append(current)
                    }
                    current = [CGPoint(x: points[0].x + origin.x, y: points[0].y + origin.y)]
                case .lineTo:
                    let pt = CGPoint(x: points[0].x + origin.x, y: points[0].y + origin.y)
                    if current.isEmpty {
                        current = [pt]
                    } else if hypot(pt.x - current[current.count - 1].x, pt.y - current[current.count - 1].y) > 0.0001 {
                        current.append(pt)
                    }
                case .closePath:
                    if let first = current.first, current.count >= 2 {
                        if hypot(first.x - current[current.count - 1].x, first.y - current[current.count - 1].y) > 0.0001 {
                            current.append(first)
                        }
                        result.append(current)
                    }
                    current = []
                case .curveTo, .cubicCurveTo, .quadraticCurveTo:
                    let endIdx = element == .quadraticCurveTo ? 1 : 2
                    let pt = CGPoint(x: points[endIdx].x + origin.x, y: points[endIdx].y + origin.y)
                    current.append(pt)
                @unknown default:
                    break
                }
            }
            if current.count >= 2 {
                result.append(current)
            }
        }
        return result
    }

    public static func makeCachedStroke(for annotation: PDFAnnotation) -> CachedStroke? {
        guard annotation.type == "Ink" else { return nil }
        let lines = polylines(from: annotation)
        guard !lines.isEmpty else { return nil }
        let lineWidth = max(0.5, annotation.border?.lineWidth ?? 2.0)
        return CachedStroke(
            annotation: annotation,
            bounds: annotation.bounds,
            lineWidth: lineWidth,
            polylines: lines
        )
    }

    public static func distanceFromPoint(_ p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 1e-8 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(p.x - projX, p.y - projY)
    }

    public static func polylines(_ polylines: [[CGPoint]], hitBy point: CGPoint, threshold: CGFloat) -> Bool {
        for polyline in polylines where polyline.count >= 2 {
            for idx in 0..<(polyline.count - 1) {
                if distanceFromPoint(point, toSegmentFrom: polyline[idx], to: polyline[idx + 1]) <= threshold {
                    return true
                }
            }
        }
        return false
    }

    /// Finds the topmost Ink annotation on `page` within `tolerance + lineWidth / 2` of `point`.
    /// Ignores all non-ink annotations.
    public static func hitTestTopmostInk(
        at point: CGPoint,
        on page: PDFPage,
        tolerance: CGFloat
    ) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            guard annotation.type == "Ink" else { continue }
            let halfWidth = max(0.5, annotation.border?.lineWidth ?? 2.0) / 2.0
            let threshold = halfWidth + tolerance
            guard annotation.bounds.insetBy(dx: -threshold, dy: -threshold).contains(point) else {
                continue
            }
            let lines = polylines(from: annotation)
            if polylines(lines, hitBy: point, threshold: threshold) {
                return annotation
            }
        }
        return nil
    }

    public static func polylineLength(_ polyline: [CGPoint]) -> CGFloat {
        guard polyline.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for idx in 0..<(polyline.count - 1) {
            total += hypot(polyline[idx + 1].x - polyline[idx].x, polyline[idx + 1].y - polyline[idx].y)
        }
        return total
    }

    /// Splits a polyline by removing all portions inside the circle `(center, radius)`.
    /// Drops resulting fragments shorter than `minimumLength`.
    public static func subtractCircle(
        center: CGPoint,
        radius: CGFloat,
        from polyline: [CGPoint],
        minimumLength: CGFloat = PDFEraserPreferences.minimumFragmentLength
    ) -> (fragments: [[CGPoint]], modified: Bool) {
        guard polyline.count >= 2, radius > 0 else { return ([polyline], false) }
        let rSquared = radius * radius
        var fragments: [[CGPoint]] = []
        var current: [CGPoint] = []
        var modified = false

        func flushCurrent() {
            if current.count >= 2 {
                fragments.append(current)
            }
            current = []
        }

        func appendPoint(_ pt: CGPoint) {
            if let last = current.last {
                if hypot(pt.x - last.x, pt.y - last.y) > 1e-4 {
                    current.append(pt)
                }
            } else {
                current.append(pt)
            }
        }

        for idx in 0..<(polyline.count - 1) {
            let a = polyline[idx]
            let b = polyline[idx + 1]
            let dx = b.x - a.x
            let dy = b.y - a.y
            let segLenSq = dx * dx + dy * dy
            let fx = a.x - center.x
            let fy = a.y - center.y

            if segLenSq < 1e-10 {
                if fx * fx + fy * fy <= rSquared {
                    modified = true
                    flushCurrent()
                } else {
                    appendPoint(a)
                }
                continue
            }

            let qa = segLenSq
            let qb = 2.0 * (fx * dx + fy * dy)
            let qc = fx * fx + fy * fy - rSquared
            let disc = qb * qb - 4.0 * qa * qc

            if disc <= 0 {
                // Segment never enters the circle
                appendPoint(a)
                appendPoint(b)
                continue
            }

            let sqrtDisc = sqrt(disc)
            let t1 = (-qb - sqrtDisc) / (2.0 * qa)
            let t2 = (-qb + sqrtDisc) / (2.0 * qa)
            let e0 = max(0.0, t1)
            let e1 = min(1.0, t2)

            if e0 >= e1 - 1e-7 {
                // Intersection interval is outside [0, 1]
                appendPoint(a)
                appendPoint(b)
                continue
            }

            modified = true
            if e0 > 1e-5 {
                let exitPt = CGPoint(x: a.x + dx * e0, y: a.y + dy * e0)
                appendPoint(a)
                appendPoint(exitPt)
                flushCurrent()
            } else {
                flushCurrent()
            }

            if e1 < 1.0 - 1e-5 {
                let reenterPt = CGPoint(x: a.x + dx * e1, y: a.y + dy * e1)
                appendPoint(reenterPt)
                appendPoint(b)
            }
        }
        flushCurrent()

        guard modified else { return ([polyline], false) }
        let kept = fragments.filter { polylineLength($0) >= minimumLength }
        return (kept, true)
    }

    /// Applies a sequence of eraser circles (sampled points) to a set of polylines.
    public static func subtractCircles(
        centers: [CGPoint],
        radius: CGFloat,
        from polylines: [[CGPoint]],
        minimumLength: CGFloat = PDFEraserPreferences.minimumFragmentLength
    ) -> (fragments: [[CGPoint]], modified: Bool) {
        var current = polylines
        var anyModified = false
        for center in centers {
            guard !current.isEmpty else { break }
            var next: [[CGPoint]] = []
            for line in current {
                let (split, didChange) = subtractCircle(
                    center: center,
                    radius: radius,
                    from: line,
                    minimumLength: minimumLength
                )
                if didChange { anyModified = true }
                next.append(contentsOf: split)
            }
            current = next
        }
        return (current, anyModified)
    }

    /// Creates a new Ink `PDFAnnotation` for a single vector fragment, preserving color, opacity, and line width.
    public static func makeInkAnnotation(
        from points: [CGPoint],
        copyingStyleFrom template: PDFAnnotation
    ) -> PDFAnnotation? {
        makeInkAnnotation(from: points, color: template.color, lineWidth: max(0.5, template.border?.lineWidth ?? 2.0))
    }

    /// Creates an Ink `PDFAnnotation` through `points` (page space), padded so the stroke isn't clipped.
    public static func makeInkAnnotation(from points: [CGPoint], color: NSColor, lineWidth: CGFloat) -> PDFAnnotation? {
        guard points.count >= 2 else { return nil }
        var minX = points[0].x, maxX = points[0].x
        var minY = points[0].y, maxY = points[0].y
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let padding = lineWidth * 2
        let bounds = CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(4, (maxX - minX) + padding * 2),
            height: max(4, (maxY - minY) + padding * 2)
        )

        let path = NSBezierPath()
        path.move(to: CGPoint(x: points[0].x - bounds.minX, y: points[0].y - bounds.minY))
        for p in points.dropFirst() {
            path.line(to: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY))
        }

        let border = PDFBorder()
        border.lineWidth = lineWidth

        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.color = color
        annotation.border = border
        annotation.add(path)
        return annotation
    }

    /// Replaces `original` on `page` with `replacements` while preserving exact annotation z-order.
    public static func replaceAnnotationPreservingZOrder(
        _ original: PDFAnnotation,
        with replacements: [PDFAnnotation],
        on page: PDFPage
    ) {
        let existing = page.annotations
        guard let index = existing.firstIndex(where: { $0 === original }) else { return }
        let trailing = Array(existing[(index + 1)...])
        for ann in trailing {
            page.removeAnnotation(ann)
        }
        page.removeAnnotation(original)
        for rep in replacements {
            page.addAnnotation(rep)
        }
        for ann in trailing {
            page.addAnnotation(ann)
        }
    }

    /// Replaces all annotations on `page` with `orderedAnnotations` in exact z-order (used by undo/redo).
    public static func setAnnotationsPreservingZOrder(_ orderedAnnotations: [PDFAnnotation], on page: PDFPage) {
        let current = page.annotations
        for ann in current {
            page.removeAnnotation(ann)
        }
        for ann in orderedAnnotations {
            page.addAnnotation(ann)
        }
    }
}
