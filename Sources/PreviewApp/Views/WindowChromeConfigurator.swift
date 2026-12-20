import AppKit
import PreviewPDF
import PreviewTerminal
import SwiftUI

/// Tracks workspace window events and coordinates custom title bar interactions.
struct WindowChromeConfigurator: NSViewRepresentable {
    let titleBarHeight: CGFloat
    let titleBarTopInset: CGFloat
    let titleBarOrigin: CGPoint
    var onBecomeKey: () -> Void
    var onFullScreenChanged: (Bool, CGFloat) -> Void
    var shouldMaximizeOnDoubleClick: (CGPoint) -> Bool
    var onEscapePressed: () -> Bool
    var onOptionArrowStep: (Int) -> Bool
    var onNumberKeyPressed: (Int) -> Bool
    var onStartupBooksToggle: () -> Bool
    var onCtrlTabPressed: (Bool) -> Bool
    /// A key pressed while the tab switcher is open.
    var onTabSwitcherKey: (NSEvent) -> Bool
    var onVimKey: (NSEvent, NSWindow) -> NSEvent?
    var onCtrlShiftArrow: (Int) -> Bool
    var onNavigateHistory: (Int) -> Bool
    var onPDFArrowPressed: (MoveCommandDirection) -> Bool
    var onControlReleased: () -> Void
    var onUndoStateChanged: () -> Void
    var onWindowAttached: (NSWindow) -> Void
    var onWindowFrameChanged: (NSWindow) -> Void
    var onWindowWillClose: (NSWindow) -> Void
    var onWindowClosed: () -> Void

    init(
        titleBarHeight: CGFloat = AppGlassLayout.headerHeight,
        titleBarTopInset: CGFloat = 8,
        titleBarOrigin: CGPoint = .zero,
        onBecomeKey: @escaping () -> Void = {},
        onFullScreenChanged: @escaping (Bool, CGFloat) -> Void = { _, _ in },
        shouldMaximizeOnDoubleClick: @escaping (CGPoint) -> Bool = { _ in true },
        onEscapePressed: @escaping () -> Bool = { false },
        onOptionArrowStep: @escaping (Int) -> Bool = { _ in false },
        onNumberKeyPressed: @escaping (Int) -> Bool = { _ in false },
        onStartupBooksToggle: @escaping () -> Bool = { false },
        onCtrlTabPressed: @escaping (Bool) -> Bool = { _ in false },
        onTabSwitcherKey: @escaping (NSEvent) -> Bool = { _ in false },
        onVimKey: @escaping (NSEvent, NSWindow) -> NSEvent? = { event, _ in event },
        onCtrlShiftArrow: @escaping (Int) -> Bool = { _ in false },
        onNavigateHistory: @escaping (Int) -> Bool = { _ in false },
        onPDFArrowPressed: @escaping (MoveCommandDirection) -> Bool = { _ in false },
        onControlReleased: @escaping () -> Void = {},
        onUndoStateChanged: @escaping () -> Void = {},
        onWindowAttached: @escaping (NSWindow) -> Void = { _ in },
        onWindowFrameChanged: @escaping (NSWindow) -> Void = { _ in },
        onWindowWillClose: @escaping (NSWindow) -> Void = { _ in },
        onWindowClosed: @escaping () -> Void = {}
    ) {
        self.titleBarHeight = titleBarHeight
        self.titleBarTopInset = titleBarTopInset
        self.titleBarOrigin = titleBarOrigin
        self.onBecomeKey = onBecomeKey
        self.onFullScreenChanged = onFullScreenChanged
        self.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
        self.onEscapePressed = onEscapePressed
        self.onOptionArrowStep = onOptionArrowStep
        self.onNumberKeyPressed = onNumberKeyPressed
        self.onStartupBooksToggle = onStartupBooksToggle
        self.onCtrlTabPressed = onCtrlTabPressed
        self.onTabSwitcherKey = onTabSwitcherKey
        self.onVimKey = onVimKey
        self.onCtrlShiftArrow = onCtrlShiftArrow
        self.onNavigateHistory = onNavigateHistory
        self.onPDFArrowPressed = onPDFArrowPressed
        self.onControlReleased = onControlReleased
        self.onUndoStateChanged = onUndoStateChanged
        self.onWindowAttached = onWindowAttached
        self.onWindowFrameChanged = onWindowFrameChanged
        self.onWindowWillClose = onWindowWillClose
        self.onWindowClosed = onWindowClosed
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            titleBarHeight: titleBarHeight,
            titleBarTopInset: titleBarTopInset,
            titleBarOrigin: titleBarOrigin,
            onBecomeKey: onBecomeKey,
            onFullScreenChanged: onFullScreenChanged,
            shouldMaximizeOnDoubleClick: shouldMaximizeOnDoubleClick,
            onEscapePressed: onEscapePressed,
            onOptionArrowStep: onOptionArrowStep,
            onNumberKeyPressed: onNumberKeyPressed,
            onStartupBooksToggle: onStartupBooksToggle,
            onCtrlTabPressed: onCtrlTabPressed,
            onTabSwitcherKey: onTabSwitcherKey,
            onVimKey: onVimKey,
            onCtrlShiftArrow: onCtrlShiftArrow,
            onNavigateHistory: onNavigateHistory,
            onPDFArrowPressed: onPDFArrowPressed,
            onControlReleased: onControlReleased,
            onUndoStateChanged: onUndoStateChanged,
            onWindowAttached: onWindowAttached,
            onWindowFrameChanged: onWindowFrameChanged,
            onWindowWillClose: onWindowWillClose,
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
        context.coordinator.titleBarTopInset = titleBarTopInset
        context.coordinator.titleBarOrigin = titleBarOrigin
        context.coordinator.onBecomeKey = onBecomeKey
        context.coordinator.onFullScreenChanged = onFullScreenChanged
        context.coordinator.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
        context.coordinator.onEscapePressed = onEscapePressed
        context.coordinator.onOptionArrowStep = onOptionArrowStep
        context.coordinator.onNumberKeyPressed = onNumberKeyPressed
        context.coordinator.onStartupBooksToggle = onStartupBooksToggle
        context.coordinator.onCtrlTabPressed = onCtrlTabPressed
        context.coordinator.onTabSwitcherKey = onTabSwitcherKey
        context.coordinator.onVimKey = onVimKey
        context.coordinator.onCtrlShiftArrow = onCtrlShiftArrow
        context.coordinator.onNavigateHistory = onNavigateHistory
        context.coordinator.onPDFArrowPressed = onPDFArrowPressed
        context.coordinator.onControlReleased = onControlReleased
        context.coordinator.onUndoStateChanged = onUndoStateChanged
        context.coordinator.onWindowAttached = onWindowAttached
        context.coordinator.onWindowFrameChanged = onWindowFrameChanged
        context.coordinator.onWindowWillClose = onWindowWillClose
        context.coordinator.onWindowClosed = onWindowClosed
        if let window = nsView.window {
            context.coordinator.attach(to: window)
            context.coordinator.alignTrafficLights(in: window)
            if !window.inLiveResize {
                context.coordinator.scheduleTrafficLightAlignment(in: window)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var titleBarHeight: CGFloat
        var titleBarTopInset: CGFloat
        var titleBarOrigin: CGPoint
        var onBecomeKey: () -> Void
        var onFullScreenChanged: (Bool, CGFloat) -> Void
        var shouldMaximizeOnDoubleClick: (CGPoint) -> Bool
        var onEscapePressed: () -> Bool
        var onOptionArrowStep: (Int) -> Bool
        var onNumberKeyPressed: (Int) -> Bool
        var onStartupBooksToggle: () -> Bool
        var onCtrlTabPressed: (Bool) -> Bool
        var onTabSwitcherKey: (NSEvent) -> Bool
        var onVimKey: (NSEvent, NSWindow) -> NSEvent?
        var onCtrlShiftArrow: (Int) -> Bool
        var onNavigateHistory: (Int) -> Bool
        var onPDFArrowPressed: (MoveCommandDirection) -> Bool
        var onControlReleased: () -> Void
        var onUndoStateChanged: () -> Void
        var onWindowAttached: (NSWindow) -> Void
        var onWindowFrameChanged: (NSWindow) -> Void
        var onWindowWillClose: (NSWindow) -> Void
        var onWindowClosed: () -> Void
        private weak var observedWindow: NSWindow?
        private weak var observedTitlebarSuperview: NSView?
        private var preZoomFrame: NSRect?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        nonisolated(unsafe) private var trafficLightObservers: [NSObjectProtocol] = []
        nonisolated(unsafe) private var mouseDownMonitor: Any?
        nonisolated(unsafe) private var keyDownMonitor: Any?
        nonisolated(unsafe) private var flagsChangedMonitor: Any?
        private var trafficLightAlignmentScheduled = false
        private var isAligningTrafficLights = false

        private static func arrowDirection(for keyCode: UInt16) -> MoveCommandDirection? {
            switch keyCode {
            case 123: .left
            case 124: .right
            case 125: .down
            case 126: .up
            default: nil
            }
        }

        func handleOptionArrow(keyCode: UInt16, firstResponder: NSResponder?) -> Bool {
            if firstResponder is NSTextView && !InteractivePDFView.isTextBoxEditorResponder(firstResponder) {
                return false
            }
            switch Self.arrowDirection(for: keyCode) {
            case .up: return onOptionArrowStep(-1)
            case .down: return onOptionArrowStep(1)
            default: return false
            }
        }

        init(
            titleBarHeight: CGFloat,
            titleBarTopInset: CGFloat,
            titleBarOrigin: CGPoint,
            onBecomeKey: @escaping () -> Void,
            onFullScreenChanged: @escaping (Bool, CGFloat) -> Void,
            shouldMaximizeOnDoubleClick: @escaping (CGPoint) -> Bool,
            onEscapePressed: @escaping () -> Bool,
            onOptionArrowStep: @escaping (Int) -> Bool,
            onNumberKeyPressed: @escaping (Int) -> Bool,
            onStartupBooksToggle: @escaping () -> Bool,
            onCtrlTabPressed: @escaping (Bool) -> Bool,
            onTabSwitcherKey: @escaping (NSEvent) -> Bool,
            onVimKey: @escaping (NSEvent, NSWindow) -> NSEvent?,
            onCtrlShiftArrow: @escaping (Int) -> Bool,
            onNavigateHistory: @escaping (Int) -> Bool,
            onPDFArrowPressed: @escaping (MoveCommandDirection) -> Bool,
            onControlReleased: @escaping () -> Void,
            onUndoStateChanged: @escaping () -> Void,
            onWindowAttached: @escaping (NSWindow) -> Void,
            onWindowFrameChanged: @escaping (NSWindow) -> Void,
            onWindowWillClose: @escaping (NSWindow) -> Void,
            onWindowClosed: @escaping () -> Void
        ) {
            self.titleBarHeight = titleBarHeight
            self.titleBarTopInset = titleBarTopInset
            self.titleBarOrigin = titleBarOrigin
            self.onBecomeKey = onBecomeKey
            self.onFullScreenChanged = onFullScreenChanged
            self.shouldMaximizeOnDoubleClick = shouldMaximizeOnDoubleClick
            self.onEscapePressed = onEscapePressed
            self.onOptionArrowStep = onOptionArrowStep
            self.onNumberKeyPressed = onNumberKeyPressed
            self.onStartupBooksToggle = onStartupBooksToggle
            self.onCtrlTabPressed = onCtrlTabPressed
            self.onTabSwitcherKey = onTabSwitcherKey
            self.onVimKey = onVimKey
            self.onCtrlShiftArrow = onCtrlShiftArrow
            self.onNavigateHistory = onNavigateHistory
            self.onPDFArrowPressed = onPDFArrowPressed
            self.onControlReleased = onControlReleased
            self.onUndoStateChanged = onUndoStateChanged
            self.onWindowAttached = onWindowAttached
            self.onWindowFrameChanged = onWindowFrameChanged
            self.onWindowWillClose = onWindowWillClose
            self.onWindowClosed = onWindowClosed
        }

        deinit {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            for token in trafficLightObservers {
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
            guard observedWindow !== window else { return }
            do {
                for token in observers {
                    NotificationCenter.default.removeObserver(token)
                }
                observers.removeAll()
                observedWindow = window
                fullScreenTransitionTarget = nil
                if let workspaceWindow = window as? WorkspaceWindow {
                    workspaceWindow.onFullScreenTransitionFailed = { [weak self, weak window] in
                        guard let self, let window, self.observedWindow === window else { return }
                        self.fullScreenTransitionTarget = nil
                        self.notifyFullScreenState(for: window)
                    }
                    workspaceWindow.onTitleBarChanged = { [weak self, weak window] in
                        guard let self, let window, self.observedWindow === window else { return }
                        self.alignTrafficLights(in: window)
                        self.scheduleTrafficLightAlignment(in: window)
                    }
                    workspaceWindow.onLayoutCompleted = { [weak self, weak window] in
                        guard let self, let window, self.observedWindow === window else { return }
                        self.alignTrafficLights(in: window)
                    }
                }
                installTrafficLightObservers(for: window)
                alignTrafficLights(in: window)

                let center = NotificationCenter.default
                let names: [Notification.Name] = [
                    NSWindow.didResizeNotification,
                    NSWindow.didMoveNotification,
                    NSWindow.didEndLiveResizeNotification,
                    NSWindow.didChangeScreenNotification,
                    NSWindow.willEnterFullScreenNotification,
                    NSWindow.willExitFullScreenNotification,
                    NSWindow.didEnterFullScreenNotification,
                    NSWindow.didExitFullScreenNotification,
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.didResignKeyNotification,
                    NSWindow.didDeminiaturizeNotification,
                    NSWindow.willCloseNotification
                ]
                for name in names {
                    let token = center.addObserver(
                        forName: name,
                        object: window,
                        queue: .main
                    ) { [weak self, weak window] _ in
                        MainActor.assumeIsolated {
                            guard let self, let window else { return }
                            switch name {
                            case NSWindow.didBecomeKeyNotification:
                                self.onBecomeKey()
                                self.scheduleTrafficLightAlignment(in: window)
                            case NSWindow.didResignKeyNotification, NSWindow.didDeminiaturizeNotification:
                                self.alignTrafficLights(in: window)
                                self.scheduleTrafficLightAlignment(in: window)
                            case NSWindow.willCloseNotification:
                                self.onWindowWillClose(window)
                                self.onWindowClosed()
                                return
                            case NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification:
                                self.fullScreenTransitionTarget = name == NSWindow.willEnterFullScreenNotification
                                self.notifyFullScreenState(for: window)
                            case NSWindow.didEnterFullScreenNotification:
                                self.fullScreenTransitionTarget = nil
                                self.notifyFullScreenState(for: window)
                            case NSWindow.didExitFullScreenNotification:
                                self.fullScreenTransitionTarget = nil
                                self.notifyFullScreenState(for: window)
                                self.installTrafficLightObservers(for: window)
                                self.alignTrafficLights(in: window)
                                self.scheduleTrafficLightAlignment(in: window)
                            case NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification:
                                self.onWindowFrameChanged(window)
                            case NSWindow.didChangeScreenNotification:
                                self.notifyFullScreenState(for: window)
                                self.alignTrafficLights(in: window)
                                self.scheduleTrafficLightAlignment(in: window)
                                self.onWindowFrameChanged(window)
                            case NSWindow.didResizeNotification:
                                self.notifyFullScreenState(for: window)
                                self.alignTrafficLights(in: window)
                            default:
                                break
                            }
                        }
                    }
                    observers.append(token)
                }

                let undoNames: [Notification.Name] = [
                    .NSUndoManagerDidOpenUndoGroup,
                    .NSUndoManagerDidCloseUndoGroup,
                    .NSUndoManagerDidUndoChange,
                    .NSUndoManagerDidRedoChange
                ]
                for name in undoNames {
                    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak window] _ in
                        MainActor.assumeIsolated {
                            guard let self, let window, window.isKeyWindow else { return }
                            self.onUndoStateChanged()
                        }
                    }
                    observers.append(token)
                }

                onWindowAttached(window)

                if window.isKeyWindow {
                    onBecomeKey()
                }
                notifyFullScreenState(for: window)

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
                              yFromTop >= 0, yFromTop <= (self.titleBarTopInset + self.titleBarHeight) else {
                            return event
                        }
                        if (win as? WorkspaceWindow)?.isPointInTrafficLights(event.locationInWindow) == true {
                            return event
                        }
                        let hitView = win.contentView?.hitTest(event.locationInWindow)
                        if hitView is NSControl {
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
                        if event.keyCode == 48 && [.control, [.control, .shift], .option, [.option, .shift]].contains(modifiers) {
                            let backward = modifiers.contains(.shift)
                            if self.onCtrlTabPressed(backward) {
                                return nil
                            }
                        }

                        if self.onTabSwitcherKey(event) { return nil }

                        // Everything else belongs to the program running in a focused terminal.
                        if win.firstResponder is TerminalView { return event }

                        guard let event = self.onVimKey(event, win) else { return nil }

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

                        // 'B' hotkey during startup countdown to switch between Workspaces and Books
                        if modifiers.isEmpty,
                           !(win.firstResponder is NSTextView),
                           let chars = event.charactersIgnoringModifiers,
                           chars.lowercased() == "b" {
                            if self.onStartupBooksToggle() {
                                return nil
                            }
                        }

                        // Option + Up (126) / Option + Down (125): cycle annotation tool color
                        if modifiers == .option,
                           self.handleOptionArrow(keyCode: event.keyCode, firstResponder: win.firstResponder) {
                            return nil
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

                        if modifiers.isEmpty, let direction = Self.arrowDirection(for: event.keyCode),
                           win.attachedSheet == nil,
                           !(win.firstResponder is NSTextView), !(win.firstResponder is NSControl),
                           (win.firstResponder as? InteractivePDFView)?.handlesTextBoxKeyboardEvents != true,
                           self.onPDFArrowPressed(direction) {
                            return nil
                        }

                        // Cmd + Left (123) / Right (124) or German Cmd + ö / ä: navigate history back/forward
                        if modifiers == .command {
                            let isEditableText = (win.firstResponder as? NSTextView)?.isEditable == true
                            if !isEditableText && (event.keyCode == 123 || event.keyCode == 124) {
                                let direction = event.keyCode == 123 ? -1 : 1
                                _ = self.onNavigateHistory(direction)
                                return nil
                            }
                            if let chars = event.charactersIgnoringModifiers?.lowercased() {
                                if chars == "ö" {
                                    _ = self.onNavigateHistory(-1)
                                    return nil
                                } else if chars == "ä" {
                                    _ = self.onNavigateHistory(1)
                                    return nil
                                }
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
                        if event.modifierFlags.intersection([.control, .option]).isEmpty {
                            self.onControlReleased()
                        }
                        return event
                    }
                }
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

        private var fullScreenTransitionTarget: Bool?

        func scheduleTrafficLightAlignment(in window: NSWindow) {
            guard !trafficLightAlignmentScheduled else { return }
            trafficLightAlignmentScheduled = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self else { return }
                self.trafficLightAlignmentScheduled = false
                guard let window, self.observedWindow === window else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                self.alignTrafficLights(in: window)
            }
        }

        private func installTrafficLightObservers(for window: NSWindow) {
            for token in trafficLightObservers {
                NotificationCenter.default.removeObserver(token)
            }
            trafficLightObservers.removeAll()
            observedTitlebarSuperview = window.standardWindowButton(.closeButton)?.superview

            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let themeFrame = window.contentView?.superview
            var observedViews: [NSView] = []
            var seenViewIDs = Set<ObjectIdentifier>()
            for type in buttonTypes {
                guard let button = window.standardWindowButton(type) else { continue }
                var current: NSView? = button
                while let view = current {
                    if seenViewIDs.insert(ObjectIdentifier(view)).inserted {
                        observedViews.append(view)
                    }
                    if view === themeFrame { break }
                    current = view.superview
                }
            }

            let center = NotificationCenter.default
            for view in observedViews {
                view.postsFrameChangedNotifications = true
                // Use queue: nil so frame changes trigger synchronous re-alignment before CoreAnimation commits.
                let token = center.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: view,
                    queue: nil
                ) { [weak self, weak window] _ in
                    guard Thread.isMainThread else { return }
                    MainActor.assumeIsolated {
                        guard let self, let window, self.observedWindow === window else { return }
                        self.alignTrafficLights(in: window)
                    }
                }
                trafficLightObservers.append(token)
            }
        }

        func alignTrafficLights(in window: NSWindow) {
            guard !isAligningTrafficLights,
                  !window.styleMask.contains(.fullScreen),
                  fullScreenTransitionTarget != true else {
                return
            }
            isAligningTrafficLights = true
            defer { isAligningTrafficLights = false }

            if let currentSuperview = window.standardWindowButton(.closeButton)?.superview,
               observedTitlebarSuperview !== currentSuperview {
                installTrafficLightObservers(for: window)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            // Moving one button can make AppKit lay the others out again, so repeat until nothing moves.
            var moved = false
            for _ in 0..<3 {
                guard placeTrafficLights(in: window) else { break }
                moved = true
            }
            // AppKit may still be part way through its own layout. Check once more when it is done.
            if moved { scheduleTrafficLightAlignment(in: window) }
        }

        /// Returns whether any button was out of place.
        private func placeTrafficLights(in window: NSWindow) -> Bool {
            var moved = false
            let buttonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for (index, type) in buttonTypes.enumerated() {
                guard let button = window.standardWindowButton(type),
                      let superview = button.superview,
                      button.window === window,
                      !button.isHiddenOrHasHiddenAncestor else {
                    continue
                }

                let targetInWindow = NSPoint(
                    x: titleBarOrigin.x + AppGlassLayout.trafficLightInset.x + CGFloat(index) * 20,
                    y: window.frame.height - titleBarOrigin.y - AppGlassLayout.trafficLightInset.y
                )
                let targetInSuperview = superview.convert(targetInWindow, from: nil)
                var buttonOrigin = button.frame.origin
                buttonOrigin.x = round(targetInSuperview.x)
                buttonOrigin.y = round(targetInSuperview.y - button.frame.height / 2)
                if button.frame.origin != buttonOrigin {
                    button.setFrameOrigin(buttonOrigin)
                    moved = true
                }
            }
            return moved
        }

        private func notifyFullScreenState(for window: NSWindow) {
            let isFS = fullScreenTransitionTarget ?? window.styleMask.contains(.fullScreen)
            let screenTop = window.screen?.safeAreaInsets.top ?? 0
            let inset: CGFloat = isFS ? max(24, screenTop) : 0
            onFullScreenChanged(isFS, inset)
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
