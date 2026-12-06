import AppKit
import SwiftUI

/// Configures the macOS window chrome so the traffic lights sit vertically centered
/// inside the custom-height title bar and tracks key-window changes for reliable shortcuts.
struct WindowChromeConfigurator: NSViewRepresentable {
    let titleBarHeight: CGFloat
    var onBecomeKey: () -> Void
    var onFullScreenChanged: (Bool, CGFloat) -> Void
    var shouldMaximizeOnDoubleClick: (CGPoint) -> Bool
    var onEscapePressed: () -> Bool
    var onOptionArrowStep: (Int) -> Bool
    var onNumberKeyPressed: (Int) -> Bool
    var onCtrlTabPressed: (Bool) -> Bool
    var onCtrlShiftArrow: (Int) -> Bool
    var onControlReleased: () -> Void
    var onWindowAttached: (NSWindow) -> Void
    var onWindowClosed: () -> Void

    init(
        titleBarHeight: CGFloat = 42,
        onBecomeKey: @escaping () -> Void = {},
        onFullScreenChanged: @escaping (Bool, CGFloat) -> Void = { _, _ in },
        shouldMaximizeOnDoubleClick: @escaping (CGPoint) -> Bool = { _ in true },
        onEscapePressed: @escaping () -> Bool = { false },
        onOptionArrowStep: @escaping (Int) -> Bool = { _ in false },
        onNumberKeyPressed: @escaping (Int) -> Bool = { _ in false },
        onCtrlTabPressed: @escaping (Bool) -> Bool = { _ in false },
        onCtrlShiftArrow: @escaping (Int) -> Bool = { _ in false },
        onControlReleased: @escaping () -> Void = {},
        onWindowAttached: @escaping (NSWindow) -> Void = { _ in },
        onWindowClosed: @escaping () -> Void = {}
    ) {
        self.titleBarHeight = titleBarHeight
        self.onBecomeKey = onBecomeKey
        self.onFullScreenChanged = onFullScreenChanged
        self.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
        self.onEscapePressed = onEscapePressed
        self.onOptionArrowStep = onOptionArrowStep
        self.onNumberKeyPressed = onNumberKeyPressed
        self.onCtrlTabPressed = onCtrlTabPressed
        self.onCtrlShiftArrow = onCtrlShiftArrow
        self.onControlReleased = onControlReleased
        self.onWindowAttached = onWindowAttached
        self.onWindowClosed = onWindowClosed
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            titleBarHeight: titleBarHeight,
            onBecomeKey: onBecomeKey,
            onFullScreenChanged: onFullScreenChanged,
            shouldMaximizeOnDoubleClick: shouldMaximizeOnDoubleClick,
            onEscapePressed: onEscapePressed,
            onOptionArrowStep: onOptionArrowStep,
            onNumberKeyPressed: onNumberKeyPressed,
            onCtrlTabPressed: onCtrlTabPressed,
            onCtrlShiftArrow: onCtrlShiftArrow,
            onControlReleased: onControlReleased,
            onWindowAttached: onWindowAttached,
            onWindowClosed: onWindowClosed
        )
    }

    func makeNSView(context: Context) -> ChromeObserverNSView {
        let view = ChromeObserverNSView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ChromeObserverNSView, context: Context) {
        context.coordinator.titleBarHeight = titleBarHeight
        context.coordinator.onBecomeKey = onBecomeKey
        context.coordinator.onFullScreenChanged = onFullScreenChanged
        context.coordinator.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
        context.coordinator.onEscapePressed = onEscapePressed
        context.coordinator.onOptionArrowStep = onOptionArrowStep
        context.coordinator.onNumberKeyPressed = onNumberKeyPressed
        context.coordinator.onCtrlTabPressed = onCtrlTabPressed
        context.coordinator.onCtrlShiftArrow = onCtrlShiftArrow
        context.coordinator.onControlReleased = onControlReleased
        context.coordinator.onWindowAttached = onWindowAttached
        context.coordinator.onWindowClosed = onWindowClosed
        if let window = nsView.window {
            context.coordinator.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var titleBarHeight: CGFloat
        var onBecomeKey: () -> Void
        var onFullScreenChanged: (Bool, CGFloat) -> Void
        var shouldMaximizeOnDoubleClick: (CGPoint) -> Bool
        var onEscapePressed: () -> Bool
        var onOptionArrowStep: (Int) -> Bool
        var onNumberKeyPressed: (Int) -> Bool
        var onCtrlTabPressed: (Bool) -> Bool
        var onCtrlShiftArrow: (Int) -> Bool
        var onControlReleased: () -> Void
        var onWindowAttached: (NSWindow) -> Void
        var onWindowClosed: () -> Void
        private weak var observedWindow: NSWindow?
        private var preZoomFrame: NSRect?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        nonisolated(unsafe) private var mouseDownMonitor: Any?
        nonisolated(unsafe) private var keyDownMonitor: Any?
        nonisolated(unsafe) private var flagsChangedMonitor: Any?

        init(
            titleBarHeight: CGFloat,
            onBecomeKey: @escaping () -> Void,
            onFullScreenChanged: @escaping (Bool, CGFloat) -> Void,
            shouldMaximizeOnDoubleClick: @escaping (CGPoint) -> Bool,
            onEscapePressed: @escaping () -> Bool,
            onOptionArrowStep: @escaping (Int) -> Bool,
            onNumberKeyPressed: @escaping (Int) -> Bool,
            onCtrlTabPressed: @escaping (Bool) -> Bool,
            onCtrlShiftArrow: @escaping (Int) -> Bool,
            onControlReleased: @escaping () -> Void,
            onWindowAttached: @escaping (NSWindow) -> Void,
            onWindowClosed: @escaping () -> Void
        ) {
            self.titleBarHeight = titleBarHeight
            self.onBecomeKey = onBecomeKey
            self.onFullScreenChanged = onFullScreenChanged
            self.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
            self.onEscapePressed = onEscapePressed
            self.onOptionArrowStep = onOptionArrowStep
            self.onNumberKeyPressed = onNumberKeyPressed
            self.onCtrlTabPressed = onCtrlTabPressed
            self.onCtrlShiftArrow = onCtrlShiftArrow
            self.onControlReleased = onControlReleased
            self.onWindowAttached = onWindowAttached
            self.onWindowClosed = onWindowClosed
        }

        deinit {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            if let monitor = mouseDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
            if let monitor = keyDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
            if let monitor = flagsChangedMonitor {
                NSEvent.removeMonitor(monitor)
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

                window.appearance = NSAppearance(named: .darkAqua)
                window.backgroundColor = NSColor(calibratedRed: 0.094, green: 0.094, blue: 0.096, alpha: 1.0)
                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.isRestorable = false
                window.styleMask.insert(.fullSizeContentView)

                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    NSWindow.didResizeNotification,
                    NSWindow.didEndLiveResizeNotification,
                    NSWindow.didChangeScreenNotification,
                    NSWindow.didEnterFullScreenNotification,
                    NSWindow.didExitFullScreenNotification,
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.willCloseNotification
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
                        } else if notif.name == NSWindow.willCloseNotification {
                            MainActor.assumeIsolated {
                                self.onWindowClosed()
                            }
                            return
                        } else if notif.name == NSWindow.didEnterFullScreenNotification {
                            MainActor.assumeIsolated {
                                self.notifyFullScreenState(for: window, overrideFS: true)
                            }
                        } else if notif.name == NSWindow.didExitFullScreenNotification {
                            MainActor.assumeIsolated {
                                self.notifyFullScreenState(for: window, overrideFS: false)
                            }
                        } else if notif.name == NSWindow.didChangeScreenNotification || notif.name == NSWindow.didResizeNotification {
                            MainActor.assumeIsolated {
                                self.notifyFullScreenState(for: window, overrideFS: nil)
                            }
                        }
                        MainActor.assumeIsolated {
                            self.alignTrafficLights(in: window)
                        }
                    }
                    observers.append(token)
                }

                onWindowAttached(window)

                if window.isKeyWindow {
                    onBecomeKey()
                }
                notifyFullScreenState(for: window, overrideFS: nil)

                if mouseDownMonitor == nil {
                    mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                        guard let self,
                              let win = self.observedWindow,
                              event.window === win,
                              event.clickCount == 2 else {
                            return event
                        }
                        let yFromTop = win.frame.height - event.locationInWindow.y
                        guard !win.styleMask.contains(.fullScreen), win.attachedSheet == nil,
                              yFromTop >= 0, yFromTop <= self.titleBarHeight else {
                            return event
                        }
                        let hitView = win.contentView?.hitTest(event.locationInWindow)
                        if hitView is NSControl {
                            return event
                        }
                        if event.locationInWindow.x < 78 {
                            return event
                        }
                        if self.shouldMaximizeOnDoubleClick(CGPoint(x: event.locationInWindow.x, y: yFromTop)) {
                            if self.performSystemTitleBarDoubleClickAction(in: win) {
                                return nil
                            }
                        }
                        return event
                    }
                }
                if keyDownMonitor == nil {
                    keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                        guard let self,
                              let win = self.observedWindow,
                              event.window === win else {
                            return event
                        }
                        let modifiers = event.modifierFlags
                            .intersection(.deviceIndependentFlagsMask)
                            .intersection([.command, .option, .control, .shift])

                        // Ctrl+Tab / Ctrl+Shift+Tab: window-scoped MRU tab switcher
                        if event.keyCode == 48 && (modifiers == .control || modifiers == [.control, .shift]) {
                            let backward = modifiers.contains(.shift)
                            if self.onCtrlTabPressed(backward) {
                                return nil
                            }
                        }

                        // Esc (keyCode 53): deselect persistent annotation tools / popups / switcher
                        if event.keyCode == 53 && (modifiers.isEmpty || modifiers == .control) {
                            if self.onEscapePressed() {
                                return nil
                            }
                            return event
                        }

                        // Numeric hotkeys 1..9 (when e.g. welcome countdown overlay is active)
                        if modifiers.isEmpty,
                           !(win.firstResponder is NSTextView),
                           let chars = event.charactersIgnoringModifiers,
                           chars.count == 1,
                           let digit = Int(chars),
                           (1...9).contains(digit) {
                            if self.onNumberKeyPressed(digit) {
                                return nil
                            }
                        }

                        // Option + Up (126) / Option + Down (125): cycle annotation tool color
                        if modifiers == .option && (event.keyCode == 126 || event.keyCode == 125) {
                            if win.firstResponder is NSTextView {
                                return event
                            }
                            let delta = event.keyCode == 126 ? -1 : 1
                            if self.onOptionArrowStep(delta) {
                                return nil
                            }
                        }

                        // Ctrl + Shift + Left (123) / Right (124): reorder active tab left/right
                        if modifiers == [.control, .shift] && (event.keyCode == 123 || event.keyCode == 124) {
                            if win.firstResponder is NSTextView {
                                return event
                            }
                            let direction = event.keyCode == 123 ? -1 : 1
                            if self.onCtrlShiftArrow(direction) {
                                return nil
                            }
                        }

                        return event
                    }
                }
                if flagsChangedMonitor == nil {
                    flagsChangedMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                        guard let self,
                              let win = self.observedWindow,
                              event.window === win else {
                            return event
                        }
                        if !event.modifierFlags.contains(.control) {
                            self.onControlReleased()
                        }
                        return event
                    }
                }
            }

            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.alignTrafficLights(in: window)
            }
        }

        private func performSystemTitleBarDoubleClickAction(in win: NSWindow) -> Bool {
            let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
            switch action {
            case "Minimize":
                win.performMiniaturize(nil)
                return true
            case "None":
                return false
            default:
                animatedToggleMaximize(in: win)
                return true
            }
        }

        private func animatedToggleMaximize(in win: NSWindow) {
            guard let screen = win.screen ?? NSScreen.main else {
                win.zoom(nil)
                return
            }
            let targetMax = screen.visibleFrame
            let isAlreadyMaximized = abs(win.frame.width - targetMax.width) < 6
                && abs(win.frame.height - targetMax.height) < 6
            let targetFrame: NSRect
            if isAlreadyMaximized, let saved = preZoomFrame {
                preZoomFrame = nil
                targetFrame = saved
            } else {
                preZoomFrame = win.frame
                targetFrame = targetMax
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                win.animator().setFrame(targetFrame, display: true)
            }
        }

        private func notifyFullScreenState(for window: NSWindow, overrideFS: Bool?) {
            let isFS = overrideFS ?? window.styleMask.contains(.fullScreen)
            let screenTop = window.screen?.safeAreaInsets.top ?? 0
            let inset: CGFloat = isFS ? max(24, screenTop > 0 ? screenTop + 6 : 24) : 0
            onFullScreenChanged(isFS, inset)
        }

        func alignTrafficLights(in window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            // Center buttons at `titleBarHeight / 2` below the top edge of the window.
            let targetCenterInWindowY = window.frame.height - (titleBarHeight / 2.0)

            for (index, type) in buttonTypes.enumerated() {
                guard let button = window.standardWindowButton(type),
                      let superview = button.superview else { continue }

                let verticalMargin = round((titleBarHeight - button.frame.height) / 2.0)
                let targetWindowX = verticalMargin + CGFloat(index) * 20.0
                let convertedPoint = superview.convert(NSPoint(x: targetWindowX, y: targetCenterInWindowY), from: nil)
                var origin = button.frame.origin
                origin.x = round(convertedPoint.x)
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
                    let refreshedPoint = superview.convert(NSPoint(x: targetWindowX, y: targetCenterInWindowY), from: nil)
                    origin.x = round(refreshedPoint.x)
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
