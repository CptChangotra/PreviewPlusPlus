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

    /// Clamps a saved window frame onto the nearest visible screen while enforcing `minimumSize`.
    /// Prevents windows saved on a disconnected external monitor from opening off-screen.
    public static func clampedFrame(
        _ savedFrame: CGRect,
        visibleScreens: [CGRect],
        minimumSize: CGSize = defaultMinimumSize
    ) -> CGRect {
        let screens = visibleScreens.filter { $0.width > 0 && $0.height > 0 }
        let safeWidth = savedFrame.width.isFinite ? max(savedFrame.width, minimumSize.width) : defaultPreferredSize.width
        let safeHeight = savedFrame.height.isFinite ? max(savedFrame.height, minimumSize.height) : defaultPreferredSize.height

        guard !screens.isEmpty else {
            return CGRect(
                x: savedFrame.origin.x.isFinite ? floor(savedFrame.origin.x) : 0,
                y: savedFrame.origin.y.isFinite ? floor(savedFrame.origin.y) : 0,
                width: floor(safeWidth),
                height: floor(safeHeight)
            )
        }

        let targetScreen = bestMatchingScreen(for: savedFrame, among: screens)
        let clampedW = min(max(safeWidth, min(minimumSize.width, floor(targetScreen.width))), floor(targetScreen.width))
        let clampedH = min(max(safeHeight, min(minimumSize.height, floor(targetScreen.height))), floor(targetScreen.height))
        let origin = CGPoint(
            x: savedFrame.origin.x.isFinite ? savedFrame.origin.x : targetScreen.minX,
            y: savedFrame.origin.y.isFinite ? savedFrame.origin.y : targetScreen.minY
        )
        return clampedRect(size: CGSize(width: clampedW, height: clampedH), origin: origin, in: targetScreen)
    }

    private static func bestMatchingScreen(for frame: CGRect, among screens: [CGRect]) -> CGRect {
        var bestIntersecting: (screen: CGRect, area: CGFloat)?
        for screen in screens {
            let intersection = screen.intersection(frame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            if bestIntersecting == nil || area > bestIntersecting!.area {
                bestIntersecting = (screen, area)
            }
        }
        if let bestIntersecting {
            return bestIntersecting.screen
        }

        let centerX = frame.origin.x.isFinite && frame.size.width.isFinite ? frame.midX : screens[0].midX
        let centerY = frame.origin.y.isFinite && frame.size.height.isFinite ? frame.midY : screens[0].midY
        return screens.min { lhs, rhs in
            let dL = hypot(lhs.midX - centerX, lhs.midY - centerY)
            let dR = hypot(rhs.midX - centerX, rhs.midY - centerY)
            return dL < dR
        } ?? screens[0]
    }
}

public extension Notification.Name {
    static let previewPlusPlusDividerLiveResizeWillStart = Notification.Name("PreviewPlusPlus.DividerLiveResizeWillStart")
    static let previewPlusPlusDividerLiveResizeDidEnd = Notification.Name("PreviewPlusPlus.DividerLiveResizeDidEnd")
}
