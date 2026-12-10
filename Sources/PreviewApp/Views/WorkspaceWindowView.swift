import AppKit
import Combine
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceWindowView: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: WorkspaceSessionController

    @State private var showNewWorkspaceSheet = false
    @FocusState private var isFindFieldFocused: Bool
    @State private var isHoveringFullScreenTop = false
    @State private var isHoveringFullScreenEdge = false
    @State private var isHoveringFullScreenToolbar = false
    @State private var isHoveringFullScreenTabList = false
    @State private var fullScreenPointerRegion: CGRect?
    @State private var removeFullScreenPointerMonitors: (() -> Void)?
    @State private var closeFullScreenTabsTask: Task<Void, Never>?
    @State private var leftSidebarWidth: CGFloat = 244
    @State private var rightInspectorWidth: CGFloat = 252
    @State private var dragStartLeftWidth: CGFloat?
    @State private var dragStartRightWidth: CGFloat?

    private var isShowingCountdownOverlay: Bool {
        session.isWorkspaceAutoOpenActive
            && session.tabs.isEmpty
            && (!coordinator.workspaces.isEmpty || !coordinator.independentGroups.isEmpty)
            && !session.isQuickOpenPresented
    }

    private var isPointerInFullScreenNavigation: Bool {
        isHoveringFullScreenEdge || isHoveringFullScreenToolbar || isHoveringFullScreenTabList
    }

    private var fullScreenToolbarBottom: CGFloat {
        session.fullScreenTopInset + TopTabBarView.barHeight
    }

    var body: some View {
        let islandShape = ConcentricRectangle(
            corners: .concentric(minimum: .fixed(AppGlassLayout.islandCornerRadius)),
            isUniform: true
        )
        let edgePad = AppGlassLayout.windowPadding
        let sideHoverTopInset = session.isFullScreen ? fullScreenToolbarBottom : 0

        ZStack(alignment: .top) {
            Color(nsColor: AppSurfaceColors.windowCanvasBackground)
                .ignoresSafeArea()

            GeometryReader { windowGeo in
                let maxPaneWidth = max(220, floor(windowGeo.size.width / 3.0))
                let effectiveLeftWidth = min(max(180, leftSidebarWidth), maxPaneWidth)
                let effectiveRightWidth = min(max(180, rightInspectorWidth), maxPaneWidth)

                GlassEffectContainer(spacing: AppGlassLayout.islandGap) {
                    HStack(spacing: 0) {
                        if !session.isFullScreen && session.uiState.isLeftSidebarVisible {
                            HStack(spacing: 0) {
                                leftIsland(width: effectiveLeftWidth, shape: islandShape)

                                PaneResizeDivider(width: AppGlassLayout.islandGap, isLeading: true) { delta in
                                    if dragStartLeftWidth == nil {
                                        dragStartLeftWidth = effectiveLeftWidth
                                    }
                                    let base = dragStartLeftWidth ?? effectiveLeftWidth
                                    leftSidebarWidth = min(max(180, base + delta), maxPaneWidth)
                                } onEnded: {
                                    dragStartLeftWidth = nil
                                }
                            }
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        }

                        contentSurface(shape: islandShape)

                        if !session.isFullScreen && session.uiState.isRightInspectorVisible {
                            HStack(spacing: 0) {
                                PaneResizeDivider(width: AppGlassLayout.islandGap, isLeading: false) { delta in
                                    if dragStartRightWidth == nil {
                                        dragStartRightWidth = effectiveRightWidth
                                    }
                                    let base = dragStartRightWidth ?? effectiveRightWidth
                                    rightInspectorWidth = min(max(180, base - delta), maxPaneWidth)
                                } onEnded: {
                                    dragStartRightWidth = nil
                                }

                                rightIsland(width: effectiveRightWidth, shape: islandShape)
                            }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .padding(session.isFullScreen ? 0 : edgePad)
                }
                .overlay(alignment: .leading) {
                    if session.isFullScreen || !session.uiState.isLeftSidebarVisible {
                        HStack(spacing: 0) {
                            if session.leftSidebarOverlay.isVisible {
                                LeftSidebarView(session: session)
                                    .frame(width: effectiveLeftWidth)
                                    .modifier(SidePanelSurface(shape: RoundedRectangle(cornerRadius: AppGlassLayout.islandCornerRadius)))
                                    .shadow(color: .black.opacity(0.14), radius: 14, x: 4)
                                    .padding(.vertical, edgePad)
                                    .padding(.leading, edgePad)
                                    .transition(.move(edge: .leading).combined(with: .opacity))
                            } else {
                                Color.clear
                                    .frame(width: 14)
                                    .contentShape(Rectangle())
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            session.leftSidebarOverlay.setHovering(hovering)
                        }
                        .animation(.easeOut(duration: 0.16), value: session.leftSidebarOverlay.isVisible)
                        .padding(.top, sideHoverTopInset)
                    }
                }
                .overlay(alignment: .trailing) {
                    if session.isFullScreen || !session.uiState.isRightInspectorVisible {
                        HStack(spacing: 0) {
                            if session.rightInspectorOverlay.isVisible {
                                RightInspectorView(
                                    session: session,
                                    onRequestSlideInSheet: { session.isSlideInSheetPresented = true },
                                    onRequestSignaturePad: { session.isSignaturePadPresented = true }
                                )
                                .frame(width: effectiveRightWidth)
                                .modifier(SidePanelSurface(shape: RoundedRectangle(cornerRadius: AppGlassLayout.islandCornerRadius)))
                                .shadow(color: .black.opacity(0.14), radius: 14, x: -4)
                                .padding(.vertical, edgePad)
                                .padding(.trailing, edgePad)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                            } else {
                                Color.clear
                                    .frame(width: 14)
                                    .contentShape(Rectangle())
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            session.rightInspectorOverlay.setHovering(hovering)
                        }
                        .animation(.easeOut(duration: 0.16), value: session.rightInspectorOverlay.isVisible)
                        .padding(.top, sideHoverTopInset)
                    }
                }
                .overlay(alignment: .top) {
                    if session.isFullScreen {
                        fullScreenNavigation(availableHeight: windowGeo.size.height)
                    }
                }
            }
        }
        .onChange(of: isPointerInFullScreenNavigation) { _, hovering in
            updateFullScreenTabsHover(hovering)
        }
        .blur(radius: isShowingCountdownOverlay ? 4.5 : 0)
        .allowsHitTesting(!isShowingCountdownOverlay)
        .coordinateSpace(name: "previewTitleBar")
        .coordinateSpace(name: "workspaceWindow")
        .animation(.easeOut(duration: 0.22), value: isShowingCountdownOverlay)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if let message = session.statusMessage {
                Text(message)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .overlay {
            if isShowingCountdownOverlay {
                workspaceCountdownOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(15)
            }
        }
        .overlay {
            if session.isQuickOpenPresented {
                QuickOpenAddressBar(session: session) {
                    session.isQuickOpenPresented = false
                }
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .overlay(alignment: .topLeading) {
            if session.isWorkspaceSwitcherPresented {
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.12)) {
                                session.isWorkspaceSwitcherPresented = false
                            }
                        }

                    let offset = WorkspaceSwitcherLayout.panelOffset(
                        pillFrame: session.workspacePillFrame,
                        isFullScreen: session.isFullScreen,
                        fullScreenTopInset: session.fullScreenTopInset
                    )

                    WorkspaceSwitcherPopoverView(
                        session: session,
                        onRequestNewWorkspace: {
                            session.isWorkspaceSwitcherPresented = false
                            showNewWorkspaceSheet = true
                        },
                        onOpenWorkspaceInNewWindow: { ws in
                            session.isWorkspaceSwitcherPresented = false
                            coordinator.openWorkspaceByID(ws.id, newWindow: true)
                        },
                        onDismiss: {
                            session.isWorkspaceSwitcherPresented = false
                        }
                    )
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 22, y: 10)
                    .padding(.leading, offset.x)
                    .padding(.top, offset.y)
                }
                // Match `.coordinateSpace(name: "workspaceWindow")` origin above the titlebar safe area
                // so the switcher hugs the pill and overlaps the directory header bar without any gap.
                .ignoresSafeArea(.container, edges: .top)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .topLeading)))
                .zIndex(22)
            }
        }
        .overlay {
            if session.isTabSwitcherPresented {
                TabSwitcherOverlayView(session: session)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .zIndex(25)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isShowingCountdownOverlay)
        .animation(.easeOut(duration: 0.12), value: session.isTabSwitcherPresented)
        .animation(.easeOut(duration: 0.14), value: session.isWorkspaceSwitcherPresented)
        .animation(.easeOut(duration: 0.14), value: session.isQuickOpenPresented)
        .animation(.easeOut(duration: 0.16), value: session.uiState.isLeftSidebarVisible)
        .animation(.easeOut(duration: 0.16), value: session.uiState.isRightInspectorVisible)
        .sheet(isPresented: $session.isWorkspaceContentSearchPresented) {
            WorkspaceContentSearchView(session: session)
        }
        .sheet(isPresented: $showNewWorkspaceSheet) {
            NewWorkspaceSheet { created in
                session.switchWorkspace(to: created)
            }
        }
        .sheet(isPresented: $session.isSlideInSheetPresented) {
            SlideInPagesSheet(session: session)
        }
        .sheet(isPresented: $session.isSignaturePadPresented) {
            SignaturePadView(
                onSave: { name, pngData in
                    coordinator.saveNewSignature(name: name, pngData: pngData)
                    session.isSignaturePadPresented = false
                    session.showStatus("Saved signature “\(name)”")
                },
                onCancel: {
                    session.isSignaturePadPresented = false
                }
            )
        }
        .sheet(isPresented: $session.isNewDocumentSheetPresented) {
            NewDocumentSheet(session: session)
        }
        .sheet(isPresented: $session.isNewGroupSheetPresented) {
            NewGroupSheet(session: session)
        }
        .sheet(item: $session.renamingTab) { tab in
            TabRenameSheet(originalURL: tab.fileURL) { newName in
                session.renameSidebarItem(at: tab.fileURL, to: newName)
            }
        }
        .alert(
            "Not available for independent files",
            isPresented: Binding(
                get: { session.independentFileNotice != nil },
                set: { if !$0 { session.independentFileNotice = nil } }
            )
        ) {
            Button("Open Folder as Workspace") {
                session.openParentFolderAsWorkspaceForNotice()
            }
            Button("OK", role: .cancel) {
                session.independentFileNotice = nil
            }
        } message: {
            Text("In-place image rendering and attachments are only available for files in a workspace.")
        }
        .background(
            WindowChromeConfigurator(
                titleBarHeight: AppGlassLayout.headerHeight,
                titleBarTopInset: session.isFullScreen ? 0 : AppGlassLayout.windowPadding,
                trafficLightInsetX: AppGlassLayout.windowPadding + AppGlassLayout.trafficLightOriginOffsetX,
                onBecomeKey: {
                    coordinator.markSessionFocused(session)
                    if let tab = session.activeTab { session.checkForExternalDocumentChange(tab.id) }
                },
                onFullScreenChanged: { isFS, topInset in
                    if session.fullScreenTopInset != topInset {
                        session.fullScreenTopInset = topInset
                    }
                    guard session.isFullScreen != isFS else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        closeFullScreenTabsTask?.cancel()
                        isHoveringFullScreenTop = false
                        isHoveringFullScreenEdge = false
                        isHoveringFullScreenToolbar = false
                        isHoveringFullScreenTabList = false
                        session.isFullScreen = isFS
                    }
                },
                shouldMaximizeOnDoubleClick: { point in
                    session.canDragWindow(at: point)
                },
                onEscapePressed: {
                    if session.tabDragController.cancelDrag(session: session) {
                        return true
                    }
                    if session.isTabSwitcherPresented {
                        session.cancelTabSwitcher()
                        return true
                    }
                    if session.isWorkspaceSwitcherPresented {
                        session.isWorkspaceSwitcherPresented = false
                        return true
                    }
                    if session.isQuickOpenPresented {
                        session.isQuickOpenPresented = false
                        return true
                    }
                    if session.isWorkspaceAutoOpenActive {
                        session.stayIndependentWindow()
                        return true
                    }
                    if session.pdfInteractionMode != .browse
                        || session.armedMarkdownFormat != nil
                        || session.activeFreeTextSession != nil {
                        session.disarmAllTools()
                        return true
                    }
                    return false
                },
                onOptionArrowStep: { delta in
                    session.cycleActiveAnnotationColor(by: delta)
                },
                onNumberKeyPressed: { number in
                    guard session.isWorkspaceAutoOpenActive,
                          let ws = (session.workspaceOpenCandidates ?? coordinator.workspaces).first(where: { $0.number == number }) else {
                        return false
                    }
                    session.chooseStartupWorkspace(ws)
                    return true
                },
                onCtrlTabPressed: { backward in
                    if coordinator.cycleWindows(backward: backward, from: session) { return true }
                    guard session.tabs.count >= 2 else { return false }
                    session.stepTabSwitcher(backward: backward)
                    return true
                },
                onCtrlShiftArrow: { direction in
                    guard let activeID = session.uiState.activeTabID else { return false }
                    return session.moveTabStep(activeID, direction: direction)
                },
                onNavigateHistory: { direction in
                    direction < 0 ? session.navigateBack() : session.navigateForward()
                },
                onPDFArrowPressed: { direction in
                    guard !session.isQuickOpenPresented, !session.isTabSwitcherPresented,
                          !session.isWorkspaceSwitcherPresented, !session.isWorkspaceAutoOpenActive else {
                        return false
                    }
                    return session.handlePDFArrow(direction)
                },
                onControlReleased: {
                    coordinator.finishWindowCycle()
                    session.commitTabSwitcherSelection()
                },
                onUndoStateChanged: {
                    session.notifyUndoStateChanged()
                },
                onWindowAttached: { window in
                    coordinator.registerWindow(window, forSession: session)
                },
                onWindowClosed: {
                    stopFullScreenPointerTracking()
                    coordinator.unregisterWindow(forSession: session)
                }
            )
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            WorkspaceFileDrop.accept(providers, in: session, openInTab: true)
        }
        .onExitCommand {
            if session.isWorkspaceSwitcherPresented {
                session.isWorkspaceSwitcherPresented = false
            } else if session.isQuickOpenPresented {
                session.isQuickOpenPresented = false
            } else {
                session.disarmAllTools()
            }
        }
        .onChange(of: session.dockWindowTitle, initial: true) { _, _ in
            coordinator.updateWindowTitle(for: session)
        }
        .focusedSceneValue(\.activeWorkspaceSession, session)
    }

    // MARK: - Three Floating Islands

    private func leftIsland(width: CGFloat, shape: ConcentricRectangle) -> some View {
        VStack(spacing: 0) {
            leftIslandHeader
            Divider().opacity(0.35)
            LeftSidebarView(session: session)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .modifier(SidePanelSurface(shape: shape))
    }

    private var leftIslandHeader: some View {
        HStack(spacing: 6) {
            Spacer().frame(width: 68)
            WorkspaceMenuPillView(session: session, isCompact: true)
                .registerTitleBarRegion(.control)
            Spacer(minLength: 2)
            Button {
                session.toggleLeftSidebar()
            } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hide Folder Sidebar")
            .help("Hide Folder Pane (⌘B)")
            .registerTitleBarRegion(.control)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: AppGlassLayout.headerHeight)
        .contentShape(Rectangle())
        .registerTitleBarRegion(.bar)
    }

    private func contentSurface(shape: ConcentricRectangle) -> some View {
        VStack(spacing: 0) {
            if !session.isFullScreen {
                VStack(spacing: 0) {
                    TopTabBarView(
                        session: session,
                        showLeftSidebarControls: !session.uiState.isLeftSidebarVisible
                    ) {
                        showNewWorkspaceSheet = true
                    }

                    contentNavigationBar
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            GeometryReader { geo in
                splitPanesCanvas(availableWidth: geo.size.width)
                    .onAppear { session.availableCanvasWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, newWidth in
                        session.availableCanvasWidth = newWidth
                    }
            }
            .overlay(alignment: .topTrailing) {
                if session.activeFreeTextSession != nil {
                    FreeTextInspectorMiniPane(session: session)
                        .padding(.top, session.isFullScreen ? fullScreenToolbarBottom + 12 : 44)
                        .padding(.trailing, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .overlay {
            if !session.isFullScreen {
                shape.stroke(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(session.isFullScreen ? AnyShape(Rectangle()) : AnyShape(shape))
    }

    private var contentNavigationBar: some View {
        HStack(spacing: 8) {
            NavigationPillView(session: session)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
    }

    private func rightIsland(width: CGFloat, shape: ConcentricRectangle) -> some View {
        VStack(spacing: 0) {
            rightIslandHeader
            Divider().opacity(0.35)
            RightInspectorView(
                session: session,
                onRequestSlideInSheet: { session.isSlideInSheetPresented = true },
                onRequestSignaturePad: { session.isSignaturePadPresented = true }
            )
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .modifier(SidePanelSurface(shape: shape))
    }

    private var rightIslandHeader: some View {
        HStack(spacing: 6) {
            Text("Inspector")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                session.toggleRightInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hide Tools Inspector")
            .help("Hide Tools Pane (⌘⌥B)")
            .registerTitleBarRegion(.control)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: AppGlassLayout.headerHeight)
        .contentShape(Rectangle())
        .registerTitleBarRegion(.bar)
    }

    private func fullScreenNavigation(availableHeight: CGFloat) -> some View {
        let show = isHoveringFullScreenTop || session.isWorkspaceSwitcherPresented
        let bottomPadding = AppGlassLayout.windowPadding
        let tabPanelHeight = max(0, availableHeight - fullScreenToolbarBottom - bottomPadding)
        return VStack(alignment: .leading, spacing: 0) {
            if show {
                VStack(alignment: .leading, spacing: 0) {
                    Color(nsColor: AppSurfaceColors.tabStripTrackBackground)
                        .frame(height: session.fullScreenTopInset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    TopTabBarView(session: session, showHorizontalTabs: false) {
                        showNewWorkspaceSheet = true
                    }
                    .onHover { isHoveringFullScreenToolbar = $0 }
                    .onDisappear { isHoveringFullScreenToolbar = false }

                    if !session.tabs.isEmpty {
                        VerticalTabsSpaceView(session: session, availableHeight: tabPanelHeight)
                            .frame(width: 248)
                            .modifier(SidePanelSurface(shape: RoundedRectangle(cornerRadius: 12)))
                            .shadow(color: .black.opacity(0.20), radius: 14, x: 2, y: 6)
                            .padding(.leading, 8)
                            .onHover { isHoveringFullScreenTabList = $0 }
                            .onDisappear { isHoveringFullScreenTabList = false }
                    }
                }
                .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.22), value: show)
        .onAppear(perform: refreshFullScreenPointerTracking)
        .onDisappear(perform: stopFullScreenPointerTracking)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification),
                   NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification))) { notification in
            guard let window = notification.object as? NSWindow,
                  window === coordinator.window(forSession: session) else { return }
            refreshFullScreenPointerTracking()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))) { _ in
            refreshFullScreenPointerTracking()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
            refreshFullScreenPointerTracking()
        }
        .onChange(of: fullScreenToolbarBottom) {
            refreshFullScreenPointerTracking()
        }
    }

    private func refreshFullScreenPointerTracking() {
        guard session.isFullScreen, NSApp.isActive,
              let window = coordinator.window(forSession: session),
              window.isKeyWindow, window.isOnActiveSpace, let screen = window.screen else {
            stopFullScreenPointerTracking()
            return
        }
        let frame = screen.frame
        let region = CGRect(x: frame.minX, y: frame.maxY - fullScreenToolbarBottom,
                            width: frame.width, height: fullScreenToolbarBottom)
        fullScreenPointerRegion = region
        if removeFullScreenPointerMonitors == nil {
            let acceptedMouseMoves = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            let local = NSEvent.addLocalMonitorForEvents(matching: movement) { event in
                updateFullScreenTopEdge()
                return event
            }
            // The native menu bar can receive pointer events outside the hosting window.
            let global = NSEvent.addGlobalMonitorForEvents(matching: movement) { _ in
                MainActor.assumeIsolated { updateFullScreenTopEdge() }
            }
            removeFullScreenPointerMonitors = { [weak window] in
                if let local { NSEvent.removeMonitor(local) }
                if let global { NSEvent.removeMonitor(global) }
                window?.acceptsMouseMovedEvents = acceptedMouseMoves
            }
        }
        updateFullScreenTopEdge()
    }

    private func stopFullScreenPointerTracking() {
        fullScreenPointerRegion = nil
        removeFullScreenPointerMonitors?()
        removeFullScreenPointerMonitors = nil
        isHoveringFullScreenEdge = false
    }

    private func updateFullScreenTopEdge() {
        guard let region = fullScreenPointerRegion else { return }
        let mouse = NSEvent.mouseLocation
        let atTop = mouse.x >= region.minX && mouse.x < region.maxX
            && mouse.y >= region.minY && mouse.y <= region.maxY
        if atTop != isHoveringFullScreenEdge {
            isHoveringFullScreenEdge = atTop
        }
    }

    private func updateFullScreenTabsHover(_ hovering: Bool) {
        closeFullScreenTabsTask?.cancel()
        guard session.isFullScreen else { return }
        if hovering {
            isHoveringFullScreenTop = true
        } else {
            // Allow time to cross the seam between the trigger, toolbar and vertical list.
            closeFullScreenTabsTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
                if !isPointerInFullScreenNavigation { isHoveringFullScreenTop = false }
            }
        }
    }

    @ViewBuilder
    private func splitPanesCanvas(availableWidth: CGFloat) -> some View {
        let layout = session.resolveSplitLayout(availableWidth: availableWidth)

        if session.tabs.isEmpty {
            emptyWelcomeCanvas
        } else {
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    ForEach(Array(layout.visiblePanes.enumerated()), id: \.element.id) { index, resolved in
                        paneContentView(for: resolved.pane)
                            .frame(width: resolved.width)
                            .frame(maxHeight: .infinity)
                            .overlay(alignment: .top) {
                                if layout.visiblePanes.count > 1, session.uiState.focusedPaneID == resolved.id {
                                    session.headerColor.swiftUIColor.opacity(0.65)
                                        .frame(height: 1.5)
                                        .allowsHitTesting(false)
                                }
                            }
                            .contentShape(Rectangle())
                            .simultaneousGesture(TapGesture().onEnded {
                                focusClickedPane(resolved.id)
                            })
                        if index + 1 < layout.visiblePanes.count {
                            SplitPaneResizeDivider { deltaX in
                                session.updatePaneWeightsAfterDrag(leftIndex: index, deltaX: deltaX)
                            }
                        }
                    }
                }

                if !layout.hiddenPanes.isEmpty {
                    parkedPanesPill(hiddenPanes: layout.hiddenPanes)
                        .padding(10)
                }
            }
        }
    }

    private func focusClickedPane(_ paneID: UUID) {
        guard !session.isQuickOpenPresented, !session.isWorkspaceSwitcherPresented,
              !session.isTabSwitcherPresented else { return }
        session.focusPane(paneID)
    }

    private func parkedPanesPill(hiddenPanes: [SplitPaneState]) -> some View {
        Menu {
            ForEach(hiddenPanes) { hidden in
                let title = hidden.tabID.flatMap { id in session.tabs.first(where: { $0.id == id })?.title } ?? "Pane"
                Button("Focus “\(title)”") {
                    session.focusPane(hidden.id)
                }
            }
        } label: {
            Label("\(hiddenPanes.count) parked (min \(Int(session.minimumPaneWidth)) pt)", systemImage: "rectangle.stack")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Widen the window or hide a sidebar to show parked split panes")
    }

    @ViewBuilder
    private func paneContentView(for pane: SplitPaneState) -> some View {
        if let tabID = pane.tabID,
           let tabIndex = session.tabs.firstIndex(where: { $0.id == tabID }) {
            let tab = session.tabs[tabIndex]
            let isFocusedPane = session.uiState.focusedPaneID == pane.id

            VStack(spacing: 0) {
                if isFocusedPane && session.isFindPresented && [.pdf, .markdown, .image].contains(tab.kind) {
                    documentFindBar.padding(8)
                }
                let marks = session.pdfRedactions[tab.id] ?? []
                if tab.kind == .pdf, !marks.isEmpty || (isFocusedPane && session.pdfInteractionMode == .redact) {
                    HStack {
                        if marks.isEmpty {
                            Label("Drag over the content to redact", systemImage: "selection.pin.in.out")
                        } else {
                            Text("Marked areas: \(marks.count)")
                            Button("Undo Mark") { session.removeLastPDFRedaction(for: tab.id) }
                            Button("Clear Marks") { session.clearPDFRedactions(for: tab.id) }
                        }
                        Spacer()
                        Button("Export Redacted Copy…") { session.exportRedactedPDF(for: tab.id) }
                            .disabled(marks.isEmpty || session.isExportingRedactedCopy)
                    }
                    .font(.callout)
                    .padding(10)
                    Divider()
                }
                if let error = session.documentSaveErrors[tab.id] {
                    HStack {
                        Label(error, systemImage: "exclamationmark.triangle")
                        Spacer()
                        if session.documentConflicts.contains(tab.id) {
                            Button("Reload") { session.reloadDocument(tab.id) }
                            Button("Overwrite") { _ = session.forceSaveDocument(tab.id) }
                        }
                        Button("Recover to New File…") { session.saveDocumentAs(tabID: tab.id) }
                    }
                    .font(.callout)
                    .padding(10)
                    Divider()
                }
                if let error = session.documentLoadErrors[tab.id] {
                    ContentUnavailableView {
                        Label("Could Not Open \(tab.title)", systemImage: "exclamationmark.document")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { session.reloadDocument(tab.id) }
                    }
                } else {
                    documentPane(tab, index: tabIndex, pane: pane, isFocusedPane: isFocusedPane)
                }
            }
        } else {
            emptyWelcomeCanvas
        }
    }

    @ViewBuilder
    private func documentPane(_ tab: TabState, index tabIndex: Int, pane: SplitPaneState, isFocusedPane: Bool) -> some View {
        switch tab.kind {
        case .pdf:
            let revision = session.pdfRevisions[tab.id, default: 0]
            if let document = session.pdfDocuments[tab.id], document.isLocked {
                LockedPDFView(document: document) { session.pdfRevisions[tab.id, default: 0] += 1 }
            } else {
                pdfPane(tab, pane: pane, isFocusedPane: isFocusedPane, revision: revision)
                    .task(id: "\(tab.filePath):\(session.pdfOCRRevisions[tab.id, default: 0])") { await session.recognizePDFText(for: tab) }
            }

        case .markdown:
            let markdownBinding = Binding<String>(
                get: { session.markdownTexts[tab.id] ?? "" },
                set: { session.updateMarkdownText($0, for: tab.id) }
            )
            let isInsideWS = session.isTabInsideWorkspace(tab)
            let settings = coordinator.appSettings
            MarkdownWorkspaceView(
                text: markdownBinding,
                title: tab.title,
                baseDirectoryURL: tab.fileURL.deletingLastPathComponent(),
                workspaceRootURL: isInsideWS ? session.workspace.rootURL : nil,
                workspaceFileNames: session.workspaceFileNames,
                viewMode: Binding(
                    get: { session.markdownViewMode(for: tab.id) },
                    set: { session.setMarkdownViewMode($0, for: tab.id) }
                ),
                controller: session.markdownController(for: tab.id),
                armedFormat: isFocusedPane ? $session.armedMarkdownFormat : .constant(nil),
                isInsideWorkspace: isInsideWS,
                livePreviewImages: settings.livePreviewImagesInEditMode,
                loadRemoteImages: settings.loadRemoteMarkdownImages,
                assetRevision: session.markdownAssetRevision + (session.activeLinkIndex?.indexRevision ?? 0),
                resolveImageURL: session.makeMarkdownImageResolver(for: tab.id),
                resolveLinkMeta: session.makeMarkdownLinkMetaResolver(for: tab.id),
                onWikiLink: { session.openWikiLink($0, from: tab) },
                onLinkClick: { session.openMarkdownLink($0, from: tab) },
                onImageAction: { session.handleInlineImageContextAction($0, for: tab.id) },
                onImageDrop: { urls, data in
                    session.insertMarkdownAttachments(urls: urls, imageData: data, into: tab.id)
                },
                onAsyncImageInsert: { urls, data, range, textView in
                    session.handleAsyncMarkdownImageInsert(urls: urls, imageData: data, insertionRange: range, in: textView, for: tab.id)
                },
                onRenderedImageDrop: { urls, data in
                    session.handleRenderedMarkdownImageDrop(urls: urls, imageData: data, for: tab.id)
                },
                onBlockedImageDropOrPaste: {
                    session.presentIndependentFileNotice(for: tab.fileURL)
                },
                onDocumentClick: { focusClickedPane(pane.id) }
            )
            .onChange(of: isFocusedPane ? session.markdownFindMatches(in: markdownBinding.wrappedValue) : [], initial: true) { _, matches in
                guard isFocusedPane else { return }
                session.findMatchCount = matches.count
                showMarkdownFindMatch(matches, in: tab.id)
            }
            .onChange(of: session.findMatchIndex) { _, _ in
                if isFocusedPane {
                    showMarkdownFindMatch(session.markdownFindMatches(in: markdownBinding.wrappedValue), in: tab.id)
                }
            }
            .id(tab.id)

        case .image:
            let zoomBinding = Binding<Double>(
                get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0 },
                set: { newZoom in
                    if session.tabs.indices.contains(tabIndex) {
                        session.tabs[tabIndex].zoomScale = newZoom
                    }
                }
            )
            let zoomModeBinding = Binding<TabZoomMode>(
                get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomMode : .fitPage },
                set: { newMode in
                    session.updateTabZoomMode(newMode, for: tab.id)
                }
            )
            let rotationBinding = Binding<Double>(
                get: { session.imageRotations[tab.id, default: 0] },
                set: { session.imageRotations[tab.id] = $0 }
            )
            ImageViewerView(
                url: tab.fileURL,
                zoomScale: zoomBinding,
                zoomMode: zoomModeBinding,
                rotationDegrees: rotationBinding,
                searchQuery: isFocusedPane && session.isFindPresented ? session.findQuery : "",
                searchOptions: session.findOptions,
                selectedMatch: session.findMatchIndex,
                onSearchMatchCount: { count in
                    if isFocusedPane { session.findMatchCount = count }
                }
            )

        case .epub:
            if let epub = session.epubDocuments[tab.id] {
                let chapterBinding = Binding<Int>(
                    get: { session.epubChapterIndices[tab.id, default: 0] },
                    set: { session.setEPUBChapter($0, for: tab.id) }
                )
                EPUBReaderView(
                    document: epub, chapterIndex: chapterBinding, isFocused: isFocusedPane,
                    onDocumentClick: { focusClickedPane(pane.id) },
                    revealRequest: session.epubSearchReveals[tab.id]
                )
            } else {
                ProgressView("Opening EPUB…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onAppear { session.loadDocumentIfNeeded(for: tab.id) }
            }

        case .graph:
            WorkspaceGraphView(session: session)

        case .unsupported:
            ContentUnavailableView("Unsupported File", systemImage: "doc", description: Text(tab.title))
        }
    }

    private func pdfPane(
        _ tab: TabState, pane: SplitPaneState, isFocusedPane: Bool, revision: Int
    ) -> some View {
        let pageBinding = Binding<Int>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.pdfPageIndex ?? 0 },
            set: { newPage in
                let currentZoom = session.tabs.first(where: { $0.id == tab.id })?.zoomScale ?? 1.0
                session.updateTabPDFPosition(tabID: tab.id, pageIndex: newPage, zoomScale: currentZoom)
            }
        )
        let zoomBinding = Binding<Double>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.zoomScale ?? 1.0 },
            set: { newZoom in
                let currentPage = session.tabs.first(where: { $0.id == tab.id })?.pdfPageIndex ?? 0
                session.updateTabPDFPosition(tabID: tab.id, pageIndex: currentPage, zoomScale: newZoom)
            }
        )
        let zoomModeBinding = Binding<TabZoomMode>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.zoomMode ?? .fitWidth },
            set: { newMode in
                session.updateTabZoomMode(newMode, for: tab.id)
            }
        )

        return HStack(spacing: 0) {
            if isFocusedPane && session.isPDFThumbnailsVisible,
               let doc = session.pdfDocuments[tab.id] {
                pdfThumbnailRail(doc: doc, currentPage: pageBinding)
                Divider().opacity(0.45)
            }

            ZStack(alignment: .bottomLeading) {
                PDFCanvasView(
                    document: session.pdfDocuments[tab.id],
                    currentPageIndex: pageBinding,
                    zoomScale: zoomBinding,
                    zoomMode: zoomModeBinding,
                    displayMode: session.pdfDisplayMode(for: tab),
                    interactionMode: isFocusedPane && session.pdfDocuments[tab.id]?.isEncrypted == false
                        ? session.pdfInteractionMode : .browse,
                    inkColor: session.pdfHighlightColor.solidNSColor,
                    cursorColor: isFocusedPane ? session.activeAnnotationCursorColor : .clear,
                    brushSize: session.pdfBrushSize,
                    canvasBackgroundColor: AppSurfaceColors.contentIslandBackground,
                    searchQuery: isFocusedPane && session.isFindPresented ? session.findQuery : "",
                    searchOptions: session.findOptions,
                    recognizedPages: session.pdfRecognizedPages[tab.id] ?? [:],
                    activeSearchMatchIndex: isFocusedPane ? session.findMatchIndex : 0,
                    documentRevision: revision,
                    annotationRevision: session.pdfAnnotationRevisions[tab.id, default: 0],
                    zoomRevision: session.pdfZoomRevisions[tab.id, default: 0],
                    fitRevision: session.pdfFitRevisions[tab.id, default: 0],
                    fitWidthRevision: session.pdfFitWidthRevisions[tab.id, default: 0],
                    fitHeightRevision: session.pdfFitHeightRevisions[tab.id, default: 0],
                    openZoom: session.newPDFTabIDs.contains(tab.id)
                        ? (coordinator.appSettings.portraitPDFOpenZoom, coordinator.appSettings.landscapePDFOpenZoom) : nil,
                    onOpenZoomApplied: { session.finishPDFOpenZoom(for: tab.id) },
                    onFitPage: { zoom in
                        session.focusPane(pane.id)
                        if zoom == .fitWidth { session.zoomToFitWidth() }
                        else { session.zoomToFitHeight() }
                    },
                    activeFreeTextAnnotation: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.annotation : nil,
                    activeFreeTextPageIndex: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.pageIndex : nil,
                    activeFreeTextText: session.activeFreeTextSession?.tabID == tab.id ? (session.activeFreeTextSession?.text ?? "") : "",
                    activeFreeTextStyle: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.style : nil,
                    pendingPlacementImage: isFocusedPane
                        ? (session.pendingImageForPlacement ?? session.pendingSignatureForPlacement.flatMap { NSImage(data: $0.pngData) })
                        : nil,
                    onSelectionChanged: { selection in
                        if session.uiState.focusedPaneID == pane.id {
                            session.activePDFSelection = selection
                        }
                    },
                    onMarkupSelectionCompleted: { selection, subtype in
                        session.focusPane(pane.id)
                        session.applyArmedPDFMarkup(selection, subtype: subtype)
                    },
                    onInkStrokeCompleted: { points, pageIndex in
                        session.focusPane(pane.id)
                        session.addInkStroke(points, onPageAt: pageIndex)
                    },
                    onShapeCompleted: { shape, start, end, pageIndex in
                        session.focusPane(pane.id)
                        session.addPDFShape(shape, from: start, to: end, onPageAt: pageIndex)
                    },
                    onEraseInk: { point, pageIndex in
                        session.focusPane(pane.id)
                        session.erasePDFAnnotation(at: point, onPageAt: pageIndex)
                    },
                    redactions: session.pdfRedactions[tab.id] ?? [],
                    onMarkRedaction: { mark in
                        session.focusPane(pane.id)
                        session.markPDFRedaction(mark)
                    },
                    onStickyNoteRequested: { point, pageIndex, text in
                        session.focusPane(pane.id)
                        session.addStickyNote(text: text, at: point, onPageAt: pageIndex)
                    },
                    onStickyNoteEdited: { annotation, text in
                        session.focusPane(pane.id)
                        session.editStickyNote(annotation, text: text)
                    },
                    onFreeTextRequested: { point, pageIndex in
                        session.focusPane(pane.id)
                        session.startFreeTextBox(at: point, onPageAt: pageIndex)
                    },
                    onFreeTextAnnotationTapped: { annotation, pageIndex in
                        session.focusPane(pane.id)
                        session.editExistingFreeText(annotation, onPageAt: pageIndex)
                    },
                    onFreeTextTextChanged: { newText in
                        session.updateActiveFreeText(text: newText)
                    },
                    onFreeTextEditingEnded: {
                        session.finishFreeTextEditing()
                    },
                    onSignaturePlacementRequested: { point, pageIndex in
                        session.focusPane(pane.id)
                        if let sig = session.pendingSignatureForPlacement {
                            session.placeSignature(sig, at: point, onPageAt: pageIndex)
                        }
                    },
                    onImagePlacementRequested: { point, pageIndex in
                        session.focusPane(pane.id)
                        session.placePendingImage(at: point, onPageAt: pageIndex)
                    },
                    onImageDropped: { image, pageIndex, rect in
                        session.focusPane(pane.id)
                        session.embedImage(image, onPageAt: pageIndex, rect: rect)
                    },
                    onSearchMatchCountChanged: { count in
                        if isFocusedPane {
                            session.findMatchCount = count
                        }
                    },
                    onEscapePressed: {
                        session.disarmAllTools()
                    },
                    onFitMetricsChanged: { metrics in
                        session.updatePDFFitMetrics(metrics, for: tab.id)
                    },
                    textBoxContextMenuItems: {
                        makeTextBoxContextMenuItems()
                    },
                    onTextBoxResized: { annotation, oldBounds, wasManual, manually in
                        session.resizePDFTextBox(annotation, oldBounds: oldBounds, wasManual: wasManual, manually: manually, tabID: tab.id)
                    },
                    onAnnotationMoved: { annotation, sourcePageIndex, originalBounds, targetPageIndex, finalBounds in
                        session.focusPane(pane.id)
                        session.movePDFAnnotation(
                            annotation,
                            fromPageIndex: sourcePageIndex,
                            originalBounds: originalBounds,
                            toPageIndex: targetPageIndex,
                            finalBounds: finalBounds,
                            tabID: tab.id
                        )
                    },
                    isFocused: isFocusedPane && !isFindFieldFocused && !session.isQuickOpenPresented
                        && !session.isWorkspaceSwitcherPresented && !session.isTabSwitcherPresented
                        && !session.isWorkspaceAutoOpenActive,
                    onDocumentClick: { focusClickedPane(pane.id) }
                )

                if let doc = session.pdfDocuments[tab.id] {
                    pdfPagePill(
                        currentPage: pageBinding.wrappedValue,
                        totalPages: doc.pageCount,
                        zoomScale: zoomBinding.wrappedValue
                    )
                    .padding(14)
                }
            }
        }
    }

    private func pdfThumbnailRail(doc: PDFDocument, currentPage: Binding<Int>) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(0..<doc.pageCount, id: \.self) { index in
                    let isSelected = currentPage.wrappedValue == index
                    let thumb = coordinator.pdfEngine.thumbnail(for: doc, pageIndex: index, size: CGSize(width: 96, height: 126))
                    Button {
                        currentPage.wrappedValue = index
                    } label: {
                        VStack(spacing: 4) {
                            if let thumb {
                                Image(nsImage: thumb)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 82)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(
                                                isSelected ? session.workspace.color.swiftUIColor : Color.primary.opacity(0.12),
                                                lineWidth: isSelected ? 2 : 1
                                            )
                                    )
                            }
                            Text("\(index + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        }
                        .padding(4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .frame(width: 112)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func makeTextBoxContextMenuItems() -> [NSMenuItem] {
        let preferences = TextBoxPreferences.load()
        let defaults = TextBoxMenuAction.item("Text Box Defaults…") {
            coordinator.textBoxSettingsRequest = UUID()
            openSettings()
        }
        let presets = NSMenuItem(title: "Text Box Presets", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.addItem(TextBoxMenuAction.item("Use Default") { session.armTextBoxPreset(nil) })
        for preset in preferences.presets {
            menu.addItem(TextBoxMenuAction.item(preset.name) { session.armTextBoxPreset(preset.style) })
        }
        presets.submenu = menu
        return [defaults, presets]
    }

    private func showMarkdownFindMatch(_ matches: [NSRange], in tabID: UUID) {
        guard !matches.isEmpty else { return }
        let index = min(session.findMatchIndex, matches.count - 1)
        session.markdownController(for: tabID).revealTextMatch(matches[index])
    }

    private var documentFindBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Find in Document…", text: $session.findQuery)
                .focused($isFindFieldFocused)
                .onChange(of: session.findFocusRequest, initial: true) { _, _ in
                    isFindFieldFocused = true
                }
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(width: 180)
                .onSubmit {
                    session.findNext()
                }
            FindOptionsControls(options: $session.findOptions)
            if session.findExpressionInvalid {
                Image(systemName: "exclamationmark.triangle").help("Invalid regular expression")
            } else if !session.findQuery.isEmpty {
                Text(
                    session.findMatchCount == 0
                        ? "0 matches"
                        : "\(session.findMatchIndex + 1) / \(session.findMatchCount)"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Button {
                session.findPrevious()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(session.findMatchCount == 0)

            Button {
                session.findNext()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(session.findMatchCount == 0)

            Button {
                session.isFindPresented = false
                if let view = session.activeMarkdownController?.textView {
                    view.window?.makeFirstResponder(view)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }

    private func pdfPagePill(currentPage: Int, totalPages: Int, zoomScale: Double) -> some View {
        HStack(spacing: 8) {
            Button {
                session.stepPDFPage(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage <= 0)

            Text("Page \(currentPage + 1) of \(max(1, totalPages))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                session.stepPDFPage(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage + 1 >= totalPages)

            Text("• \(Int((zoomScale * 100).rounded()))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

            if session.pdfInteractionMode != .browse {
                Circle()
                    .fill(Color(nsColor: session.activeAnnotationCursorColor))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 0.75))
                Text("• \(session.pdfInteractionMode.displayLabel)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Text("• Esc exit • ⌥↑/↓ color")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: Capsule())
    }

    private var emptyWelcomeCanvas: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(session.workspace.color.swiftUIColor)

            VStack(spacing: 5) {
                Text("Preview++")
                    .font(.title2.weight(.semibold))
                Text("Independent PDF reading, editing, and Markdown notes. Workspaces are optional.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Open File…", systemImage: "doc") {
                    session.openFilePanel()
                }
                .buttonStyle(.borderedProminent)

                Button("New (.md / .pdf)", systemImage: "square.and.pencil") {
                    session.presentNewDocumentPopup()
                }
                .buttonStyle(.bordered)

                Button("Open Workspace…", systemImage: "folder") {
                    session.openFolderPanel()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                shortcutHint("⌘N", label: "New Window") {
                    let id = coordinator.createEmptyWindowID()
                    coordinator.presentWindow(for: id)
                }
                shortcutHint("⌘O", label: "Open File") {
                    session.openFilePanel()
                }
                shortcutHint("⌘⇧O", label: "Open Workspace") {
                    session.openFolderPanel()
                }
                shortcutHint("⌘B", label: "Sidebar") {
                    session.toggleLeftSidebar()
                }
                shortcutHint("⌘⌥B", label: "Tools") {
                    session.toggleRightInspector()
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
    }

    private var workspaceCountdownOverlay: some View {
        let choosingFileWorkspace = session.workspaceOpenCandidates != nil
        let defaultWS = choosingFileWorkspace ? nil : coordinator.previousUsedWorkspace
        let defaultName = defaultWS?.name ?? "Previous Workspace"
        let defaultColor = defaultWS?.color.swiftUIColor ?? Color.accentColor

        return ZStack {
            Rectangle()
                .fill(.ultraThinMaterial.opacity(0.32))
                .overlay(Color.black.opacity(0.20))
                .ignoresSafeArea()
                .onTapGesture {
                    session.stayIndependentWindow()
                }

            TimelineView(.animation) { timeline in
                let duration = max(0.1, session.workspaceAutoOpenDuration)
                let startedAt = session.workspaceAutoOpenStartedAt ?? timeline.date
                let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                let remaining = max(0, duration - elapsed)
                let progress = max(0, min(1, remaining / duration))
                let displaySec = max(1, Int(ceil(remaining)))

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.12), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(defaultColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(displaySec)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(choosingFileWorkspace ? "Open in a Workspace" : "Opening “\(defaultName)” in \(displaySec)s")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                            Text(choosingFileWorkspace ? "Opening independently in \(displaySec)s unless you pick a workspace" : "Pick a workspace below, press 1–9, or stay independent (Esc)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Button("Stay Independent") {
                            session.stayIndependentWindow()
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(defaultColor)
                                .frame(width: max(0, barGeo.size.width * progress))
                        }
                    }
                    .frame(height: 3.5)

                    countdownSelectionList(defaultID: defaultWS?.id)
                }
                .padding(18)
                .frame(maxWidth: 460)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 28, y: 12)
            }
        }
    }

    @ViewBuilder
    private func countdownSelectionList(defaultID: UUID?) -> some View {
        let ordered = session.workspaceOpenCandidates ?? coordinator.workspaces
        let independentGroups = session.workspaceOpenCandidates == nil ? Array(coordinator.independentGroups.prefix(4)) : []
        let listHeight = min(
            385,
            CGFloat(max(1, ordered.count) * 39 + independentGroups.count * 36 + (independentGroups.isEmpty ? 0 : 23))
        )

        ScrollView {
            VStack(spacing: 5) {
                ForEach(ordered) { ws in
                    countdownWorkspaceRow(ws, isDefault: ws.id == defaultID)
                }

                if !independentGroups.isEmpty {
                    HStack {
                        Text("INDEPENDENT GROUPS")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.top, 6)
                    .padding(.horizontal, 2)

                    ForEach(independentGroups) { group in
                        countdownGroupRow(group)
                    }
                }
            }
        }
        .frame(height: listHeight)
    }

    private func countdownWorkspaceRow(_ ws: Workspace, isDefault: Bool) -> some View {
        Button {
            session.chooseStartupWorkspace(ws)
        } label: {
            HStack(spacing: 8) {
                if let number = ws.number {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                Circle()
                    .fill(ws.color.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text(ws.name)
                    .font(.system(size: 12.5, weight: isDefault ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let folderName = ws.rootURL?.lastPathComponent {
                    Text(folderName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if isDefault {
                    Text("Last used")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isDefault ? Color.primary.opacity(0.08) : Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countdownGroupRow(_ group: WorkspaceGroup) -> some View {
        Button {
            session.chooseStartupGroup(group)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "t.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(group.color.swiftUIColor)
                    .frame(width: 16)
                Text(group.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(group.filePaths.count) \(group.filePaths.count == 1 ? "file" : "files")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shortcutHint(_ keys: String, label: String, action: @escaping () -> Void) -> some View {
        WelcomeShortcutButton(keys: keys, label: label, action: action)
    }

}

struct SplitPaneResizeDivider: View {
    var onDragDelta: (CGFloat) -> Void

    @State private var isActive = false
    @State private var lastTranslationX: CGFloat = 0

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isActive ? Color.accentColor.opacity(0.60) : Color.primary.opacity(0.08))
                .frame(width: isActive ? 2 : 1)
                .allowsHitTesting(false)
            ResizeCursorDragHandle(
                onActiveChanged: { isActive = $0 },
                onDrag: { totalDelta in
                    let step = totalDelta - lastTranslationX
                    lastTranslationX = totalDelta
                    onDragDelta(step)
                },
                onEnded: {
                    lastTranslationX = 0
                }
            )
            .frame(width: 6)
            .frame(maxHeight: .infinity)
        }
        .frame(width: 5)
        .frame(maxHeight: .infinity)
        .zIndex(50)
    }
}

struct PaneResizeDivider: View {
    var width: CGFloat = AppGlassLayout.islandGap
    let isLeading: Bool
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void

    @State private var isActive = false

    var body: some View {
        ZStack {
            if isActive {
                Capsule()
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 2.5, height: 36)
                    .allowsHitTesting(false)
            }
            ResizeCursorDragHandle(
                onActiveChanged: { isActive = $0 },
                onDrag: onDrag,
                onEnded: onEnded
            )
            .frame(width: width)
            .frame(maxHeight: .infinity)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .zIndex(50)
    }
}

/// Native AppKit drag handle that registers real cursor rects on hover and disables
/// competing window cursor rects while dragging so `NSCursor.resizeLeftRight` stays locked.
private struct ResizeCursorDragHandle: NSViewRepresentable {
    var onActiveChanged: (Bool) -> Void
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void

    func makeNSView(context: Context) -> ResizeDragNSView {
        let view = ResizeDragNSView()
        view.onActiveChanged = onActiveChanged
        view.onDrag = onDrag
        view.onEnded = onEnded
        return view
    }

    func updateNSView(_ nsView: ResizeDragNSView, context: Context) {
        nsView.onActiveChanged = onActiveChanged
        nsView.onDrag = onDrag
        nsView.onEnded = onEnded
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    final class ResizeDragNSView: NSView {
        var onActiveChanged: ((Bool) -> Void)?
        var onDrag: ((CGFloat) -> Void)?
        var onEnded: (() -> Void)?
        private var trackingArea: NSTrackingArea?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.invalidateCursorRects(for: self)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
            onActiveChanged?(true)
        }

        override func mouseMoved(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseExited(with event: NSEvent) {
            onActiveChanged?(false)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let startX = NSEvent.mouseLocation.x
            onActiveChanged?(true)
            window.disableCursorRects()
            NSCursor.resizeLeftRight.push()
            NSCursor.resizeLeftRight.set()

            while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                NSCursor.resizeLeftRight.set()
                let delta = NSEvent.mouseLocation.x - startX
                if nextEvent.type == .leftMouseDragged {
                    onDrag?(delta)
                } else if nextEvent.type == .leftMouseUp {
                    onDrag?(delta)
                    break
                }
            }

            NSCursor.pop()
            window.enableCursorRects()
            window.resetCursorRects()
            onActiveChanged?(false)
            onEnded?()
        }
    }
}

struct ActiveWorkspaceSessionKey: FocusedValueKey {
    typealias Value = WorkspaceSessionController
}

private struct WelcomeShortcutButton: View {
    let keys: String
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                KeycapShortcutView(shortcut: keys, isActive: isHovered)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(isHovered ? .primary : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

extension FocusedValues {
    var activeWorkspaceSession: WorkspaceSessionController? {
        get { self[ActiveWorkspaceSessionKey.self] }
        set { self[ActiveWorkspaceSessionKey.self] = newValue }
    }
}

private struct LockedPDFView: View {
    let document: PDFDocument
    let onUnlock: () -> Void
    @State private var password = ""
    @State private var rejected = false

    var body: some View {
        ContentUnavailableView {
            Label("Password Required", systemImage: "lock.doc")
        } description: {
            Text(rejected ? "Incorrect password. Try again." : "Enter the document password to view this PDF.")
        } actions: {
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 250)
                .onSubmit(unlock)
            Button("Unlock", action: unlock)
        }
    }

    private func unlock() {
        if document.unlock(withPassword: password) {
            password = ""
            onUnlock()
        } else {
            rejected = true
        }
    }
}

private struct SidePanelSurface<PanelShape: Shape>: ViewModifier {
    let shape: PanelShape

    private var border: some View {
        shape.stroke(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
            .allowsHitTesting(false)
    }

    func body(content: Content) -> some View {
        content
            .overlay { border }
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
    }
}

@MainActor
enum WorkspaceSwitcherLayout {
    static func panelOffset(
        pillFrame: CGRect,
        isFullScreen: Bool,
        fullScreenTopInset: CGFloat
    ) -> CGPoint {
        let xOffset = max(12, pillFrame.width > 0 ? pillFrame.minX : 82)
        let toolbarBottom = TopTabBarView.barHeight + (isFullScreen ? max(24, fullScreenTopInset) : 0)
        let yOffset = max(0, pillFrame.height > 0 ? pillFrame.maxY + 1 : toolbarBottom - 3)
        return CGPoint(x: xOffset, y: yOffset)
    }
}
