import AppKit
import QuartzCore

/// The wipe shared by every document that changes between light and dark: a picture of the old look
/// lies over the new one and is taken away from the top of the screen to its bottom.
public enum AppearanceSweep {
    public static let duration: CFTimeInterval = 0.32
    /// Width of the soft edge, as a share of the covered height.
    public static let edge: CGFloat = 0.35

    @MainActor
    public static func wipe(
        _ cover: CALayer, duration: CFTimeInterval = duration, edge: CGFloat = edge,
        completion: @escaping @MainActor () -> Void
    ) {
        let height = cover.bounds.height
        let band = height * edge
        let length = height + band
        // The screen's top is at y = 0 in flipped layer geometry and at y = height otherwise.
        let flipped = cover.contentsAreFlipped()
        let mask = CAGradientLayer()
        mask.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)]
        mask.locations = [0, NSNumber(value: height / length), 1]
        mask.startPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)   // Opaque, at the bottom of the screen.
        mask.endPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)     // Clear, at its top.
        mask.bounds = CGRect(x: 0, y: 0, width: cover.bounds.width, height: length)
        let start = flipped ? (height - band) / 2 : length / 2
        let end = flipped ? height + length / 2 : -length / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { completion() }
        }
        // The end position is set on the mask too, or the old look returns for a frame.
        mask.position = CGPoint(x: cover.bounds.midX, y: end)
        cover.mask = mask
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = start
        animation.toValue = end
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Or the end position shows for the frame before the animation takes over.
        animation.fillMode = .backwards
        mask.add(animation, forKey: "wave")
        CATransaction.commit()
    }
}
