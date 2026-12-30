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
    @Environment(AppCoordinator.self) var coordinator
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("markdown.breadcrumb") var showMarkdownBreadcrumb = true
    @AppStorage(PDFPageAppearance.defaultsKey) var pdfPageAppearance = PDFPageAppearance.defaultAppearance
    var documentAppearances = DocumentAppearanceChoices()
    @Bindable var session: WorkspaceSessionController

    @State var showNewWorkspaceSheet = false
    @FocusState var isFindFieldFocused: Bool
    @FocusState var isReplaceFieldFocused: Bool
    @State var dropTargetFrames = DropTargetFramesBox()
    /// The panes as they were when the divider between them was grabbed.
    @State var splitDragStart: [ResolvedSplitPane]?
    @State private var showDelayedIndexingBanner = false

    private var isShowingCountdownOverlay: Bool {
        session.isWorkspaceAutoOpenActive
            && session.tabs.isEmpty
            && (!coordinator.workspaces.isEmpty || !coordinator.independentGroups.isEmpty)
            && !session.isEntryPanelOpen
            && session.shortcutGuideEntries == nil
    }

    /// The bottom of the bar that slides over the document when nothing is docked.
    var topBarBottom: CGFloat {
        session.isFullScreen
            ? session.fullScreenTopInset + TopTabBarView.barHeight
            : AppGlassLayout.windowPadding + TopTabBarView.barHeight + AppGlassLayout.toolbarInset
    }

    var body: some View {
        let islandShape = AppGlassLayout.workspaceIslandShape
        let edgePad = AppGlassLayout.windowPadding
        let sideHoverTopInset = session.hidesChrome ? topBarBottom : 0

        ZStack(alignment: .top) {
            Color(nsColor: AppSurfaceColors.windowCanvasBackground)
                .ignoresSafeArea()

            WorkspaceIslandsStage(
                session: session,
                islandShape: islandShape,
                edgePad: edgePad,
                sideHoverTopInset: sideHoverTopInset,
                dropTargetFrames: dropTargetFrames,
                leftIslandBuilder: { width in leftIsland(width: width, shape: islandShape) },
                contentSurfaceBuilder: { contentSurface(shape: islandShape) },
                requestSlideInSheet: { session.isSlideInSheetPresented = true },
                requestSignaturePad: { session.isSignaturePadPresented = true },
                fullScreenNavigationBuilder: { height in
                    FullScreenNavigationView(session: session, availableHeight: height, toolbarBottom: topBarBottom) {
                        showNewWorkspaceSheet = true
                    }
                },
                focusBarBuilder: {
                    FocusBarView(session: session, barBottom: topBarBottom, navigationBar: contentNavigationBar) {
                        showNewWorkspaceSheet = true
                    }
                }
            )
        }
        .blur(radius: isShowingCountdownOverlay ? 4.5 : 0)
        // Install the final pane geometry once. Don't animate a window-sized blur
        // or resize PDFKit/WebKit on every frame of the outgoing chooser.
        .transaction(value: session.uiState.workspaceID) { transaction in
            transaction.animation = nil
        }
        .modifier(WorkspaceEntrance(contextID: session.uiState.workspaceID))
        .allowsHitTesting(!isShowingCountdownOverlay)
        .onDrop(
            of: [.fileURL],
            delegate: WorkspaceWindowFileDropDelegate(
                session: session,
                dropTargetFrames: dropTargetFrames
            )
        )
        .environment(\.chromeTint, session.headerColor.swiftUIColor)
        .showsHoverLabels()
        .coordinateSpace(name: "previewTitleBar")
        .coordinateSpace(name: "workspaceWindow")
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let index = session.activeLinkIndex,
                   index.isIndexing,
                   (index.didClearCacheRebuild || showDelayedIndexingBanner) {
                    HStack(spacing: 8) {
                        if index.totalFileCount > 0 {
                            ProgressView(value: index.indexingProgress)
                                .progressViewStyle(.linear)
                                .frame(width: 96)
                            Text("\(index.didClearCacheRebuild ? "Reindexing cache" : "Reindexing workspace")… \(index.indexedFileCount)/\(index.totalFileCount)")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        } else {
                            ProgressView()
                                .controlSize(.small)
                            Text(index.didClearCacheRebuild ? "Reindexing cache…" : "Reindexing workspace…")
                                .font(.caption.weight(.medium))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
                    .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                RecordingBar(coordinator: session.coordinator)

                if let message = session.statusMessage {
                    Text(message)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
                        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            // Above the terminal, whose last line is the one being typed on.
            .padding(.bottom, session.isBottomTerminalVisible ? session.terminalPanel.shownHeight + 24 : 16)
            .task(id: session.activeLinkIndex?.isIndexing ?? false) {
                guard session.activeLinkIndex?.isIndexing == true else {
                    showDelayedIndexingBanner = false
                    return
                }
                do {
                    try await Task.sleep(for: .milliseconds(180))
                } catch {
                    return
                }
                if session.activeLinkIndex?.isIndexing == true {
                    showDelayedIndexingBanner = true
                }
            }
        }
        .overlay {
            if isShowingCountdownOverlay {
                workspaceCountdownOverlay
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
                    .zIndex(15)
            }
        }
        // Below the palettes, so a step that opens one is never covered by the card.
        .overlay(alignment: .bottom) {
            ZStack {
                if let step = session.tutorialStep {
                    TutorialCardView(session: session, step: step)
                        .padding(.bottom, 20)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.45, bounce: 0.2),
                       value: session.tutorialStep)
        }
        .overlay {
            if let entries = session.shortcutGuideEntries {
                SearchPaletteOverlay(onDismiss: { session.shortcutGuideEntries = nil }) {
                    ShortcutGuideView(
                        entries: entries,
                        onClose: { session.shortcutGuideEntries = nil },
                        accentColor: session.headerColor.swiftUIColor,
                        onUnavailable: { session.showStatus($0) }
                    )
                }
                .transition(.opacity)
                .zIndex(20)
            } else if session.isNewDocumentPanelPresented {
                SearchPaletteOverlay(width: NewDocumentPanel.width, onDismiss: { session.isNewDocumentPanelPresented = false }) {
                    NewDocumentPanel(session: session)
                }
                .transition(.opacity)
                .zIndex(20)
            } else if session.isWorkspaceContentSearchPresented {
                WorkspaceContentSearchView(session: session)
                    .transition(.opacity)
                    .zIndex(20)
            } else if session.isQuickOpenPresented {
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isShowingCountdownOverlay)
        .animation(.easeOut(duration: 0.12), value: session.isTabSwitcherPresented)
        .animation(.easeOut(duration: 0.14), value: session.isWorkspaceSwitcherPresented)
        .animation(.easeOut(duration: 0.14), value: session.isQuickOpenPresented)
        .animation(.easeOut(duration: 0.14), value: session.isNewDocumentPanelPresented)
        .animation(.easeOut(duration: 0.14), value: session.isWorkspaceContentSearchPresented)
        .animation(.easeOut(duration: 0.14), value: session.shortcutGuideEntries != nil)
        // Keep this inside the island animations below, so its completion waits for them.
        .transaction(value: [session.uiState.isLeftSidebarVisible, session.uiState.isRightInspectorVisible]) {
            holdPageFit(during: &$0)
        }
        .animation(.easeOut(duration: 0.16), value: session.uiState.isLeftSidebarVisible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: session.isFocusMode)
        .animation(.easeOut(duration: 0.18), value: session.isBottomTerminalVisible)
        .animation(.easeOut(duration: 0.16), value: session.uiState.isRightInspectorVisible)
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
                    let problem = coordinator.saveNewSignature(name: name, pngData: pngData)
                    session.isSignaturePadPresented = false
                    if let problem {
                        session.showStatus(problem, duration: 6)
                    } else {
                        session.showStatus("Saved signature “\(name)”")
                    }
                },
                onCancel: {
                    session.isSignaturePadPresented = false
                }
            )
        }
        .sheet(isPresented: $session.isNewGroupSheetPresented) {
            NewGroupSheet(session: session)
        }
        .sheet(isPresented: $session.isMarkdownPrintSheetPresented) {
            if let tab = session.activeTab, tab.kind == .markdown {
                let rawMarkdown = session.markdownTexts[tab.id]
                    ?? (try? String(contentsOf: tab.fileURL, encoding: .utf8))
                    ?? ""
                let isInsideWS = session.isTabInsideWorkspace(tab)
                MarkdownPrintSheetView(
                    markdown: rawMarkdown,
                    fileName: tab.fileURL.lastPathComponent,
                    baseDirectoryURL: tab.isUntitled ? nil : tab.fileURL.deletingLastPathComponent(),
                    workspaceRootURL: session.contentRoot(for: tab),
                    allowedImageRoots: session.allowedMarkdownImageRoots(for: tab.id),
                    isInsideWorkspace: isInsideWS,
                    loadRemoteImages: session.shouldLoadRemoteMarkdownContent(for: tab.id),
                    renderHTML: coordinator.appSettings.renderHTMLInMarkdown,
                    initialOptions: session.loadMarkdownPDFExportOptions(),
                    resolveImageURL: session.makeMarkdownImageResolver(for: tab.id),
                    resolveLinkMeta: session.makeMarkdownLinkMetaResolver(for: tab.id),
                    onOptionsChanged: { options in
                        session.saveMarkdownPDFExportOptions(options)
                    },
                    onClose: {
                        session.isMarkdownPrintSheetPresented = false
                    }
                )
            }
        }
        .sheet(item: $session.renamingTab) { tab in
            TabRenameSheet(originalURL: tab.fileURL) { newName in
                session.renameSidebarItem(at: tab.fileURL, to: newName)
            }
        }
        .alert(
            "Not available in Solo windows",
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
                titleBarOrigin: CGPoint(x: AppGlassLayout.windowPadding, y: AppGlassLayout.windowPadding),
                onBecomeKey: {
                    coordinator.markSessionFocused(session)
                    if let tab = session.activeTab { session.checkForExternalDocumentChange(tab.id) }
                },
                onFullScreenChanged: { isFS, topInset in
                    if session.fullScreenTopInset != topInset {
                        session.fullScreenTopInset = topInset
                    }
                    guard session.isFullScreen != isFS else { return }
                    session.uiState.isFullScreen = isFS
                    session.saveUIState()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        session.isFullScreen = isFS
                    }
                },
                shouldMaximizeOnDoubleClick: { point in
                    session.activeFreeTextSession == nil && session.canDragWindow(at: point)
                },
                onEscapePressed: {
                    if session.shortcutGuideEntries != nil {
                        session.shortcutGuideEntries = nil
                        return true
                    }
                    if session.isFindPresented && (isFindFieldFocused || isReplaceFieldFocused) {
                        session.closeFind()
                        return true
                    }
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
                    if session.isWorkspaceContentSearchPresented {
                        session.isWorkspaceContentSearchPresented = false
                        return true
                    }
                    if session.isEntryPanelOpen {
                        session.isQuickOpenPresented = false
                        session.isNewDocumentPanelPresented = false
                        return true
                    }
                    if session.isWorkspaceAutoOpenActive {
                        session.stayIndependentWindow()
                        return true
                    }
                    if session.croppingImageTabID != nil {
                        session.croppingImageTabID = nil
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
                    guard session.isWorkspaceAutoOpenActive, session.shortcutGuideEntries == nil else { return false }
                    if session.isWorkspaceAutoOpenBooksMode {
                        let books = coordinator.recentEPUBBooks
                        let index = number - 1
                        guard index >= 0, index < books.count else { return false }
                        session.chooseStartupBook(books[index])
                        return true
                    }
                    guard let ws = (session.workspaceOpenCandidates ?? coordinator.workspaces).first(where: { $0.number == number }) else {
                        return false
                    }
                    session.chooseStartupWorkspace(ws)
                    return true
                },
                onStartupBooksToggle: {
                    guard session.shortcutGuideEntries == nil else { return false }
                    return session.toggleStartupBooksMode()
                },
                onCtrlTabPressed: { backward in
                    // Leaving the tab would leave the half-filled panel over another document.
                    if session.isNewDocumentPanelPresented { return true }
                    // Tabs can be closed from the switcher until one is left.
                    if session.isTabSwitcherPresented {
                        session.stepTabSwitcher(backward: backward)
                        return true
                    }
                    if coordinator.cycleWindows(backward: backward, from: session) { return true }
                    guard session.tabs.count >= 2 else { return false }
                    session.stepTabSwitcher(backward: backward)
                    return true
                },
                onTabSwitcherKey: { session.handleTabSwitcherKey($0) },
                onVimKey: { session.handleVimKey($0, in: $1) },
                onCtrlShiftArrow: { direction in
                    guard let activeID = session.uiState.activeTabID else { return false }
                    return session.moveTabStep(activeID, direction: direction)
                },
                onNavigateHistory: { direction in
                    direction < 0 ? session.navigateBack() : session.navigateForward()
                },
                onPDFArrowPressed: { direction in
                    guard session.shortcutGuideEntries == nil, !session.isEntryPanelOpen, !session.isTabSwitcherPresented,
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
                onWindowFrameChanged: { window in
                    session.scheduleWindowGeometrySave(for: window)
                },
                onWindowWillClose: { window in
                    session.flushWindowGeometrySave(for: window)
                    session.flushPendingEPUBStateSaves()
                },
                onWindowClosed: {
                    coordinator.unregisterWindow(forSession: session)
                }
            )
        )
        .environment(\.titleBarRegionsBox, session.titleBarRegionsBox)
        .onExitCommand {
            if session.shortcutGuideEntries != nil {
                session.shortcutGuideEntries = nil
            } else if session.isWorkspaceSwitcherPresented {
                session.isWorkspaceSwitcherPresented = false
            } else if session.isEntryPanelOpen {
                session.isQuickOpenPresented = false
                session.isNewDocumentPanelPresented = false
            } else {
                session.disarmAllTools()
            }
        }
        .onChange(of: session.dockWindowTitle, initial: true) { _, _ in
            coordinator.updateWindowTitle(for: session)
        }
        .focusedSceneValue(\.activeWorkspaceSession, session)
    }
}

@MainActor
private struct WorkspaceEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let contextID: UUID

    func body(content: Content) -> some View {
        // Start fully visible on first launch. A context change animates the existing
        // surface without replacing its editor, focus, scroll position or undo stack.
        let motionDisabled = reduceMotion
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: contextID) { surface, progress in
            let remaining = motionDisabled ? 0 : 1 - progress
            surface
                .opacity(1 - 0.18 * Double(remaining))
                .offset(y: 4 * remaining)
        } keyframes: { _ in
            MoveKeyframe(CGFloat.zero)
            CubicKeyframe(CGFloat(1), duration: motionDisabled ? 0 : 0.18, endVelocity: 0)
        }
    }
}

@MainActor
private struct WorkspaceIslandsStage<
    LeftIsland: View,
    ContentSurface: View,
    FullScreenNav: View,
    FocusBar: View
>: View {
    @Bindable var session: WorkspaceSessionController
    let islandShape: RoundedRectangle
    let edgePad: CGFloat
    let sideHoverTopInset: CGFloat
    let dropTargetFrames: DropTargetFramesBox
    let leftIslandBuilder: (CGFloat) -> LeftIsland
    let contentSurfaceBuilder: () -> ContentSurface
    let requestSlideInSheet: () -> Void
    let requestSignaturePad: () -> Void
    let fullScreenNavigationBuilder: (CGFloat) -> FullScreenNav
    let focusBarBuilder: () -> FocusBar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leftSidebarWidth: CGFloat?
    @State private var rightInspectorWidth: CGFloat?
    @State private var dragStartLeftWidth: CGFloat?
    @State private var dragStartRightWidth: CGFloat?

    var body: some View {
        GeometryReader { windowGeo in
            let safeLeft = session.uiState.leftSidebarWidth > 0
                ? session.uiState.leftSidebarWidth
                : WorkspaceUIState.defaultLeftSidebarWidth
            let safeRight = session.uiState.rightInspectorWidth > 0
                ? session.uiState.rightInspectorWidth
                : WorkspaceUIState.defaultRightInspectorWidth
            let maxPaneWidth = max(220, floor(windowGeo.size.width / 3.0))
            let effectiveLeftWidth = min(max(180, leftSidebarWidth ?? CGFloat(safeLeft)), maxPaneWidth)
            let showsTerminalOnRight = session.rightIslandShowsTerminal
            let effectiveRightWidth = showsTerminalOnRight
                ? session.rightTerminalWidth(rightInspectorWidth ?? session.terminalPanel.width, in: windowGeo.size.width)
                : min(max(180, rightInspectorWidth ?? CGFloat(safeRight)), maxPaneWidth)

            GlassEffectContainer(spacing: AppGlassLayout.islandGap) {
                HStack(spacing: 0) {
                    if !session.hidesChrome && session.uiState.isLeftSidebarVisible {
                        HStack(spacing: 0) {
                            leftIslandBuilder(effectiveLeftWidth)

                            PaneResizeDivider(width: AppGlassLayout.islandGap, isLeading: true) { delta in
                                if dragStartLeftWidth == nil {
                                    dragStartLeftWidth = effectiveLeftWidth
                                }
                                let base = dragStartLeftWidth ?? effectiveLeftWidth
                                leftSidebarWidth = min(max(180, base + delta), maxPaneWidth)
                            } onEnded: {
                                if let leftSidebarWidth {
                                    session.uiState.leftSidebarWidth = Double(leftSidebarWidth)
                                    session.saveUIState()
                                }
                                self.leftSidebarWidth = nil
                                dragStartLeftWidth = nil
                            }
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    VStack(spacing: AppGlassLayout.islandGap) {
                        contentSurfaceBuilder()
                        if session.isBottomTerminalVisible {
                            TerminalPanelView(session: session, windowSize: windowGeo.size)
                                .padding(session.hidesChrome ? [.horizontal, .bottom] : [], edgePad)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .overlay(alignment: .bottom) {
                        TerminalDropHint(session: session, placement: .bottom, windowSize: windowGeo.size)
                            .padding(session.hidesChrome ? edgePad : 0)
                    }

                    if !session.hidesChrome && session.uiState.isRightInspectorVisible {
                        HStack(spacing: 0) {
                            PaneResizeDivider(width: AppGlassLayout.islandGap, isLeading: false) { delta in
                                if dragStartRightWidth == nil {
                                    dragStartRightWidth = effectiveRightWidth
                                }
                                let base = dragStartRightWidth ?? effectiveRightWidth
                                rightInspectorWidth = showsTerminalOnRight
                                    ? session.rightTerminalWidth(base - delta, in: windowGeo.size.width)
                                    : min(max(180, base - delta), maxPaneWidth)
                            } onEnded: {
                                if let rightInspectorWidth, showsTerminalOnRight {
                                    session.terminalPanel.width = rightInspectorWidth
                                    UserDefaults.standard.set(Double(rightInspectorWidth), forKey: TerminalPanelModel.widthKey)
                                } else if let rightInspectorWidth {
                                    session.uiState.rightInspectorWidth = Double(rightInspectorWidth)
                                    session.saveUIState()
                                }
                                self.rightInspectorWidth = nil
                                dragStartRightWidth = nil
                            }

                            rightIsland(.rightIsland, width: effectiveRightWidth, windowSize: windowGeo.size)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(session.hidesChrome ? 0 : edgePad)
            }
            .overlay(alignment: .leading) {
                if session.hidesChrome || !session.uiState.isLeftSidebarVisible {
                    HoverIsland(session: session, overlay: \.leftSidebarOverlay, edge: .leading, edgePad: edgePad) {
                        LeftSidebarView(session: session, dropTargetFrames: dropTargetFrames)
                            .padding(.top, session.hidesChrome ? 0 : AppGlassLayout.headerHeight)
                            .frame(width: effectiveLeftWidth)
                            .modifier(SidePanelSurface(shape: islandShape))
                            .modifier(LeftSidebarFileDropTarget(session: session, frames: dropTargetFrames))
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("workspaceWindow"))
                            } action: { frame in
                                dropTargetFrames.leftSidebarFrame = frame
                            }
                            .onDisappear { dropTargetFrames.leftSidebarFrame = .zero }
                    }
                    .padding(.top, sideHoverTopInset)
                }
            }
            .overlay(alignment: .trailing) {
                if session.hidesChrome || !session.uiState.isRightInspectorVisible {
                    HoverIsland(session: session, overlay: \.rightInspectorOverlay, edge: .trailing, edgePad: edgePad) {
                        rightIsland(.rightOverlay, width: effectiveRightWidth, windowSize: windowGeo.size)
                    }
                    .padding(.top, sideHoverTopInset)
                }
            }
            .overlay(alignment: .trailing) {
                TerminalDropHint(session: session, placement: .right, windowSize: windowGeo.size)
                    .padding(edgePad)
            }
            .overlay { TerminalDragChip(session: session) }
            .overlay(alignment: .top) {
                if session.isFullScreen {
                    fullScreenNavigationBuilder(windowGeo.size.height)
                } else if session.isFocusMode {
                    focusBarBuilder()
                }
            }
        }
        .onChange(of: session.uiState.workspaceID) { _, _ in
            // The persisted widths are the source of truth outside a live resize.
            leftSidebarWidth = nil
            rightInspectorWidth = nil
            dragStartLeftWidth = nil
            dragStartRightWidth = nil
        }
    }

    private func rightIsland(_ place: TerminalPlace, width: CGFloat, windowSize: CGSize) -> some View {
        RightIslandView(
            session: session,
            place: place,
            windowSize: windowSize,
            onRequestSlideInSheet: requestSlideInSheet,
            onRequestSignaturePad: requestSignaturePad
        )
        .frame(width: width)
        .modifier(SidePanelSurface(shape: islandShape))
    }
}

/// A hidden side island that slides in while the pointer is at the window's edge.
///
/// It reads the hover state itself, so showing it leaves the document and the other glass alone.
private struct HoverIsland<Panel: View>: View {
    let session: WorkspaceSessionController
    let overlay: ReferenceWritableKeyPath<WorkspaceSessionController, SideIslandOverlay>
    let edge: Edge
    let edgePad: CGFloat
    @ViewBuilder let panel: () -> Panel

    var body: some View {
        let isVisible = session[keyPath: overlay].isVisible
        HStack(spacing: 0) {
            if isVisible {
                panel()
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.vertical, edgePad)
                    .padding(edge == .leading ? .leading : .trailing, edgePad)
                    .transition(.move(edge: edge).combined(with: .opacity))
            } else {
                Color.clear
                    .frame(width: 14)
                    .contentShape(Rectangle())
            }
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { session[keyPath: overlay].setHovering($0) }
        .animation(.easeOut(duration: 0.16), value: isVisible)
    }
}

@MainActor
@Observable
final class DropTargetFramesBox {
    enum DirectoryTarget: Equatable {
        case workspace
        case folder(URL)
    }

    @ObservationIgnored var leftSidebarFrame: CGRect = .zero
    @ObservationIgnored var paneFrames: [UUID: CGRect] = [:]
    /// The area all panes share, in window coordinates.
    @ObservationIgnored var canvasFrame: CGRect = .zero
    /// The pills floating over the panes, in window coordinates.
    @ObservationIgnored var toolbarFrames: [String: CGRect] = [:]
    @ObservationIgnored let sidebarRegions = NSHashTable<SidebarDropRegionView>.weakObjects()
    @ObservationIgnored private var directoryDragSurfaces: Set<WorkspaceWindowFileDropDelegate.Surface> = []
    var highlightedDirectoryTarget: DirectoryTarget?

    func directoryTarget(at location: CGPoint, in window: NSWindow) -> DirectoryTarget? {
        let hits = sidebarRegions.allObjects.filter { $0.contains(location, in: window) }
        guard hits.contains(where: { $0.kind == .island }) else { return nil }
        let insideScrollView = hits.contains { $0.kind == .viewport }
        for view in hits {
            // Inside the scroll viewport the folder row owns the drop, even if the native root region overlaps it.
            if case .folder(let url, let inScrollView) = view.kind, insideScrollView == inScrollView {
                return .folder(url)
            }
        }
        return .workspace
    }

    func directoryTarget(atScreenPoint point: CGPoint) -> DirectoryTarget? {
        guard let window = sidebarRegions.allObjects.first(where: { $0.kind == .island && $0.window != nil })?.window else {
            return nil
        }
        return directoryTarget(at: window.convertPoint(fromScreen: point), in: window)
    }

    func enterDirectoryDrag(on surface: WorkspaceWindowFileDropDelegate.Surface, target: DirectoryTarget?) {
        directoryDragSurfaces.insert(surface)
        updateDirectoryDrag(on: surface, target: target)
    }

    func updateDirectoryDrag(on surface: WorkspaceWindowFileDropDelegate.Surface, target: DirectoryTarget?) {
        if directoryDragSurfaces.contains(surface), highlightedDirectoryTarget != target {
            highlightedDirectoryTarget = target
        }
    }

    func exitDirectoryDrag(on surface: WorkspaceWindowFileDropDelegate.Surface) {
        directoryDragSurfaces.remove(surface)
        if directoryDragSurfaces.isEmpty { endDirectoryDrag() }
    }

    func endDirectoryDrag() {
        directoryDragSurfaces.removeAll()
        highlightedDirectoryTarget = nil
    }
}

@MainActor
struct WorkspaceWindowFileDropDelegate: DropDelegate {
    enum Surface: Hashable { case window, sidebar }

    let session: WorkspaceSessionController
    let dropTargetFrames: DropTargetFramesBox
    var surface: Surface = .window

    static func targetPaneID(
        at location: CGPoint,
        paneFrames: [UUID: CGRect],
        session: WorkspaceSessionController
    ) -> UUID? {
        let panes = session.panes
        guard panes.count > 1 else { return nil }
        for pane in panes {
            guard let tabID = pane.tabID,
                  let frame = paneFrames[tabID],
                  frame.width > 0,
                  frame.height > 0,
                  frame.contains(location) else {
                continue
            }
            return tabID
        }
        return nil
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropTargetFrames.updateDirectoryDrag(on: surface, target: directoryTargetAtPointer)
        return DropProposal(operation: .copy)
    }

    func dropEntered(info: DropInfo) {
        dropTargetFrames.enterDirectoryDrag(on: surface, target: directoryTargetAtPointer)
    }

    func dropExited(info: DropInfo) {
        dropTargetFrames.exitDirectoryDrag(on: surface)
    }

    func performDrop(info: DropInfo) -> Bool {
        accept(info.itemProviders(for: [.fileURL]), at: info.location, directoryTarget: directoryTargetAtPointer)
    }

    private var directoryTargetAtPointer: DropTargetFramesBox.DirectoryTarget? {
        guard session.visibleSidebarSpace == .directory,
              let target = dropTargetFrames.directoryTarget(atScreenPoint: NSEvent.mouseLocation) else { return nil }
        return session.activeGroup == nil ? target : .workspace
    }

    func accept(_ providers: [NSItemProvider], at location: CGPoint,
                directoryTarget: DropTargetFramesBox.DirectoryTarget? = nil) -> Bool {
        defer { dropTargetFrames.endDirectoryDrag() }
        if let target = directoryTarget {
            switch target {
            case .workspace:
                return WorkspaceFileDrop.acceptInDirectory(providers, in: session)
            case .folder(let url):
                return WorkspaceFileDrop.acceptInDirectory(providers, in: session, folder: url)
            }
        }
        guard surface == .window else { return false }
        if dropTargetFrames.leftSidebarFrame.contains(location) {
            guard session.visibleSidebarSpace != .directory else { return false }
            return PDFPageDropSupport.acceptLeftSidebarDrop(providers: providers, session: session)
        }
        let targetPaneID = Self.targetPaneID(
            at: location,
            paneFrames: dropTargetFrames.paneFrames,
            session: session
        )
        return WorkspaceFileDrop.accept(
            providers,
            in: session,
            openInTab: targetPaneID == nil,
            targetPaneID: targetPaneID
        )
    }
}
