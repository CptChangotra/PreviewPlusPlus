import AppKit

/// Blinks Vim's block cursor at the Mac's own caret speed. AppKit only blinks its thin caret.
@MainActor
final class CursorBlink {
    private(set) var isShown = true
    private var timer: Timer?
    private let redraw: () -> Void

    var isRunning: Bool { timer != nil }

    init(redraw: @escaping () -> Void) { self.redraw = redraw }

    isolated deinit { timer?.invalidate() }

    /// Shows the cursor at once, so it stays visible while it moves, and blinks from there.
    func restart() {
        stop()
        schedule()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if !isShown {
            isShown = true
            redraw()
        }
    }

    private func schedule() {
        guard let period = Self.period(shown: isShown) else { return }
        let timer = Timer(timeInterval: period, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isShown.toggle()
                self.redraw()
                self.schedule()
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Nil when blinking is turned off with the Mac's own defaults.
    static func period(shown: Bool, defaults: UserDefaults = .standard) -> TimeInterval? {
        let off = defaults.object(forKey: "NSTextInsertionPointBlinkPeriodOff") as? Double ?? 500
        let on = defaults.object(forKey: "NSTextInsertionPointBlinkPeriodOn") as? Double ?? 500
        guard off > 0, on > 0, on < 10_000 else { return nil }
        return max(100, shown ? on : off) / 1000
    }
}
