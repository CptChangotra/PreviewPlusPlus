import AppKit
import Observation
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewPDF
import SwiftUI

@MainActor
final class WorkspaceWindow: NSWindow, NSWindowDelegate {
    weak var session: WorkspaceSessionController?
    var onFullScreenTransitionFailed: (() -> Void)?
    private var titleBarDrag: (mouse: NSPoint, origin: NSPoint)?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            titleBarDrag = nil
            let point = NSPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            let isTrafficLightHit = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains { type in
                guard let button = standardWindowButton(type) else { return false }
                return button.bounds.contains(button.convert(event.locationInWindow, from: nil))
            }
            if attachedSheet == nil, !isTrafficLightHit {
                if !styleMask.contains(.fullScreen),
                   !event.modifierFlags.contains(.control),
                   let session,
                   session.tabDragController.handleMouseDown(
                       atTitleBarPoint: point,
                       screenPoint: NSEvent.mouseLocation,
                       window: self,
                       session: session
                   ) {
                    makeKeyAndOrderFront(nil)
                    return
                }
                if event.clickCount == 1, !styleMask.contains(.fullScreen),
                   session?.canDragWindow(at: point) == true {
                    titleBarDrag = (convertPoint(toScreen: event.locationInWindow), frame.origin)
                    makeKeyAndOrderFront(nil)
                    return
                }
            }
        case .leftMouseDragged:
            if let session, session.tabDragController.isTrackingMouse {
                session.tabDragController.handleMouseDragged(
                    screenPoint: NSEvent.mouseLocation,
                    window: self,
                    session: session
                )
                return
            }
            if let drag = titleBarDrag {
                let point = convertPoint(toScreen: event.locationInWindow)
                setFrameOrigin(NSPoint(x: drag.origin.x + point.x - drag.mouse.x,
                                       y: drag.origin.y + point.y - drag.mouse.y))
                return
            }
        case .leftMouseUp:
            if let session, session.tabDragController.isTrackingMouse {
                session.tabDragController.handleMouseUp(session: session)
                return
            }
            if titleBarDrag != nil {
                titleBarDrag = nil
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        session?.flushAutosaves() ?? true
    }

    func windowDidResignKey(_ notification: Notification) {
        _ = session?.flushAutosaves()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        onFullScreenTransitionFailed?()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        onFullScreenTransitionFailed?()
    }
}

/// Application-wide state coordinator managing SQLite persistence, workspaces, signatures, and the AI kill-switch.
@MainActor
@Observable
public final class AppCoordinator {
    public let store: WorkspaceStore
    public let fileSystem = FileSystemService()
    public let pdfEngine = PDFDocumentEngine()
    public let epubEngine = EPUBDocumentEngine()
    public let aiGatekeeper: AIGatekeeper
    private let usesPersistentAppServices: Bool

    public var workspaces: [Workspace] = []
    public var groups: [WorkspaceGroup] = []
    public var appSettings: AppSettings
    public var savedSignatures: [SavedSignature] = []
    public var defaultWorkspaceID: UUID
    public var closedRestoreHistory: [ClosedRestoreEntry] = []
    public weak var focusedSession: WorkspaceSessionController?
    public var onRequestOpenWindow: ((UUID) -> Void)?
    public var onCLICommandHandled: (() -> Void)?

    private var sessions: [UUID: WorkspaceSessionController] = [:]
    private var openWindowsBySessionID: [UUID: WeakWindowBox] = [:]
    private var linkIndicesByRootPath: [String: WorkspaceLinkIndex] = [:]
    private weak var aboutWindow: NSWindow?
    private var pendingFrontWindowID: UUID?
    private var initialLaunchWindowID: UUID?
    private var pendingWindowIDsToOpen: [UUID] = []
    private var recentFinderOpenTimestamps: [String: Date] = [:]
    private let cliQueue = CLICommandQueue()
    @ObservationIgnored nonisolated(unsafe) private var cliObserver: NSObjectProtocol?

    public var hasOpenWorkspaceWindows: Bool {
        openWindowsBySessionID.values.contains { $0.window != nil }
    }

    func confirmQuit() -> Bool {
        for session in Array(sessions.values) where session.hasDirtyDocuments {
            guard session.flushAutosaves() else { return false }
        }
        return true
    }

    private final class WeakWindowBox {
        weak var window: NSWindow?
        init(_ window: NSWindow) {
            self.window = window
        }
    }

    deinit {
        if let cliObserver {
            DistributedNotificationCenter.default().removeObserver(cliObserver)
        }
    }

    public init(store: WorkspaceStore? = nil) {
        usesPersistentAppServices = store == nil
        do {
            let loadedStore = try store ?? WorkspaceStore()
            let settings = (try? loadedStore.fetchSettings()) ?? AppSettings()
            var loadedWorkspaces = (try? loadedStore.fetchWorkspaces()) ?? []
            if loadedWorkspaces.isEmpty {
                let created = try loadedStore.ensureDefaultWorkspace()
                loadedWorkspaces = [created]
            }
            let signatures = (try? loadedStore.fetchSignatures()) ?? []
            let loadedGroups = (try? loadedStore.fetchGroups()) ?? []
            let resolvedDefaultID: UUID
            if let lastID = settings.lastActiveWorkspaceID,
               loadedWorkspaces.contains(where: { $0.id == lastID }) {
                resolvedDefaultID = lastID
            } else {
                resolvedDefaultID = loadedWorkspaces[0].id
            }

            self.store = loadedStore
            self.appSettings = settings
            self.aiGatekeeper = AIGatekeeper(isAIEnabled: settings.isAIEnabled)
            self.workspaces = loadedWorkspaces
            self.groups = loadedGroups
            self.savedSignatures = signatures
            self.defaultWorkspaceID = resolvedDefaultID
            self.closedRestoreHistory = (try? loadedStore.fetchClosedRestoreHistory()) ?? []
        } catch {
            // Fallback to in-memory store if disk Application Support is unavailable
            let fallbackStore = try! WorkspaceStore(inMemory: true)
            let fallbackWS = try! fallbackStore.ensureDefaultWorkspace()
            self.store = fallbackStore
            self.appSettings = AppSettings()
            self.aiGatekeeper = AIGatekeeper(isAIEnabled: false)
            self.workspaces = [fallbackWS]
            self.defaultWorkspaceID = fallbackWS.id
        }

        guard usesPersistentAppServices else { return }
        LocationPermissionPrompter.shared.restoreSavedBookmarks()

        self.cliObserver = DistributedNotificationCenter.default().addObserver(
            forName: CLICommandQueue.notificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.processPendingCLICommands()
            }
        }
    }

    public var activeSession: WorkspaceSessionController? {
        focusedSession ?? sessions[defaultWorkspaceID] ?? sessions.values.first
    }

    public var previousUsedWorkspace: Workspace? {
        workspaces.first(where: { $0.id == defaultWorkspaceID }) ?? workspaces.first
    }

    public func isPersistedWorkspace(_ id: UUID) -> Bool {
        workspaces.contains(where: { $0.id == id })
    }

    public func linkIndex(for workspace: Workspace) -> WorkspaceLinkIndex? {
        guard let rootURL = workspace.rootURL else { return nil }
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(rootURL)
        if let existing = linkIndicesByRootPath[canonical.path] {
            return existing
        }
        let cacheDir = usesPersistentAppServices
            ? nil
            : FileManager.default.temporaryDirectory
                .appendingPathComponent("preview-linkindex-\(workspace.id.uuidString)", isDirectory: true)
        let index = WorkspaceLinkIndex(workspaceID: workspace.id, rootURL: canonical, cacheDirectoryURL: cacheDir)
        index.scheduleRebuild()
        linkIndicesByRootPath[canonical.path] = index
        return index
    }

    public func workspaceNumber(for id: UUID) -> Int? {
        workspaces.first(where: { $0.id == id })?.number
    }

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
    }

    public func unregisterWindow(for sessionID: UUID) {
        if let closingSession = sessions[sessionID],
           let snapshot = makeClosedSessionSnapshot(for: closingSession, sessionID: sessionID) {
            pushClosedRestoreEntry(.session(snapshot))
        }
        openWindowsBySessionID.removeValue(forKey: sessionID)
        sessions.removeValue(forKey: sessionID)
        if initialLaunchWindowID == sessionID {
            initialLaunchWindowID = nil
        }
        if pendingFrontWindowID == sessionID {
            pendingFrontWindowID = nil
        }
    }

    public func unregisterWindow(forSession targetSession: WorkspaceSessionController) {
        unregisterWindow(for: windowKey(for: targetSession))
    }

    func window(forSession session: WorkspaceSessionController) -> NSWindow? {
        openWindowsBySessionID[windowKey(for: session)]?.window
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

    public var canRestoreClosedEntry: Bool {
        !closedRestoreHistory.isEmpty
    }

    public var restoreClosedMenuTitle: String {
        switch closedRestoreHistory.last {
        case .session:
            return "Reopen Closed Window"
        case .tab, .none:
            return "Reopen Closed Tab"
        }
    }

    public func recordClosedTab(
        _ tab: TabState,
        epubChapterIndex: Int?,
        in session: WorkspaceSessionController,
        atIndex index: Int
    ) {
        let sessionKey = windowKey(for: session)
        let snapshot = ClosedTabSnapshot(
            filePath: tab.filePath,
            title: tab.title,
            kind: tab.kind,
            pdfPageIndex: tab.pdfPageIndex,
            scrollOffsetY: tab.scrollOffsetY,
            zoomScale: tab.zoomScale,
            zoomMode: tab.zoomMode,
            pdfLayout: tab.pdfLayout,
            markdownLayout: tab.markdownLayout,
            epubChapterIndex: epubChapterIndex,
            orderIndex: index
        )
        pushClosedRestoreEntry(
            .tab(
                sessionID: sessionKey,
                workspaceID: session.workspace.id,
                isTemporaryWindow: session.isTemporaryWindow,
                group: session.activeGroup,
                tab: snapshot
            )
        )
    }

    public func recordOpenTemporarySessionsBeforeQuit() {
        var orderedKeys: [UUID] = []
        for window in NSApp.orderedWindows.reversed() {
            if let pair = openWindowsBySessionID.first(where: { $0.value.window === window }) {
                orderedKeys.append(pair.key)
            }
        }
        for key in openWindowsBySessionID.keys where !orderedKeys.contains(key) {
            orderedKeys.append(key)
        }

        for sessionID in orderedKeys {
            guard let session = sessions[sessionID],
                  session.isTemporaryWindow,
                  let snapshot = makeClosedSessionSnapshot(for: session, sessionID: sessionID) else {
                continue
            }
            pushClosedRestoreEntry(.session(snapshot))
        }
    }

    @discardableResult
    public func restoreLastClosed(preferringSession preferredSession: WorkspaceSessionController? = nil) -> Bool {
        while let entry = popClosedRestoreEntry() {
            switch entry {
            case .tab(let sessionID, let workspaceID, let isTemporaryWindow, let group, let tabSnapshot):
                guard FileManager.default.fileExists(atPath: tabSnapshot.fileURL.path) else {
                    continue
                }
                let targetSession: WorkspaceSessionController
                let targetKey: UUID
                if let openTarget = sessions[sessionID],
                   (openWindowsBySessionID[sessionID]?.window != nil || preferredSession == nil) {
                    targetSession = openTarget
                    targetKey = sessionID
                } else if let preferredSession {
                    targetSession = preferredSession
                    targetKey = windowKey(for: preferredSession)
                } else if !isTemporaryWindow, resolveWorkspace(id: workspaceID) != nil {
                    let winID = createStartupWindowID(startWorkspaceCountdown: false)
                    let wsSession = session(for: winID)
                    if let ws = resolveWorkspace(id: workspaceID) {
                        wsSession.switchWorkspace(to: ws)
                    }
                    targetSession = wsSession
                    targetKey = winID
                    requestOpenWindow(winID)
                } else {
                    let tempID = createTemporaryWindowID()
                    targetSession = session(for: tempID)
                    targetKey = tempID
                    requestOpenWindow(tempID)
                }

                targetSession.restoreClosedTab(tabSnapshot, groupSnapshot: group)
                focusedSession = targetSession
                bringWindowToFront(targetKey)
                return true

            case .session(let snapshot):
                let existingFiles = snapshot.tabs.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
                let hasFolder = snapshot.workspace.rootURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                let isSavedWorkspace = !snapshot.isTemporaryWindow && resolveWorkspace(id: snapshot.workspace.id) != nil
                guard !existingFiles.isEmpty || hasFolder || isSavedWorkspace else {
                    continue
                }

                if isSavedWorkspace, let savedWS = resolveWorkspace(id: snapshot.workspace.id) {
                    if let existingPair = sessions.first(where: { key, candidate in
                        !candidate.isTemporaryWindow
                            && candidate.workspace.id == savedWS.id
                            && openWindowsBySessionID[key]?.window != nil
                    }) {
                        if let activeGroup = snapshot.activeGroup {
                            existingPair.value.switchToGroup(activeGroup)
                        } else if existingPair.value.activeGroup != nil {
                            existingPair.value.exitGroup()
                        }
                        existingPair.value.restoreMissingClosedTabs(existingFiles, activeIndex: snapshot.activeTabIndex)
                        focusedSession = existingPair.value
                        bringWindowToFront(existingPair.key)
                        existingPair.value.showStatus("Restored “\(savedWS.name)”")
                        return true
                    }

                    let winID = createStartupWindowID(startWorkspaceCountdown: false)
                    let restoredSession = session(for: winID)
                    if let activeGroup = snapshot.activeGroup {
                        restoredSession.switchToGroup(activeGroup)
                    } else {
                        restoredSession.switchWorkspace(to: savedWS)
                    }
                    restoredSession.restoreMissingClosedTabs(existingFiles, activeIndex: snapshot.activeTabIndex)
                    focusedSession = restoredSession
                    pendingFrontWindowID = winID
                    requestOpenWindow(winID)
                    restoredSession.showStatus("Restored “\(savedWS.name)”")
                    return true
                }

                let restoredID = UUID()
                let restoredSession = WorkspaceSessionController(
                    workspace: Workspace(
                        id: restoredID,
                        name: snapshot.workspace.name,
                        rootPath: snapshot.workspace.rootPath,
                        color: snapshot.workspace.color,
                        sortOrder: workspaces.count
                    ),
                    coordinator: self,
                    isTemporaryWindow: true
                )
                restoredSession.externalFilePaths = snapshot.externalFilePaths.filter {
                    FileManager.default.fileExists(atPath: $0)
                }
                if let activeGroup = snapshot.activeGroup {
                    restoredSession.switchToGroup(activeGroup, isTemporary: true)
                }
                restoredSession.uiState.isLeftSidebarVisible = snapshot.isLeftSidebarVisible
                restoredSession.uiState.isRightInspectorVisible = snapshot.isRightInspectorVisible
                restoredSession.restoreClosedSessionTabs(snapshot.tabs, activeIndex: snapshot.activeTabIndex)
                sessions[restoredID] = restoredSession
                focusedSession = restoredSession
                pendingFrontWindowID = restoredID
                requestOpenWindow(restoredID)
                restoredSession.showStatus("Restored window “\(restoredSession.headerTitle)”")
                return true
            }
        }
        preferredSession?.showStatus("No recently closed tabs or windows to restore")
        return false
    }

    private func makeClosedSessionSnapshot(
        for session: WorkspaceSessionController,
        sessionID: UUID
    ) -> ClosedSessionSnapshot? {
        let hasContent = !session.tabs.isEmpty
            || session.workspace.rootPath != nil
            || session.activeGroup != nil
            || !session.externalFilePaths.isEmpty
        guard hasContent else { return nil }

        let tabSnapshots = session.tabs.enumerated().map { idx, tab in
            ClosedTabSnapshot(
                filePath: tab.filePath,
                title: tab.title,
                kind: tab.kind,
                pdfPageIndex: tab.pdfPageIndex,
                scrollOffsetY: tab.scrollOffsetY,
                zoomScale: tab.zoomScale,
                zoomMode: tab.zoomMode,
                pdfLayout: tab.pdfLayout,
                markdownLayout: tab.markdownLayout,
                epubChapterIndex: session.epubChapterIndices[tab.id],
                orderIndex: idx,
                splitGroupID: tab.splitGroupID,
                splitWeight: tab.splitWeight
            )
        }
        let activeIdx = session.uiState.activeTabID.flatMap { activeID in
            session.tabs.firstIndex(where: { $0.id == activeID })
        }
        return ClosedSessionSnapshot(
            sessionID: sessionID,
            workspace: session.workspace,
            activeGroup: session.activeGroup,
            isTemporaryWindow: session.isTemporaryWindow,
            tabs: tabSnapshots,
            activeTabIndex: activeIdx,
            externalFilePaths: session.externalFilePaths,
            isLeftSidebarVisible: session.uiState.isLeftSidebarVisible,
            isRightInspectorVisible: session.uiState.isRightInspectorVisible
        )
    }

    private func pushClosedRestoreEntry(_ entry: ClosedRestoreEntry) {
        closedRestoreHistory.append(entry)
        if closedRestoreHistory.count > 40 {
            closedRestoreHistory.removeFirst(closedRestoreHistory.count - 40)
        }
        try? store.saveClosedRestoreHistory(closedRestoreHistory)
    }

    private func popClosedRestoreEntry() -> ClosedRestoreEntry? {
        guard !closedRestoreHistory.isEmpty else { return nil }
        let entry = closedRestoreHistory.removeLast()
        try? store.saveClosedRestoreHistory(closedRestoreHistory)
        return entry
    }

    public func bringWindowToFront(_ sessionID: UUID) {
        pendingFrontWindowID = sessionID
        if let existingWindow = openWindowsBySessionID[sessionID]?.window {
            pendingFrontWindowID = nil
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
        let rootView = WorkspaceWindowView(session: winSession)
            .environment(self)
            .frame(minWidth: minimumSize.width, minHeight: minimumSize.height)
        let hosting = NSHostingController(rootView: rootView)

        let window = WorkspaceWindow(
            contentRect: NSRect(origin: .zero, size: preferredSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.session = winSession
        window.delegate = window
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentViewController = hosting
        window.minSize = NSSize(width: minimumSize.width, height: minimumSize.height)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.backgroundColor = AppSurfaceColors.windowCanvasBackground
        window.title = winSession.activeTab?.title ?? "Preview++"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true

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

        let nextFrame = WindowPlacementCalculator.nextFrame(
            existingFrames: orderedActiveWindows.map(\.frame),
            anchorFrame: anchorWindow?.frame,
            visibleScreens: orderedScreens.map(\.visibleFrame),
            preferredSize: preferredSize
        )
        window.setFrame(nextFrame, display: false)

        openWindowsBySessionID[sessionID] = WeakWindowBox(window)
        pendingFrontWindowID = nil
        focusedSession = winSession
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSRunningApplication.current.activate(options: [])
    }

    @ObservationIgnored private var preferencesPanel: NSPanel?
    @ObservationIgnored private var preferencesToolbar: PreferencesToolbar?

    func showPreferences() {
        if let preferencesPanel {
            preferencesPanel.orderFront(nil)
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 420),
            styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Preview++ Preferences"
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        let toolbar = PreferencesToolbar()
        preferencesToolbar = toolbar
        panel.titleVisibility = .hidden
        panel.toolbarStyle = .unifiedCompact
        panel.toolbar = toolbar.makeToolbar()
        panel.contentViewController = NSHostingController(rootView: PreferencesSettingsView(toolbar: toolbar).environment(self))
        panel.center()
        preferencesPanel = panel
        panel.orderFront(nil)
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

    /// Opens a fresh independent window that counts down 5 seconds before defaulting to the previous workspace.
    public func createEmptyWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        createStartupWindowID(startWorkspaceCountdown: startWorkspaceCountdown)
    }

    public func createStartupWindowID(startWorkspaceCountdown: Bool = true) -> UUID {
        let id = UUID()
        let ws = Workspace(id: id, name: "Independent", rootPath: nil, color: .slate, sortOrder: workspaces.count)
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
        let ws = Workspace(id: id, name: "Independent", rootPath: nil, color: .amber, sortOrder: workspaces.count)
        let session = WorkspaceSessionController(workspace: ws, coordinator: self, isTemporaryWindow: true)
        sessions[id] = session
        return id
    }

    public func openInNewIndependentWindow(_ url: URL, from sourceSession: WorkspaceSessionController? = nil) {
        let standardized = url.standardizedFileURL
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory), isDirectory.boolValue {
            openDirectoryInNewIndependentWindow(standardized)
            return
        }
        guard DocumentKind.detect(for: standardized) != .unsupported else {
            sourceSession?.showStatus("Unsupported file type: \(standardized.lastPathComponent)")
            return
        }
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        independentSession.openFile(standardized, inNewTab: false, allowOutsideWorkspacePrompt: false)
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func openDirectoryInNewIndependentWindow(_ directoryURL: URL) {
        let dirURL = directoryURL.standardizedFileURL
        let id = UUID()
        let tempWS = Workspace(
            id: id,
            name: dirURL.lastPathComponent,
            rootPath: dirURL.path,
            color: .amber,
            sortOrder: workspaces.count
        )
        let tempSession = WorkspaceSessionController(workspace: tempWS, coordinator: self, isTemporaryWindow: true)
        sessions[id] = tempSession
        focusedSession = tempSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func openGroupInNewIndependentWindow(_ group: WorkspaceGroup) {
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        independentSession.switchToGroup(group, isTemporary: true)
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func requestOpenWindow(_ id: UUID) {
        if let onRequestOpenWindow {
            onRequestOpenWindow(id)
        } else {
            presentWindow(for: id)
        }
    }

    public func registerWindowOpener(_ opener: @escaping (UUID) -> Void) {
        onRequestOpenWindow = opener
        let queued = pendingWindowIDsToOpen
        pendingWindowIDsToOpen.removeAll()
        for id in queued {
            opener(id)
        }
    }

    /// Handles a file opened from Finder: always opens in its own independent window.
    /// If Preview++ just cold-launched with an untouched countdown window, converts that window directly
    /// so Finder double-click doesn't leave an extra startup window behind.
    public func openFileFromFinder(_ url: URL, now: Date = Date()) {
        openFilesFromFinder([url], now: now)
    }

    /// Handles files opened externally (Finder Open With or `ppp <files>`), reusing an untouched startup
    /// countdown window when fresh, or opening all files together in one clean independent window.
    public func openFilesFromFinder(_ urls: [URL], now: Date = Date()) {
        let freshURLs: [URL] = urls.compactMap { raw in
            let standardized = raw.standardizedFileURL
            guard standardized.isFileURL else { return nil }
            if let last = recentFinderOpenTimestamps[standardized.path],
               now.timeIntervalSince(last) < 0.5 {
                return nil
            }
            recentFinderOpenTimestamps[standardized.path] = now
            return standardized
        }
        openFilesInIndependentWindowOrFreshStartup(freshURLs, now: now)
    }

    private func openFilesInIndependentWindowOrFreshStartup(_ urls: [URL], now: Date = Date()) {
        let validURLs = urls.map(\.standardizedFileURL).filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }

        let candidates = candidateWorkspaces(for: validURLs)
        if !candidates.isEmpty {
            let startupID = initialLaunchWindowID.flatMap { id -> UUID? in
                guard let session = sessions[id], session.tabs.isEmpty, session.isWorkspaceAutoOpenActive else { return nil }
                return id
            }
            let id = startupID ?? createStartupWindowID(startWorkspaceCountdown: false)
            let promptSession = session(for: id)
            promptSession.promptForWorkspace(candidates, opening: validURLs)
            focusedSession = promptSession
            pendingFrontWindowID = id
            requestOpenWindow(id)
            return
        }

        if let startupID = initialLaunchWindowID,
           openWindowsBySessionID[startupID]?.window != nil,
           let startupSession = sessions[startupID],
           startupSession.tabs.isEmpty,
           !isPersistedWorkspace(startupSession.workspace.id),
           now.timeIntervalSince(startupSession.createdAt) < 6.0 {
            startupSession.becomeIndependentWindow()
            for (idx, fileURL) in validURLs.enumerated() {
                startupSession.openFile(fileURL, inNewTab: idx > 0, allowOutsideWorkspacePrompt: false)
            }
            focusedSession = startupSession
            bringWindowToFront(startupID)
            return
        }

        openFilesIndependently(validURLs)
    }

    func candidateWorkspaces(for urls: [URL]) -> [Workspace] {
        guard !urls.isEmpty else { return [] }
        return workspaces.filter { workspace in
            let external = Set((try? store.fetchExternalFilePaths(for: workspace.id)) ?? [])
            return urls.allSatisfy { url in
                if external.contains(url.standardizedFileURL.path) { return true }
                guard let root = workspace.rootURL else { return false }
                return WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: root)
            }
        }
    }

    func openFilesWithWorkspaceChoice(_ urls: [URL], from session: WorkspaceSessionController) -> Bool {
        guard !candidateWorkspaces(for: urls).isEmpty,
              session.isTemporaryWindow || !candidateWorkspaces(for: urls).contains(where: { $0.id == session.workspace.id })
        else { return false }
        openFilesInIndependentWindowOrFreshStartup(urls)
        return true
    }

    /// Leaves the active workspace and opens a single file in a new independent window.
    public func openFileIndependently(_ url: URL) {
        openFilesIndependently([url])
    }

    /// Leaves the active workspace and opens one or more files in a single new independent window.
    public func openFilesIndependently(_ urls: [URL]) {
        let validURLs = urls.map(\.standardizedFileURL).filter(\.isFileURL)
        guard !validURLs.isEmpty else { return }
        let id = createTemporaryWindowID()
        let independentSession = session(for: id)
        for (idx, fileURL) in validURLs.enumerated() {
            independentSession.openFile(fileURL, inNewTab: idx > 0, allowOutsideWorkspacePrompt: false)
        }
        focusedSession = independentSession
        pendingFrontWindowID = id
        requestOpenWindow(id)
    }

    public func createWorkspace(name: String, color: WorkspaceColor, rootURL: URL?) -> Workspace {
        let workspace = Workspace(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Workspace" : name,
            rootPath: rootURL?.standardizedFileURL.path,
            color: color
        )
        do {
            try store.saveWorkspace(workspace)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return workspace
        }
        markWorkspaceActive(workspace.id)
        return workspaces.first { $0.id == workspace.id } ?? workspace
    }

    @discardableResult
    func moveWorkspaceFile(
        _ source: URL, into folder: URL, root: URL, importingInto workspaceID: UUID? = nil
    ) throws -> URL {
        let source = source.standardizedFileURL
        let destination = try fileSystem.workspaceMoveDestination(
            for: source, into: folder, root: root, allowExternalSource: workspaceID != nil
        )
        if destination.path == source.path {
            if let workspaceID {
                try store.removeExternalFilePath(source.path, from: workspaceID)
                for session in sessions.values where session.workspace.id == workspaceID {
                    session.externalFilePaths.removeAll { $0 == source.path }
                    session.refreshFileTree()
                }
            }
            return destination
        }
        let sourceVersion = try DocumentFileVersion.read(at: source)
        try FileManager.default.moveItem(at: source, to: destination)
        do {
            try store.replaceFilePath(source, with: destination, importedInto: workspaceID)
        } catch {
            try FileManager.default.moveItem(at: destination, to: source)
            throw error
        }
        groups = (try? store.fetchGroups()) ?? groups
        rememberWorkspaceFile(destination)
        for session in sessions.values {
            session.didMoveWorkspaceFile(
                from: source, to: destination, sourceVersion: sourceVersion,
                importedIntoCurrentWorkspace: session.workspace.id == workspaceID
            )
        }
        return destination
    }

    func renameWorkspaceItem(_ source: URL, to newName: String) throws -> URL {
        let stdSource = source.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stdSource.path, isDirectory: &isDir) else {
            throw FileOperationError.sourceMissing
        }
        let sourceVersion: DocumentFileVersion? = isDir.boolValue ? nil : (try? DocumentFileVersion.read(at: stdSource))
        let result = FileOperationsService().renameItem(at: stdSource, to: newName)
        let destination = try result.get()
        guard destination.path != stdSource.path else { return destination }

        do {
            if isDir.boolValue {
                try store.replaceFolderPathPrefix(stdSource, with: destination)
            } else {
                try store.replaceFilePath(stdSource, with: destination)
            }
        } catch {
            try? FileManager.default.moveItem(at: destination, to: stdSource)
            throw error
        }

        groups = (try? store.fetchGroups()) ?? groups
        if !isDir.boolValue {
            rememberWorkspaceFile(destination)
        }
        for session in sessions.values {
            if isDir.boolValue {
                session.didRenameWorkspaceFolder(from: stdSource, to: destination)
            } else {
                session.didMoveWorkspaceFile(from: stdSource, to: destination, sourceVersion: sourceVersion)
            }
        }
        return destination
    }

    func notifySessionsFolderTreeChanged() {
        for session in sessions.values {
            session.refreshFileTree()
        }
    }

    func rememberWorkspaceFile(_ file: URL) {
        if usesPersistentAppServices { LocationPermissionPrompter.shared.saveBookmark(for: file) }
    }

    public func updateWorkspace(_ workspace: Workspace) {
        do {
            try store.saveWorkspace(workspace)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return
        }
        for session in sessions.values where session.workspace.id == workspace.id {
            session.refreshFileTree()
        }
    }

    public func moveWorkspace(id: UUID, by offset: Int) {
        do {
            try store.moveWorkspace(id: id, by: offset)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
        }
    }

    private func reloadWorkspaces() throws {
        workspaces = try store.fetchWorkspaces()
        for session in sessions.values {
            if let workspace = workspaces.first(where: { $0.id == session.workspace.id }),
               workspace != session.workspace {
                session.workspace = workspace
            }
        }
    }

    public func confirmAndDeleteWorkspace(_ workspace: Workspace) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Delete workspace “\(workspace.name)”?"
        let groupCount = groups(in: workspace.id).count
        let groupHint = groupCount > 0
            ? " This will also remove its \(groupCount) workspace \(groupCount == 1 ? "group" : "groups")."
            : ""
        alert.informativeText = "Your files and folders on disk will not be deleted.\(groupHint)"
        alert.alertStyle = .warning
        let deleteBtn = alert.addButton(withTitle: "Delete Workspace")
        deleteBtn.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        deleteWorkspace(id: workspace.id)
        return true
    }

    public func deleteWorkspace(id: UUID) {
        do {
            try store.deleteWorkspace(id: id)
            try reloadWorkspaces()
        } catch {
            activeSession?.showStatus(error.localizedDescription)
            return
        }
        groups.removeAll { $0.workspaceID == id }

        if appSettings.lastActiveWorkspaceID == id {
            appSettings.lastActiveWorkspaceID = workspaces.first?.id
        }
        if let lastGroupID = appSettings.lastActiveGroupID,
           !groups.contains(where: { $0.id == lastGroupID }) {
            appSettings.lastActiveGroupID = nil
        }
        if let first = workspaces.first {
            defaultWorkspaceID = first.id
        }
        try? store.saveSettings(appSettings)

        for session in sessions.values where session.workspace.id == id {
            if let fallback = workspaces.first {
                session.switchWorkspace(to: fallback)
            } else {
                session.becomeIndependentWindow()
            }
        }
    }

    var groupsByName: [WorkspaceGroup] {
        groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var independentGroups: [WorkspaceGroup] {
        groupsByName.filter { $0.isIndependent }
    }

    public func groups(in workspaceID: UUID) -> [WorkspaceGroup] {
        groupsByName.filter { $0.workspaceID == workspaceID }
    }

    public func createGroup(
        name: String,
        workspaceID: UUID?,
        color: WorkspaceColor,
        filePaths: [String] = []
    ) -> WorkspaceGroup {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = WorkspaceGroup(
            name: trimmed.isEmpty ? "Group" : trimmed,
            workspaceID: workspaceID,
            color: color,
            filePaths: filePaths,
            sortOrder: groups.count
        )
        try? store.saveGroup(group)
        groups.append(group)
        return group
    }

    public func updateGroup(_ group: WorkspaceGroup) {
        try? store.saveGroup(group)
        if let idx = groups.firstIndex(where: { $0.id == group.id }) {
            groups[idx] = group
        }
        for session in sessions.values where session.activeGroup?.id == group.id {
            session.activeGroup = group
            session.refreshFileTree()
        }
    }

    @discardableResult
    func assignGroup(_ groupID: UUID, to workspaceID: UUID) throws -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              let workspace = workspaces.first(where: { $0.id == workspaceID }),
              groups[index].workspaceID != workspaceID else { return false }

        var group = groups[index]
        group.workspaceID = workspaceID
        try store.saveGroup(group)
        groups[index] = group
        for session in sessions.values where session.activeGroup?.id == groupID {
            session.didAssignActiveGroup(group, to: workspace)
        }
        return true
    }

    public func deleteGroup(id: UUID) {
        try? store.deleteGroup(id: id)
        groups.removeAll { $0.id == id }
        for session in sessions.values where session.activeGroup?.id == id {
            session.exitGroup()
        }
    }

    @ObservationIgnored private var recentWindowIDs: [UUID] = []
    @ObservationIgnored private var windowCycleOrder: [UUID] = []
    @ObservationIgnored private var windowCycleIndex = 0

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

    public func markWorkspaceActive(_ id: UUID) {
        guard isPersistedWorkspace(id) else { return }
        defaultWorkspaceID = id
        appSettings.lastActiveWorkspaceID = id
        try? store.saveSettings(appSettings)
    }

    public func markGroupActive(_ groupID: UUID?) {
        appSettings.lastActiveGroupID = groupID
        try? store.saveSettings(appSettings)
    }

    public func toggleAIEnabled() {
        setAIEnabled(!appSettings.isAIEnabled)
    }

    public func disableAllAI() {
        setAIEnabled(false)
    }

    public func setAIEnabled(_ enabled: Bool) {
        appSettings.isAIEnabled = enabled
        aiGatekeeper.setAIEnabled(enabled)
        try? store.saveSettings(appSettings)
    }

    public func updateAppSettings(_ transform: (inout AppSettings) -> Void) {
        var next = appSettings
        transform(&next)
        if next.defaultMarkdownViewMode != appSettings.defaultMarkdownViewMode {
            for session in sessions.values {
                session.updateDefaultMarkdownViewMode(next.defaultMarkdownViewMode)
            }
        }
        appSettings = next
        aiGatekeeper.setAIEnabled(next.isAIEnabled)
        try? store.saveSettings(next)
    }

    public func applyViewDefaultsToOpenWindows() {
        for session in sessions.values {
            session.applySettingsDefaults(appSettings)
        }
    }

    public func saveNewSignature(name: String, pngData: Data) {
        let signature = SavedSignature(name: name, pngData: pngData)
        try? store.saveSignature(signature)
        savedSignatures.insert(signature, at: 0)
    }

    public func deleteSignature(_ signature: SavedSignature) {
        try? store.deleteSignature(id: signature.id)
        savedSignatures.removeAll { $0.id == signature.id }
    }

    // MARK: - CLI Command Processing

    @discardableResult
    public func processPendingCLICommands() -> Bool {
        let envelopes = cliQueue.dequeueAll()
        guard !envelopes.isEmpty else { return false }
        for envelope in envelopes {
            handleCLICommand(envelope.command)
        }
        onCLICommandHandled?()
        return true
    }

    public func handleCLICommand(_ command: CLICommand) {
        switch command {
        case .showHelp:
            NSApp.activate(ignoringOtherApps: true)

        case .openApp:
            let id = createStartupWindowID()
            bringWindowToFront(id)
            requestOpenWindow(id)

        case .openFiles(let paths):
            let urls = paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
            openFilesInIndependentWindowOrFreshStartup(urls)

        case .openWorkspaceByID(let workspaceID, let newWindow):
            openWorkspaceByID(workspaceID, newWindow: newWindow)

        case .openGroupByID(let groupID, let newWindow):
            openGroupByID(groupID, newWindow: newWindow)

        case .openWorkspace(let directoryPath, let temporary):
            let rawDirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let dirURL = LocationPermissionPrompter.shared.requestAccessIfNeeded(
                for: rawDirURL,
                isDirectory: true,
                reason: "Opening workspace folder via ppp CLI.",
                forcePrompt: true
            ) ?? rawDirURL
            if temporary {
                openDirectoryInNewIndependentWindow(dirURL)
            } else {
                if let existing = workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == dirURL.path }) {
                    markWorkspaceActive(existing.id)
                    requestOpenWindow(existing.id)
                } else {
                    let created = createWorkspace(name: dirURL.lastPathComponent, color: .sage, rootURL: dirURL)
                    requestOpenWindow(created.id)
                }
            }

        case .openGroup(let paths, let workspaceName, let temporary):
            let matchedWorkspace: Workspace?
            if let workspaceName {
                matchedWorkspace = CLIArgumentParser.matchWorkspace(named: workspaceName, in: workspaces)
                guard matchedWorkspace != nil else {
                    activeSession?.showStatus("Workspace '\(workspaceName)' not found")
                    return
                }
            } else {
                matchedWorkspace = nil
            }

            let firstName = URL(fileURLWithPath: paths[0]).deletingPathExtension().lastPathComponent
            let groupName = paths.count == 1 ? firstName : "\(firstName) +\(paths.count - 1)"

            let group: WorkspaceGroup
            if temporary {
                group = WorkspaceGroup(
                    name: groupName,
                    workspaceID: matchedWorkspace?.id,
                    color: matchedWorkspace?.color ?? .amber,
                    filePaths: paths,
                    sortOrder: groups.count
                )
            } else {
                group = createGroup(
                    name: groupName,
                    workspaceID: matchedWorkspace?.id,
                    color: matchedWorkspace?.color ?? .lavender,
                    filePaths: paths
                )
            }

            let targetSession: WorkspaceSessionController
            if let ws = matchedWorkspace {
                targetSession = session(for: ws.id)
                targetSession.switchToGroup(group, isTemporary: temporary)
            } else if temporary {
                let tempID = createTemporaryWindowID()
                targetSession = session(for: tempID)
                targetSession.switchToGroup(group, isTemporary: true)
            } else {
                targetSession = activeSession ?? session(for: defaultWorkspaceID)
                targetSession.switchToGroup(group, isTemporary: false)
            }

            for path in paths {
                targetSession.openFile(URL(fileURLWithPath: path), inNewTab: true, allowOutsideWorkspacePrompt: false)
            }
            let targetKey = windowKey(for: targetSession)
            bringWindowToFront(targetKey)
            requestOpenWindow(targetKey)

        case .newDocument(let kind, let directoryPath, let fileName):
            let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true).standardizedFileURL
            let targetWS = workspaces.first(where: { $0.rootURL?.standardizedFileURL.path == dirURL.path })
            let targetSession = targetWS.map { session(for: $0.id) } ?? activeSession ?? session(for: defaultWorkspaceID)

            switch kind {
            case .pdf:
                targetSession.pendingNewDocumentDirectory = dirURL
                targetSession.preferredNewDocumentType = .pdf
                targetSession.pendingNewDocumentName = fileName ?? ""
                targetSession.isNewDocumentSheetPresented = true
            case .markdown:
                if let created = try? fileSystem.createMarkdownNote(named: fileName ?? "Untitled", in: dirURL) {
                    targetSession.refreshFileTree()
                    targetSession.openFile(created)
                }
            }
            let targetKey = windowKey(for: targetSession)
            bringWindowToFront(targetKey)
            requestOpenWindow(targetKey)
        }
    }

    // MARK: - Deep Links & ID-Based Opening (Raycast / Tinycast)

    public func handleDeepLinkURL(_ url: URL) {
        guard url.scheme?.lowercased() == "previewplusplus",
              let parsed = parseDeepLink(url) else {
            return
        }
        switch parsed {
        case .workspace(let id, let newWindow):
            openWorkspaceByID(id, newWindow: newWindow)
        case .group(let id, let newWindow):
            openGroupByID(id, newWindow: newWindow)
        }
    }

    private enum DeepLinkTarget {
        case workspace(UUID, newWindow: Bool)
        case group(UUID, newWindow: Bool)
    }

    private func parseDeepLink(_ url: URL) -> DeepLinkTarget? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let action = (components.host ?? "").lowercased()
        let pathTrimmed = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let route = action.isEmpty ? pathTrimmed : action
        let queryItems = components.queryItems ?? []
        let idValue = queryItems.first(where: { $0.name == "id" })?.value
        let newWindowFlag = queryItems.first(where: { $0.name == "newWindow" })?.value
        let newWindow = (newWindowFlag == "1" || newWindowFlag?.lowercased() == "true")

        guard let idString = idValue, let uuid = UUID(uuidString: idString) else {
            return nil
        }
        switch route {
        case "open-workspace", "workspace":
            return .workspace(uuid, newWindow: newWindow)
        case "open-group", "group":
            return .group(uuid, newWindow: newWindow)
        default:
            return nil
        }
    }

    private func createSessionForDeepLink(_ url: URL) -> UUID? {
        guard let parsed = parseDeepLink(url) else { return nil }
        switch parsed {
        case .workspace(let id, _):
            guard let ws = resolveWorkspace(id: id) else { return nil }
            let winID = createStartupWindowID(startWorkspaceCountdown: false)
            let target = session(for: winID)
            target.switchWorkspace(to: ws)
            focusedSession = target
            pendingFrontWindowID = winID
            return winID
        case .group(let id, _):
            guard let group = resolveGroup(id: id) else { return nil }
            let winID = createStartupWindowID(startWorkspaceCountdown: false)
            let target = session(for: winID)
            target.switchToGroup(group)
            focusedSession = target
            pendingFrontWindowID = winID
            return winID
        }
    }

    private func resolveWorkspace(id: UUID) -> Workspace? {
        if let existing = workspaces.first(where: { $0.id == id }) {
            return existing
        }
        if let reloaded = try? store.fetchWorkspaces() {
            workspaces = reloaded
            return reloaded.first(where: { $0.id == id })
        }
        return nil
    }

    private func resolveGroup(id: UUID) -> WorkspaceGroup? {
        if let existing = groups.first(where: { $0.id == id }) {
            return existing
        }
        if let reloaded = try? store.fetchGroups() {
            groups = reloaded
            return reloaded.first(where: { $0.id == id })
        }
        return nil
    }

    private func windowKey(for targetSession: WorkspaceSessionController) -> UUID {
        sessions.first(where: { $0.value === targetSession })?.key ?? targetSession.workspace.id
    }

    private func firstOpenNonTemporarySession() -> (key: UUID, session: WorkspaceSessionController)? {
        if let focused = focusedSession {
            let key = windowKey(for: focused)
            if openWindowsBySessionID[key]?.window != nil, !focused.isTemporaryWindow {
                return (key, focused)
            }
        }
        for (key, candidate) in sessions where openWindowsBySessionID[key]?.window != nil && !candidate.isTemporaryWindow {
            return (key, candidate)
        }
        return nil
    }

    public func openWorkspaceByID(_ workspaceID: UUID, newWindow: Bool = false) {
        guard let ws = resolveWorkspace(id: workspaceID) else { return }

        if !newWindow {
            // Focus an existing window already showing this workspace if one is open.
            for (key, existing) in sessions where openWindowsBySessionID[key]?.window != nil
                && existing.workspace.id == ws.id
                && !existing.isTemporaryWindow {
                if existing.activeGroup != nil {
                    existing.exitGroup()
                }
                focusedSession = existing
                bringWindowToFront(key)
                return
            }

            if let openHost = firstOpenNonTemporarySession() {
                openHost.session.switchWorkspace(to: ws)
                focusedSession = openHost.session
                bringWindowToFront(openHost.key)
                return
            }
        }

        let winID = createStartupWindowID(startWorkspaceCountdown: false)
        let newSession = session(for: winID)
        newSession.switchWorkspace(to: ws)
        focusedSession = newSession
        bringWindowToFront(winID)
        requestOpenWindow(winID)
    }

    public func openGroupByID(_ groupID: UUID, newWindow: Bool = false) {
        guard let group = resolveGroup(id: groupID) else { return }

        if !newWindow {
            for (key, existing) in sessions where openWindowsBySessionID[key]?.window != nil
                && existing.activeGroup?.id == group.id {
                focusedSession = existing
                bringWindowToFront(key)
                return
            }

            if let openHost = firstOpenNonTemporarySession() {
                openHost.session.switchToGroup(group)
                focusedSession = openHost.session
                bringWindowToFront(openHost.key)
                return
            }
        }

        let winID = createStartupWindowID(startWorkspaceCountdown: false)
        let newSession = session(for: winID)
        newSession.switchToGroup(group)
        focusedSession = newSession
        bringWindowToFront(winID)
        requestOpenWindow(winID)
    }
}
