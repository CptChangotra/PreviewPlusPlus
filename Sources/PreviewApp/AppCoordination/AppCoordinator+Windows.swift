import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

extension AppCoordinator {
    /// Window ID used when launching Preview++ without an explicit Finder document.
    public func startupDefaultWindowID() -> UUID {
        let pendingLinks = PreviewAppDelegate.consumePendingDeepLinkURLs()
        if let firstLink = pendingLinks.first,
           let linkSessionID = createSessionForDeepLink(firstLink) {
            return linkSessionID
        }

        let pendingURLs = PreviewAppDelegate.consumePendingFinderOpenURLs()
        if !pendingURLs.isEmpty {
            let id = createTemporaryWindowID()
            let independentSession = session(for: id)
            for (idx, rawURL) in pendingURLs.enumerated() {
                independentSession.openFile(rawURL.standardizedFileURL, inNewTab: idx > 0, allowOutsideWorkspacePrompt: false)
            }
            focusedSession = independentSession
            pendingFrontWindowID = id
            return id
        }

        if let initialLaunchWindowID,
           openWindowsBySessionID[initialLaunchWindowID]?.window != nil,
           let existing = sessions[initialLaunchWindowID],
           existing.tabs.isEmpty {
            return initialLaunchWindowID
        }
        let id = createStartupWindowID()
        initialLaunchWindowID = id
        pendingFrontWindowID = id
        return id
    }

    public func registerWindow(_ window: NSWindow, for sessionID: UUID) {
        openWindowsBySessionID[sessionID] = WeakWindowBox(window)
        if let targetSession = sessions[sessionID],
           !targetSession.isTemporaryWindow,
           isPersistedWorkspace(targetSession.workspace.id) {
            persistOpenWorkspaceWindows()
        }
        if pendingFrontWindowID == sessionID {
            pendingFrontWindowID = nil
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSRunningApplication.current.activate(options: [])
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
                NSRunningApplication.current.activate(options: [])
            }
        }
    }

    public func registerWindow(_ window: NSWindow, forSession targetSession: WorkspaceSessionController) {
        registerWindow(window, for: windowKey(for: targetSession))
        if window.title != targetSession.dockWindowTitle {
            window.title = targetSession.dockWindowTitle
        }
    }

    public func unregisterWindow(for sessionID: UUID) {
        if let closingSession = sessions[sessionID],
           let snapshot = makeClosedSessionSnapshot(for: closingSession, sessionID: sessionID) {
            pushClosedRestoreEntry(.session(snapshot))
        }
        sessions[sessionID]?.tabDragController.abandonDrag()
        sessions[sessionID]?.cancelAsk()
        sessions[sessionID]?.focusBar.stop()
        sessions[sessionID]?.closeAllTerminals()
        sessions[sessionID]?.closeAllPictures()
        sessions[sessionID]?.slidesWindow?.end()
        openWindowsBySessionID.removeValue(forKey: sessionID)
        sessions.removeValue(forKey: sessionID)
        foreignFileCache.purgeSession(sessionID)
        if initialLaunchWindowID == sessionID {
            initialLaunchWindowID = nil
        }
        if pendingFrontWindowID == sessionID {
            pendingFrontWindowID = nil
        }
        persistOpenWorkspaceWindows()
    }

    public func unregisterWindow(forSession targetSession: WorkspaceSessionController) {
        unregisterWindow(for: windowKey(for: targetSession))
    }

    func window(forSession session: WorkspaceSessionController) -> NSWindow? {
        openWindowsBySessionID[windowKey(for: session)]?.window
    }

    func updateWindowTitle(for session: WorkspaceSessionController) {
        guard let window = window(forSession: session) else { return }
        let nextTitle = session.dockWindowTitle
        guard window.title != nextTitle else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.title = nextTitle
        window.layoutIfNeeded()
        CATransaction.commit()
    }

    /// Closes the NSWindow backing `session`, or cleans up immediately when headless.
    public func closeWindow(for session: WorkspaceSessionController) {
        let key = windowKey(for: session)
        guard let window = openWindowsBySessionID[key]?.window else {
            unregisterWindow(for: key)
            return
        }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window,
                  self.openWindowsBySessionID[key]?.window === window else { return }
            window.performClose(nil)
        }
    }

    public func bringWindowToFront(_ sessionID: UUID) {
        pendingFrontWindowID = sessionID
        if let existingWindow = openWindowsBySessionID[sessionID]?.window {
            pendingFrontWindowID = nil
            if existingWindow.isMiniaturized { existingWindow.deminiaturize(nil) }
            existingWindow.makeKeyAndOrderFront(nil)
            existingWindow.orderFrontRegardless()
            NSRunningApplication.current.activate(options: [])
        }
    }

    public func presentWindow(for sessionID: UUID) {
        if let existing = openWindowsBySessionID[sessionID]?.window {
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            NSRunningApplication.current.activate(options: [])
            return
        }

        let minimumSize = WindowPlacementCalculator.defaultMinimumSize
        let preferredSize = WindowPlacementCalculator.defaultPreferredSize
        let winSession = session(for: sessionID)
        let hosting = NSHostingController(rootView: WorkspaceWindowView(session: winSession).environment(self))
        hosting.sizingOptions = []
        // Keep SwiftUI's view inside a plain one. As the window's own content view, it also resizes the window
        // while an animation runs. When the window changes size at that moment, as when leaving full screen,
        // it grows on every layout pass, up to 100,000 points wide, until AppKit throws.
        let content = NSViewController()
        content.view = NSView(frame: NSRect(origin: .zero, size: preferredSize))
        content.addChild(hosting)
        hosting.view.frame = content.view.bounds
        hosting.view.autoresizingMask = [.width, .height]
        content.view.addSubview(hosting.view)

        let window = WorkspaceWindow(
            contentRect: NSRect(origin: .zero, size: preferredSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.session = winSession
        window.delegate = window
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovableByWindowBackground = false
        window.backgroundColor = AppSurfaceColors.windowCanvasBackground
        window.title = winSession.dockWindowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.contentViewController = content
        window.keepTitleBarFromDragging()
        // The minimum is for the area below the title bar.
        let titleBarHeight = window.frame.height - window.contentLayoutRect.height
        window.minSize = NSSize(width: minimumSize.width, height: minimumSize.height + titleBarHeight)

        let activeWindowSet = Set(
            openWindowsBySessionID.values.compactMap(\.window)
                .filter { $0.isVisible && !$0.isMiniaturized }
                .map(ObjectIdentifier.init)
        )
        let orderedActiveWindows = NSApp.orderedWindows.filter { activeWindowSet.contains(ObjectIdentifier($0)) }
        let anchorWindow = NSApp.keyWindow.flatMap { activeWindowSet.contains(ObjectIdentifier($0)) ? $0 : nil }
            ?? orderedActiveWindows.first
        let activeScreen = anchorWindow?.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main
        var orderedScreens: [NSScreen] = []
        if let activeScreen {
            orderedScreens.append(activeScreen)
        }
        for screen in NSScreen.screens where !orderedScreens.contains(screen) {
            orderedScreens.append(screen)
        }
        let visibleScreenFrames = orderedScreens.map(\.visibleFrame)
        let existingFrames = orderedActiveWindows.map(\.frame)

        let savedWorkspaceFrame: CGRect? = (!winSession.isTemporaryWindow && isPersistedWorkspace(winSession.workspace.id))
            ? winSession.uiState.windowFrame
            : nil
        let fallbackLastFrame: CGRect? = existingFrames.isEmpty ? (try? store.fetchLastWindowFrame()) : nil

        let targetFrame: CGRect
        if let candidate = savedWorkspaceFrame ?? fallbackLastFrame {
            let clamped = WindowPlacementCalculator.clampedFrame(candidate, visibleScreens: visibleScreenFrames)
            let overlapsExisting = existingFrames.contains { existing in
                abs(existing.minX - clamped.minX) < 12 && abs(existing.maxY - clamped.maxY) < 12
            }
            if overlapsExisting {
                targetFrame = WindowPlacementCalculator.nextFrame(
                    existingFrames: existingFrames,
                    anchorFrame: anchorWindow?.frame,
                    visibleScreens: visibleScreenFrames,
                    preferredSize: clamped.size
                )
            } else {
                targetFrame = clamped
            }
        } else {
            targetFrame = WindowPlacementCalculator.nextFrame(
                existingFrames: existingFrames,
                anchorFrame: anchorWindow?.frame,
                visibleScreens: visibleScreenFrames,
                preferredSize: preferredSize
            )
        }
        window.setFrame(pendingWindowFrames.removeValue(forKey: sessionID) ?? targetFrame, display: false)

        let shouldRestoreFullScreen = usesPersistentAppServices
            && !winSession.isTemporaryWindow
            && winSession.uiState.isFullScreen

        openWindowsBySessionID[sessionID] = WeakWindowBox(window)
        pendingFrontWindowID = nil
        focusedSession = winSession
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [])
        persistOpenWorkspaceWindows()
        if shouldRestoreFullScreen {
            DispatchQueue.main.async { [weak window] in
                guard let window, !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
        }
    }

    public func showAboutWindow() {
        if let existing = aboutWindow {
            existing.makeKeyAndOrderFront(nil)
            NSRunningApplication.current.activate(options: [])
            return
        }
        let aboutView = AboutPreviewSectionView()
            .frame(width: 400, height: 320)
            .background(Color(nsColor: AppSurfaceColors.sidePanelBackground))
        let hosting = NSHostingController(rootView: aboutView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 320),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "About Preview++"
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.backgroundColor = AppSurfaceColors.windowCanvasBackground
        window.titlebarAppearsTransparent = true
        window.center()
        aboutWindow = window
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate(options: [])
    }

    func toggleShortcutGuide(in preferredSession: WorkspaceSessionController? = nil) {
        if let panel = shortcutGuideWindow, panel.isKeyWindow {
            panel.close()
            return
        }

        if let session = preferredSession ?? activeSession,
           let window = window(forSession: session), window.isKeyWindow, window.attachedSheet == nil {
            if session.shortcutGuideEntries != nil {
                session.shortcutGuideEntries = nil
            } else {
                let entries = ShortcutGuideCatalog.entries(from: NSApp.mainMenu)
                session.isQuickOpenPresented = false
                session.isNewDocumentPanelPresented = false
                session.isWorkspaceContentSearchPresented = false
                session.isWorkspaceSwitcherPresented = false
                if session.isTabSwitcherPresented { session.cancelTabSwitcher() }
                session.shortcutGuideEntries = entries
            }
            return
        }

        let entries = ShortcutGuideCatalog.entries(from: NSApp.mainMenu)
        let panel: NSPanel
        if let existing = shortcutGuideWindow {
            panel = existing
        } else {
            panel = ShortcutGuidePanel(
                contentRect: NSRect(x: 0, y: 0, width: SearchPaletteSurface.width, height: 402),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            panel.title = "Keyboard Shortcuts"
            panel.isFloatingPanel = true
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.isMovableByWindowBackground = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.isExcludedFromWindowsMenu = true
            shortcutGuideWindow = panel
        }
        let contentSize = panel.contentRect(forFrameRect: panel.frame).size
        let hosting = NSHostingController(
            rootView: ShortcutGuideView(entries: entries, onClose: { [weak panel] in panel?.close() })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .modifier(SearchPaletteSurface())
        )
        hosting.sizingOptions = .minSize
        panel.contentViewController = hosting
        panel.setContentSize(contentSize)
        if let screen = NSApp.keyWindow?.screen ?? NSScreen.main {
            let frame = screen.visibleFrame
            let topOffset = min(48, max(0, (frame.height - panel.frame.height) / 2))
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2,
                                         y: frame.midY - panel.frame.height / 2 + topOffset))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    /// Offers the tour in `session` when it is empty, otherwise in a new window so open documents stay put.
    func offerTutorial(from session: WorkspaceSessionController?) {
        if let session, session.tabs.isEmpty {
            session.cancelWorkspaceAutoOpen()
            session.tutorialStep = .welcome
            return
        }
        let id = createEmptyWindowID(startWorkspaceCountdown: false)
        self.session(for: id).tutorialStep = .welcome
        presentWindow(for: id)
    }

    /// Opens a fresh independent window that counts down 5 seconds before defaulting to the previous workspace.
    public func createEmptyWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        createStartupWindowID(startWorkspaceCountdown: startWorkspaceCountdown)
    }

    public func createStartupWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        let id = UUID()
        let ws = Workspace(id: id, name: NamePolicy.soloName, rootPath: nil, color: .slate, sortOrder: workspaces.count)
        let session = WorkspaceSessionController(
            workspace: ws,
            coordinator: self,
            isTemporaryWindow: false,
            startWorkspaceCountdown: startWorkspaceCountdown && (!workspaces.isEmpty || !independentGroups.isEmpty)
        )
        sessions[id] = session
        focusedSession = session
        return id
    }

    public func session(for workspaceID: UUID) -> WorkspaceSessionController {
        if let existing = sessions[workspaceID] {
            return existing
        }
        let workspace = workspaces.first(where: { $0.id == workspaceID })
            ?? workspaces.first
            ?? Workspace(id: workspaceID, name: "Study Space")
        let session = WorkspaceSessionController(workspace: workspace, coordinator: self)
        sessions[workspaceID] = session
        return session
    }

    public func createTemporaryWindowID() -> UUID {
        let id = UUID()
        let ws = Workspace(id: id, name: NamePolicy.soloName, rootPath: nil, color: .amber, sortOrder: workspaces.count)
        let session = WorkspaceSessionController(workspace: ws, coordinator: self, isTemporaryWindow: true)
        sessions[id] = session
        return id
    }

    public func requestOpenWindow(_ id: UUID) {
        if let onRequestOpenWindow {
            onRequestOpenWindow(id)
        } else {
            presentWindow(for: id)
        }
    }

    func cycleWindows(backward: Bool, from session: WorkspaceSessionController) -> Bool {
        let open = openWindowsBySessionID.keys.filter { openWindowsBySessionID[$0]?.window != nil }
        guard open.count > 1 else { return false }
        if windowCycleOrder.isEmpty {
            let current = windowKey(for: session)
            windowCycleOrder = [current] + recentWindowIDs.filter { $0 != current && open.contains($0) }
            windowCycleOrder += open.filter { !windowCycleOrder.contains($0) }
            windowCycleIndex = 0
        }
        let count = windowCycleOrder.count
        for _ in 0..<count {
            windowCycleIndex = (windowCycleIndex + (backward ? -1 : 1) + count) % count
            let id = windowCycleOrder[windowCycleIndex]
            if let window = openWindowsBySessionID[id]?.window {
                if window.isMiniaturized { window.deminiaturize(nil) }
                bringWindowToFront(id)
                return true
            }
        }
        return false
    }

    func finishWindowCycle() {
        windowCycleOrder = []
    }

    public func markSessionFocused(_ session: WorkspaceSessionController) {
        let key = windowKey(for: session)
        recentWindowIDs.removeAll { $0 == key || openWindowsBySessionID[$0]?.window == nil }
        recentWindowIDs.insert(key, at: 0)
        focusedSession = session
        if !session.isTemporaryWindow && isPersistedWorkspace(session.workspace.id) {
            markWorkspaceActive(session.workspace.id)
        }
    }

    func windowKey(for targetSession: WorkspaceSessionController) -> UUID {
        sessions.first(where: { $0.value === targetSession })?.key ?? targetSession.workspace.id
    }
}
