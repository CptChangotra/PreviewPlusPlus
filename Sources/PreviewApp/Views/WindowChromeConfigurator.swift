import AppKit
import SwiftUI

/// Configures the macOS window chrome so the traffic lights sit vertically centered
/// inside the custom-height title bar and tracks key-window changes for reliable shortcuts.
struct WindowChromeConfigurator: NSViewRepresentable {
    let titleBarHeight: CGFloat
    var onBecomeKey: () -> Void

    init(titleBarHeight: CGFloat = 42, onBecomeKey: @escaping () -> Void = {}) {
        self.titleBarHeight = titleBarHeight
        self.onBecomeKey = onBecomeKey
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(titleBarHeight: titleBarHeight, onBecomeKey: onBecomeKey)
    }

    func makeNSView(context: Context) -> ChromeObserverNSView {
        let view = ChromeObserverNSView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ChromeObserverNSView, context: Context) {
        context.coordinator.titleBarHeight = titleBarHeight
        context.coordinator.onBecomeKey = onBecomeKey
        if let window = nsView.window {
            context.coordinator.alignTrafficLights(in: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var titleBarHeight: CGFloat
        var onBecomeKey: () -> Void
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        init(titleBarHeight: CGFloat, onBecomeKey: @escaping () -> Void) {
            self.titleBarHeight = titleBarHeight
            self.onBecomeKey = onBecomeKey
        }

        deinit {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func attach(to window: NSWindow?) {
            guard let window else { return }
            if observedWindow !== window {
                for token in observers {
                    NotificationCenter.default.removeObserver(token)
                }
                observers.removeAll()
                observedWindow = window

                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.styleMask.insert(.fullSizeContentView)

                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    NSWindow.didResizeNotification,
                    NSWindow.didEndLiveResizeNotification,
                    NSWindow.didExitFullScreenNotification,
                    NSWindow.didBecomeKeyNotification
                ]
                for name in names {
                    let token = center.addObserver(
                        forName: name,
                        object: window,
                        queue: .main
                    ) { [weak self, weak window] notif in
                        guard let self, let window else { return }
                        if notif.name == NSWindow.didBecomeKeyNotification {
                            MainActor.assumeIsolated {
                                self.onBecomeKey()
                            }
                        }
                        MainActor.assumeIsolated {
                            self.alignTrafficLights(in: window)
                        }
                    }
                    observers.append(token)
                }

                if window.isKeyWindow {
                    onBecomeKey()
                }
            }

            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.alignTrafficLights(in: window)
            }
        }

        func alignTrafficLights(in window: NSWindow) {
            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            // Center buttons at `titleBarHeight / 2` below the top edge of the window.
            let targetCenterInWindowY = window.frame.height - (titleBarHeight / 2.0)

            for type in buttonTypes {
                guard let button = window.standardWindowButton(type),
                      let superview = button.superview else { continue }

                let convertedPoint = superview.convert(NSPoint(x: 0, y: targetCenterInWindowY), from: nil)
                var origin = button.frame.origin
                origin.y = round(convertedPoint.y - (button.frame.height / 2.0))
                button.setFrameOrigin(origin)

                // Only expand superview/container if the centered button would otherwise clip.
                let needsTopExpand = origin.y < 0
                let needsBottomExpand = (origin.y + button.frame.height) > superview.bounds.height
                if needsTopExpand || needsBottomExpand {
                    if let container = superview.superview, container.frame.height < titleBarHeight {
                        let delta = titleBarHeight - container.frame.height
                        var cf = container.frame
                        cf.origin.y -= delta
                        cf.size.height = titleBarHeight
                        container.frame = cf
                    }
                    if superview.frame.height < titleBarHeight {
                        var sf = superview.frame
                        if !superview.isFlipped {
                            sf.origin.y = (superview.superview?.bounds.height ?? titleBarHeight) - titleBarHeight
                        }
                        sf.size.height = titleBarHeight
                        superview.frame = sf
                    }
                    let refreshedPoint = superview.convert(NSPoint(x: 0, y: targetCenterInWindowY), from: nil)
                    origin.y = round(refreshedPoint.y - (button.frame.height / 2.0))
                    button.setFrameOrigin(origin)
                }
            }
        }
    }
}

final class ChromeObserverNSView: NSView {
    weak var coordinator: WindowChromeConfigurator.Coordinator?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        coordinator?.attach(to: window)
    }

    override func layout() {
        super.layout()
        if let window {
            coordinator?.alignTrafficLights(in: window)
        }
    }
}
