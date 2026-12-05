import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceWindowView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var showNewWorkspaceSheet = false
    @State private var isHoveringFullScreenTop = false
    @State private var isHoveringLeftBuffer = false
    @State private var isHoveringRightBuffer = false
    @State private var leftSidebarWidth: CGFloat = 244
    @State private var rightInspectorWidth: CGFloat = 252
    @State private var dragStartLeftWidth: CGFloat?
    @State private var dragStartRightWidth: CGFloat?
    @State private var pendingNotePlacement: (point: CGPoint, pageIndex: Int, isFreeText: Bool)?

    private var isShowingCountdownOverlay: Bool {
        session.isWorkspaceAutoOpenActive
            && session.tabs.isEmpty
            && (!coordinator.workspaces.isEmpty || !coordinator.independentGroups.isEmpty)
            && !session.isQuickOpenPresented
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if !session.isFullScreen {
                    TopTabBarView(session: session) {
                        showNewWorkspaceSheet = true
                    }
                }

                GeometryReader { windowGeo in
                    let maxPaneWidth = max(220, floor(windowGeo.size.width / 3.0))
                    let effectiveLeftWidth = min(max(180, leftSidebarWidth), maxPaneWidth)
                    let effectiveRightWidth = min(max(180, rightInspectorWidth), maxPaneWidth)

                    HStack(spacing: 0) {
                        if session.uiState.isLeftSidebarVisible {
                            LeftSidebarView(session: session)
                                .frame(width: effectiveLeftWidth)
                            PaneResizeDivider(isLeading: true) { delta in
                                if dragStartLeftWidth == nil {
                                    dragStartLeftWidth = effectiveLeftWidth
                                }
                                let base = dragStartLeftWidth ?? effectiveLeftWidth
                                leftSidebarWidth = min(max(180, base + delta), maxPaneWidth)
                            } onEnded: {
                                dragStartLeftWidth = nil
                            }
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .topTrailing) {
                                splitPanesCanvas(availableWidth: geo.size.width)
                                    .onAppear {
                                        session.availableCanvasWidth = geo.size.width
                                    }
                                    .onChange(of: geo.size.width) { _, newWidth in
                                        session.availableCanvasWidth = newWidth
                                    }

                                // Live FreeText mini-pane bulging out from the right pane edge
                                if session.activeFreeTextSession != nil {
                                    FreeTextInspectorMiniPane(session: session)
                                        .padding(.top, 52)
                                        .padding(.trailing, 8)
                                        .transition(.move(edge: .trailing).combined(with: .opacity))
                                }
                            }
                            .animation(.easeOut(duration: 0.16), value: session.activeFreeTextSession != nil)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: AppSurfaceColors.middleCanvasBackground))

                        if session.uiState.isRightInspectorVisible {
                            PaneResizeDivider(isLeading: false) { delta in
                                if dragStartRightWidth == nil {
                                    dragStartRightWidth = effectiveRightWidth
                                }
                                let base = dragStartRightWidth ?? effectiveRightWidth
                                rightInspectorWidth = min(max(180, base - delta), maxPaneWidth)
                            } onEnded: {
                                dragStartRightWidth = nil
                            }
                            RightInspectorView(
                                session: session,
                                onRequestSlideInSheet: { session.isSlideInSheetPresented = true },
                                onRequestSignaturePad: { session.isSignaturePadPresented = true }
                            )
                            .frame(width: effectiveRightWidth)
                        }
                    }
                    .overlay(alignment: .leading) {
                        if !session.uiState.isLeftSidebarVisible {
                            HStack(spacing: 0) {
                                if isHoveringLeftBuffer {
                                    LeftSidebarView(session: session)
                                        .frame(width: effectiveLeftWidth)
                                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                                        )
                                        .shadow(color: .black.opacity(0.10), radius: 12, x: 4)
                                        .padding(.vertical, 6)
                                        .padding(.leading, 4)
                                        .transition(.move(edge: .leading).combined(with: .opacity))
                                } else {
                                    Color.clear
                                        .frame(width: 14)
                                        .contentShape(Rectangle())
                                }
                            }
                            .frame(maxHeight: .infinity)
                            .onHover { hovering in
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isHoveringLeftBuffer = hovering
                                }
                            }
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !session.uiState.isRightInspectorVisible {
                            HStack(spacing: 0) {
                                if isHoveringRightBuffer {
                                    RightInspectorView(
                                        session: session,
                                        onRequestSlideInSheet: { session.isSlideInSheetPresented = true },
                                        onRequestSignaturePad: { session.isSignaturePadPresented = true }
                                    )
                                    .frame(width: effectiveRightWidth)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                                    )
                                    .shadow(color: .black.opacity(0.10), radius: 12, x: -4)
                                    .padding(.vertical, 6)
                                    .padding(.trailing, 4)
                                    .transition(.move(edge: .trailing).combined(with: .opacity))
                                } else {
                                    Color.clear
                                        .frame(width: 14)
                                        .contentShape(Rectangle())
                                }
                            }
                            .frame(maxHeight: .infinity)
                            .onHover { hovering in
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isHoveringRightBuffer = hovering
                                }
                            }
                        }
                    }
                }
            }

            if session.isFullScreen {
                let topZoneOffset = max(38, session.fullScreenTopInset + 14)
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: topZoneOffset)
                        .allowsHitTesting(false)

                    if !isHoveringFullScreenTop && !session.isWorkspaceSwitcherPresented {
                        Color.clear
                            .frame(height: 16)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        isHoveringFullScreenTop = true
                                    }
                                }
                            }
                    } else {
                        TopTabBarView(session: session) {
                            showNewWorkspaceSheet = true
                        }
                        .background(Color(nsColor: AppSurfaceColors.middleCanvasBackground))
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .onHover { hovering in
                            if !session.isWorkspaceSwitcherPresented {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    isHoveringFullScreenTop = hovering
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .blur(radius: isShowingCountdownOverlay ? 4.5 : 0)
        .allowsHitTesting(!isShowingCountdownOverlay)
        .coordinateSpace(name: "workspaceWindow")
        .animation(.easeOut(duration: 0.22), value: isShowingCountdownOverlay)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if let message = session.statusMessage {
                Text(message)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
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

                    let anchor = session.workspacePillFrame
                    let xOffset = max(12, anchor.width > 0 ? anchor.minX : 82)
                    let yOffset = max(TopTabBarView.barHeight + 4, anchor.height > 0 ? anchor.maxY + 6 : TopTabBarView.barHeight + 6)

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
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(nsColor: AppSurfaceColors.sidePanelBackground).opacity(0.88))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 22, y: 10)
                    .padding(.leading, xOffset)
                    .padding(.top, yOffset)
                }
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
        .sheet(isPresented: Binding(
            get: { pendingNotePlacement != nil },
            set: { if !$0 { pendingNotePlacement = nil } }
        )) {
            if let placement = pendingNotePlacement {
                AnnotationTextPromptSheet(
                    title: placement.isFreeText ? "Add Text Box" : "Add Sticky Note",
                    placeholder: "Write annotation…"
                ) { text in
                    if placement.isFreeText {
                        session.addFreeText(text, at: placement.point, onPageAt: placement.pageIndex)
                    } else {
                        session.addStickyNote(text: text, at: placement.point, onPageAt: placement.pageIndex)
                    }
                }
            }
        }
        .sheet(isPresented: $session.isNewDocumentSheetPresented) {
            NewDocumentSheet(session: session)
        }
        .sheet(isPresented: $session.isNewGroupSheetPresented) {
            NewGroupSheet(session: session)
        }
        .confirmationDialog(
            "Save changes to “\(session.tabPendingUnsavedClose?.title ?? "Document")”?",
            isPresented: Binding(
                get: { session.tabPendingUnsavedClose != nil },
                set: { if !$0 { session.tabPendingUnsavedClose = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Save") {
                session.confirmSaveAndClosePendingTab()
            }
            Button("Don't Save", role: .destructive) {
                session.confirmDiscardAndClosePendingTab()
            }
            Button("Cancel", role: .cancel) {
                session.tabPendingUnsavedClose = nil
            }
        } message: {
            Text("Your changes will be lost if you close this tab without saving.")
        }
        .background(
            WindowChromeConfigurator(
                titleBarHeight: TopTabBarView.barHeight,
                onBecomeKey: {
                    coordinator.markSessionFocused(session)
                },
                onFullScreenChanged: { isFS, topInset in
                    session.isFullScreen = isFS
                    session.fullScreenTopInset = topInset
                    if !isFS { isHoveringFullScreenTop = false }
                },
                shouldMaximizeOnDoubleClick: {
                    session.hoveredTitlebarItemIDs.isEmpty
                },
                onEscapePressed: {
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
                          let ws = coordinator.workspaces.first(where: {
                              coordinator.workspaceNumber(for: $0.id) == number
                          }) else {
                        return false
                    }
                    session.chooseStartupWorkspace(ws)
                    return true
                },
                onCtrlTabPressed: { backward in
                    guard session.tabs.count >= 2 else { return false }
                    session.stepTabSwitcher(backward: backward)
                    return true
                },
                onControlReleased: {
                    session.commitTabSwitcherSelection()
                },
                onWindowAttached: { window in
                    coordinator.registerWindow(window, for: session.workspace.id)
                },
                onWindowClosed: {
                    coordinator.unregisterWindow(for: session.workspace.id)
                }
            )
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDroppedFileURLs(providers)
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
        .focusedSceneValue(\.activeWorkspaceSession, session)
    }

    @ViewBuilder
    private func splitPanesCanvas(availableWidth: CGFloat) -> some View {
        let layout = session.layoutCalculator.resolveLayout(
            panes: session.panes,
            focusedPaneID: session.uiState.focusedPaneID,
            availableWidth: max(availableWidth, session.minimumPaneWidth),
            minimumPaneWidth: session.minimumPaneWidth
        )

        if session.tabs.isEmpty {
            emptyWelcomeCanvas
        } else {
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    ForEach(Array(layout.visiblePanes.enumerated()), id: \.element.id) { index, resolved in
                        VStack(spacing: 0) {
                            if layout.visiblePanes.count > 1 {
                                paneHeaderBar(resolved: resolved)
                            }
                            paneContentView(for: resolved.pane)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(width: resolved.width)
                        .contentShape(Rectangle())
                        .simultaneousGesture(
                            TapGesture().onEnded {
                                if session.uiState.focusedPaneID != resolved.id {
                                    session.focusPane(resolved.id)
                                }
                            }
                        )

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

    private func paneHeaderBar(resolved: ResolvedSplitPane) -> some View {
        let pane = resolved.pane
        let isFocused = session.uiState.focusedPaneID == pane.id
        let paneTab = pane.tabID.flatMap { id in session.tabs.first(where: { $0.id == id }) }
        let ratioPercent = Int((resolved.effectiveRatio * 100).rounded())

        return HStack(spacing: 6) {
            Circle()
                .fill(isFocused ? session.workspace.color.swiftUIColor : Color.secondary.opacity(0.35))
                .frame(width: 6, height: 6)

            Menu {
                ForEach(session.tabs) { tab in
                    Button {
                        session.assignTab(tab.id, toPane: pane.id)
                    } label: {
                        Label(tab.title, systemImage: tab.kind.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if let paneTab {
                        Image(systemName: paneTab.kind.systemImage)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isFocused ? session.workspace.color.swiftUIColor : .secondary)
                        Text(paneTab.title)
                            .font(.system(size: 11.5, weight: isFocused ? .semibold : .regular))
                            .lineLimit(1)
                    } else {
                        Text("Empty Pane")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Text("\(ratioPercent)%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

            Button {
                session.closeSplitPane(pane.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("Close Split Pane")
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color(nsColor: .controlBackgroundColor).opacity(isFocused ? 0.9 : 0.45))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.45)
        }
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
                .background(.ultraThinMaterial, in: Capsule())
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

            switch tab.kind {
            case .pdf:
                let pageBinding = Binding<Int>(
                    get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].pdfPageIndex : 0 },
                    set: { newPage in
                        let currentZoom = session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0
                        session.updateTabPDFPosition(tabID: tab.id, pageIndex: newPage, zoomScale: currentZoom)
                    }
                )
                let zoomBinding = Binding<Double>(
                    get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0 },
                    set: { newZoom in
                        let currentPage = session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].pdfPageIndex : 0
                        session.updateTabPDFPosition(tabID: tab.id, pageIndex: currentPage, zoomScale: newZoom)
                    }
                )

                HStack(spacing: 0) {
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
                            displayMode: session.pdfDisplayMode,
                            interactionMode: isFocusedPane ? session.pdfInteractionMode : .browse,
                            inkColor: session.pdfHighlightColor.solidNSColor,
                            cursorColor: isFocusedPane ? session.activeAnnotationCursorColor : .clear,
                            canvasBackgroundColor: AppSurfaceColors.middleCanvasBackground,
                            searchQuery: isFocusedPane ? session.pdfSearchQuery : "",
                            activeSearchMatchIndex: isFocusedPane ? session.pdfActiveSearchMatchIndex : 0,
                            documentRevision: session.pdfRevisions[tab.id, default: 0],
                            annotationRevision: session.pdfAnnotationRevisions[tab.id, default: 0],
                            zoomRevision: session.pdfZoomRevisions[tab.id, default: 0],
                            fitRevision: session.pdfFitRevisions[tab.id, default: 0],
                            fitWidthRevision: session.pdfFitWidthRevisions[tab.id, default: 0],
                            fitHeightRevision: session.pdfFitHeightRevisions[tab.id, default: 0],
                            activeFreeTextAnnotation: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.annotation : nil,
                            activeFreeTextPageIndex: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.pageIndex : nil,
                            activeFreeTextText: session.activeFreeTextSession?.tabID == tab.id ? (session.activeFreeTextSession?.text ?? "") : "",
                            activeFreeTextStyle: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession?.style : nil,
                            pendingPlacementImage: isFocusedPane
                                ? (session.pendingImageForPlacement ?? session.pendingSignatureForPlacement.flatMap { NSImage(data: $0.pngData) })
                                : nil,
                            onSelectionChanged: { selection in
                                if isFocusedPane {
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
                            onStickyNoteRequested: { point, pageIndex in
                                session.focusPane(pane.id)
                                pendingNotePlacement = (point, pageIndex, false)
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
                                    session.pdfSearchMatchCount = count
                                    session.pdfActiveSearchMatchIndex = 0
                                }
                            },
                            onEscapePressed: {
                                session.disarmAllTools()
                            },
                            onFitMetricsChanged: { metrics in
                                session.updatePDFFitMetrics(metrics, for: tab.id)
                            }
                        )

                        if isFocusedPane && session.isPDFSearchPresented {
                            VStack {
                                pdfInlineSearchBar
                                    .padding(.top, 10)
                                    .padding(.horizontal, 14)
                                Spacer()
                            }
                        }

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

            case .markdown:
                let markdownBinding = Binding<String>(
                    get: { session.markdownTexts[tab.id] ?? "" },
                    set: { session.updateMarkdownText($0, for: tab.id) }
                )
                MarkdownWorkspaceView(
                    text: markdownBinding,
                    title: tab.title,
                    baseDirectoryURL: tab.fileURL.deletingLastPathComponent(),
                    workspaceFileNames: session.workspaceFileNames,
                    viewMode: $session.markdownViewMode,
                    controller: session.markdownController,
                    armedFormat: $session.armedMarkdownFormat
                )

            case .image:
                let zoomBinding = Binding<Double>(
                    get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0 },
                    set: { newZoom in
                        if session.tabs.indices.contains(tabIndex) {
                            session.tabs[tabIndex].zoomScale = newZoom
                        }
                    }
                )
                let rotationBinding = Binding<Double>(
                    get: { session.imageRotations[tab.id, default: 0] },
                    set: { session.imageRotations[tab.id] = $0 }
                )
                ImageViewerView(
                    url: tab.fileURL,
                    zoomScale: zoomBinding,
                    rotationDegrees: rotationBinding
                )

            case .epub:
                if let epub = session.epubDocuments[tab.id] {
                    let chapterBinding = Binding<Int>(
                        get: { session.epubChapterIndices[tab.id, default: 0] },
                        set: { session.epubChapterIndices[tab.id] = $0 }
                    )
                    EPUBReaderView(document: epub, chapterIndex: chapterBinding)
                } else {
                    ProgressView("Opening EPUB…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onAppear { session.loadDocumentIfNeeded(for: tab.id) }
                }

            case .unsupported:
                ContentUnavailableView("Unsupported File", systemImage: "doc", description: Text(tab.title))
            }
        } else {
            emptyWelcomeCanvas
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
                                .foregroundStyle(isSelected ? .primary : .secondary)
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

    private var pdfInlineSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Find in PDF…", text: $session.pdfSearchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(width: 180)
                .onSubmit {
                    session.findNext()
                }
            if !session.pdfSearchQuery.isEmpty {
                Text(
                    session.pdfSearchMatchCount == 0
                        ? "0 matches"
                        : "\(session.pdfActiveSearchMatchIndex + 1) / \(session.pdfSearchMatchCount)"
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
            .disabled(session.pdfSearchMatchCount == 0)

            Button {
                session.findNext()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(session.pdfSearchMatchCount == 0)

            Button {
                session.pdfSearchQuery = ""
                session.isPDFSearchPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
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
        .background(.ultraThinMaterial, in: Capsule())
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
        .background(Color(nsColor: AppSurfaceColors.middleCanvasBackground))
    }

    private var workspaceCountdownOverlay: some View {
        let defaultWS = coordinator.previousUsedWorkspace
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
                            Text("Opening “\(defaultName)” in \(displaySec)s")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                            Text("Pick a workspace below, press 1–9, or stay independent (Esc)")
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

                    let ordered = coordinator.previousWorkspacesForSelection
                    let independentGroups = coordinator.independentGroups

                    VStack(spacing: 5) {
                        ForEach(ordered.prefix(9)) { ws in
                            let isDefault = ws.id == defaultWS?.id
                            let number = coordinator.workspaceNumber(for: ws.id)
                            Button {
                                session.chooseStartupWorkspace(ws)
                            } label: {
                                HStack(spacing: 8) {
                                    if let number {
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

                            ForEach(independentGroups.prefix(4)) { group in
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
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 460)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: AppSurfaceColors.sidePanelBackground).opacity(0.95))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.35), radius: 28, y: 12)
            }
        }
    }

    private func shortcutHint(_ keys: String, label: String, action: @escaping () -> Void) -> some View {
        WelcomeShortcutButton(keys: keys, label: label, action: action)
    }

    private func handleDroppedFileURLs(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    session.openFile(url)
                }
            }
        }
        return accepted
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
    let isLeading: Bool
    var onDrag: (CGFloat) -> Void
    var onEnded: () -> Void

    @State private var isActive = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isActive ? Color.accentColor.opacity(0.60) : Color.primary.opacity(0.09))
                .frame(width: isActive ? 2 : 1)
                .allowsHitTesting(false)
            ResizeCursorDragHandle(
                onActiveChanged: { isActive = $0 },
                onDrag: onDrag,
                onEnded: onEnded
            )
            .frame(width: 6)
            .frame(maxHeight: .infinity)
        }
        .frame(width: 5)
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
