import CoreGraphics
import Foundation

public struct WindowPlacementCalculator: Sendable {
    public static let defaultPreferredSize = CGSize(width: 1180, height: 760)
    public static let defaultMinimumSize = CGSize(width: 640, height: 500)
    public static let defaultCascadeOffset = CGSize(width: 80, height: 56)
    public static let minimumNoticeableSeparation: CGFloat = 48

    /// Computes the frame for a newly opened window without moving or resizing any existing windows.
    /// The first window centers on the primary screen; subsequent windows open at a noticeable
    /// diagonal offset from `anchorFrame` (or the most recent visible window), staying inside screen bounds.
    public static func nextFrame(
        existingFrames: [CGRect],
        anchorFrame: CGRect? = nil,
        visibleScreens: [CGRect],
        preferredSize: CGSize = defaultPreferredSize,
        cascadeOffset: CGSize = defaultCascadeOffset
    ) -> CGRect {
        let screens = visibleScreens.filter { $0.width > 0 && $0.height > 0 }
        guard let primaryScreen = screens.first else {
            return CGRect(origin: .zero, size: preferredSize)
        }

        let targetSize = CGSize(
            width: min(preferredSize.width, floor(primaryScreen.width)),
            height: min(preferredSize.height, floor(primaryScreen.height))
        )

        let relevantExisting = existingFrames.filter { frame in
            screens.contains { $0.intersects(frame) }
        }
        guard !relevantExisting.isEmpty else {
            return centeredRect(size: targetSize, in: primaryScreen)
        }

        let screen = primaryScreen
        let anchor = (anchorFrame.flatMap { $0.intersects(screen) ? $0 : nil })
            ?? existingFrames.last(where: { $0.intersects(screen) })
            ?? relevantExisting[0]

        let candidates = buildOffsetCandidates(
            anchor: anchor,
            size: targetSize,
            in: screen,
            step: cascadeOffset
        )

        // Prefer a clear two-axis diagonal stagger from the anchor first so windows never line up flush.
        for candidate in candidates where isNoticeablyOffset(candidate, fromAll: relevantExisting) {
            let deltaX = abs(candidate.minX - anchor.minX)
            let deltaY = abs(candidate.maxY - anchor.maxY)
            if deltaX >= 32 && deltaY >= 24 {
                return candidate
            }
        }

        // Otherwise pick the first stepped offset that gives clear overall separation from all open windows.
        for candidate in candidates {
            if isNoticeablyOffset(candidate, fromAll: relevantExisting) {
                return candidate
            }
        }

        // If the screen holds many staggered windows already, pick whichever candidate maximizes top-left separation.
        return candidates.max { lhs, rhs in
            let lhsMinDist = minimumTopLeftDistance(lhs, fromAll: relevantExisting)
            let rhsMinDist = minimumTopLeftDistance(rhs, fromAll: relevantExisting)
            if abs(lhsMinDist - rhsMinDist) > 1 {
                return lhsMinDist < rhsMinDist
            }
            return totalIntersectionArea(lhs, against: relevantExisting)
                > totalIntersectionArea(rhs, against: relevantExisting)
        } ?? centeredRect(size: targetSize, in: screen)
    }

    private static func buildOffsetCandidates(
        anchor: CGRect,
        size: CGSize,
        in screen: CGRect,
        step: CGSize
    ) -> [CGRect] {
        // Directions ordered in screen top-left perception (Cocoa +Y is up, so -step.height steps down).
        let directions: [(CGFloat, CGFloat)] = [
            (step.width, -step.height),   // down-right
            (step.width, step.height),    // up-right
            (-step.width, -step.height),  // down-left
            (-step.width, step.height),   // up-left
            (step.width, 0),              // pure right
            (-step.width, 0),             // pure left
            (0, -step.height),            // pure down
            (0, step.height),             // pure up
        ]

        var candidates: [CGRect] = []
        var seenOrigins: [CGPoint] = []

        func appendUnique(_ rect: CGRect) {
            if !seenOrigins.contains(where: { abs($0.x - rect.minX) < 1 && abs($0.y - rect.minY) < 1 }) {
                seenOrigins.append(rect.origin)
                candidates.append(rect)
            }
        }

        // Try direct cascade steps outward from the active window first.
        for multiplier in 1...4 {
            let scale = CGFloat(multiplier)
            for (dx, dy) in directions {
                let topLeftX = anchor.minX + dx * scale
                let topLeftY = anchor.maxY + dy * scale
                let origin = CGPoint(x: topLeftX, y: topLeftY - size.height)
                appendUnique(clampedRect(size: size, origin: origin, in: screen))
            }
        }

        // Wrap / corner anchors if edges prevent diagonal expansion.
        let cornerOrigins: [CGPoint] = [
            CGPoint(x: screen.minX + 24, y: screen.maxY - size.height - 20),
            CGPoint(x: screen.maxX - size.width - 24, y: screen.minY + 20),
            CGPoint(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 20),
            CGPoint(x: screen.minX + 24, y: screen.minY + 20),
            centeredRect(size: size, in: screen).origin,
        ]
        for origin in cornerOrigins {
            appendUnique(clampedRect(size: size, origin: origin, in: screen))
        }

        return candidates
    }

    private static func isNoticeablyOffset(_ candidate: CGRect, fromAll existing: [CGRect]) -> Bool {
        existing.allSatisfy { frame in
            topLeftDistance(candidate, frame) >= minimumNoticeableSeparation
        }
    }

    private static func minimumTopLeftDistance(_ candidate: CGRect, fromAll existing: [CGRect]) -> CGFloat {
        existing.map { topLeftDistance(candidate, $0) }.min() ?? .greatestFiniteMagnitude
    }

    private static func topLeftDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        hypot(lhs.minX - rhs.minX, lhs.maxY - rhs.maxY)
    }

    private static func totalIntersectionArea(_ candidate: CGRect, against existing: [CGRect]) -> CGFloat {
        existing.reduce(CGFloat.zero) { sum, frame in
            let intersection = frame.intersection(candidate)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
                return sum
            }
            return sum + (intersection.width * intersection.height)
        }
    }

    private static func centeredRect(size: CGSize, in bounds: CGRect) -> CGRect {
        let clampedSize = CGSize(
            width: min(size.width, floor(bounds.width)),
            height: min(size.height, floor(bounds.height))
        )
        let origin = CGPoint(
            x: floor(bounds.minX + (bounds.width - clampedSize.width) / 2),
            y: floor(bounds.minY + (bounds.height - clampedSize.height) / 2)
        )
        return CGRect(origin: origin, size: clampedSize)
    }

    private static func clampedRect(size: CGSize, origin: CGPoint, in bounds: CGRect) -> CGRect {
        let width = min(size.width, floor(bounds.width))
        let height = min(size.height, floor(bounds.height))
        let minX = bounds.minX
        let maxX = max(minX, bounds.maxX - width)
        let minY = bounds.minY
        let maxY = max(minY, bounds.maxY - height)
        return CGRect(
            x: floor(min(max(origin.x, minX), maxX)),
            y: floor(min(max(origin.y, minY), maxY)),
            width: floor(width),
            height: floor(height)
        )
    }
}
