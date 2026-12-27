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

extension WorkspaceWindowView {
    /// PDF pages keep their size while an island slides and are fitted once, when it has arrived. Fitting them
    /// to every width on the way redraws them about ten times, which flickers.
    func holdPageFit(during transaction: inout Transaction) {
        guard let window = coordinator.window(forSession: session) else { return }
        NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeWillStart, object: window)
        transaction.addAnimationCompletion(criteria: .removed) {
            NotificationCenter.default.post(name: .previewPlusPlusDividerLiveResizeDidEnd, object: window)
        }
    }

    // MARK: - Three Floating Islands

    func leftIsland(width: CGFloat, shape: RoundedRectangle) -> some View {
        VStack(spacing: 0) {
            leftIslandHeader
            Divider().opacity(0.35)
            LeftSidebarView(session: session, dropTargetFrames: dropTargetFrames)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .modifier(SidePanelSurface(shape: shape))
        .modifier(LeftSidebarFileDropTarget(session: session, frames: dropTargetFrames))
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("workspaceWindow"))
        } action: { frame in
            dropTargetFrames.leftSidebarFrame = frame
        }
        .onDisappear { dropTargetFrames.leftSidebarFrame = .zero }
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
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hide Folder Sidebar")
            .hoverLabel("Hide Folder Pane", shortcut: "⌘B")
            .registerTitleBarRegion(.control)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: AppGlassLayout.headerHeight)
        .contentShape(Rectangle())
        .registerTitleBarRegion(.bar)
    }

    func contentSurface(shape: RoundedRectangle) -> some View {
        VStack(spacing: 0) {
            if !session.hidesChrome {
                TopTabBarView(
                    session: session,
                    showLeftSidebarControls: !session.uiState.isLeftSidebarVisible
                ) {
                    showNewWorkspaceSheet = true
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            GeometryReader { geo in
                splitPanesCanvas(availableWidth: geo.size.width)
                    .onAppear { session.availableCanvasWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, newWidth in
                        session.availableCanvasWidth = newWidth
                    }
                    .overlay(alignment: .top) {
                        if !session.hidesChrome { contentNavigationBar(canvasWidth: geo.size.width).transition(.opacity) }
                    }
            }
            .overlay(alignment: .topTrailing) {
                if session.isTextBoxPanelVisible {
                    TextBoxInspector(session: session)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named("workspaceWindow"))
                        } action: { frame in
                            session.textBoxInspectorFrame = frame
                        }
                        .onDisappear { session.textBoxInspectorFrame = .zero }
                        .padding(.top, session.hidesChrome ? topBarBottom + 12 : toolbarInset)
                        .padding(.trailing, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Behind the document only, so the glass tab strip has the window behind it.
            .background {
                // The sheet of the document in front, so the toolbar row matches it.
                Color(nsColor: AppSurfaceColors.contentIslandBackground)
                    .documentColorScheme(documentAppearances.colorScheme(for: session.activeTab?.kind))
                    .ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One shape whose radius goes to nothing, so the corners glide too.
        .clipShape(RoundedRectangle(cornerRadius: session.hidesChrome ? 0 : shape.cornerSize.width, style: shape.style))
        .overlay {
            if !session.hidesChrome {
                // The stronger grey line belongs to the bottom of the tab strip alone.
                shape.strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    /// How far documents rest below the top of the canvas so the floating pills never cover their start.
    var toolbarInset: CGFloat { session.hidesChrome ? 0 : AppGlassLayout.toolbarInset }

    /// The least a bar sits below the top in Focus Mode, clear of the zone that opens the strip.
    var focusModeBarInset: CGFloat {
        session.isFocusMode && !session.isFullScreen ? FullScreenNavigationModel.focusTriggerHeight + 2 : 0
    }

    /// The graph has its filter bar at the top of its own canvas, so that keeps clear of the zone too. A translation
    /// always has its bar, and its text starts below that.
    func documentInset(for kind: DocumentKind) -> CGFloat {
        kind == .graph || kind == .translation ? max(toolbarInset, focusModeBarInset) : toolbarInset
    }

    /// The pills float straight over the document: there is no bar behind them.
    ///
    /// Widths are worked out here rather than with `ViewThatFits`, which builds and measures every
    /// candidate, glass included, and alone cost a third of each tab switch.
    func contentNavigationBar(canvasWidth: CGFloat) -> some View {
        let isMarkdown = session.activeTab?.kind == .markdown
        let free = canvasWidth - 20
        let isCompact = free < (isMarkdown ? 692 : 382)
        let breadcrumbSpace = free - ToolbarMetrics.navigationWidth - 24
            - (isCompact ? ToolbarMetrics.compactControlsWidth : ToolbarMetrics.controlsWidth)
        return GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                NavigationPillView(session: session)
                    .fixedSize()
                    .trackingToolbarFrame("navigation", in: dropTargetFrames)
                    .layoutPriority(1)
                if showMarkdownBreadcrumb, isMarkdown, let tab = session.activeTab, !tab.isUntitled, breadcrumbSpace >= 90 {
                    markdownBreadcrumb(for: tab, maxWidth: breadcrumbSpace)
                        .trackingToolbarFrame("breadcrumb", in: dropTargetFrames)
                }
                Spacer(minLength: 0)
                    .layoutPriority(-1)
                WorkspaceDocumentControls(session: session, isCompact: isCompact)
                    .fixedSize()
                    .trackingToolbarFrame("controls", in: dropTargetFrames)
                    .layoutPriority(1)
            }
        }
        .environment(\.colorScheme, session.epubPalette(for: session.activeTab, systemIsDark: colorScheme == .dark)?.colorScheme
            ?? documentAppearances.colorScheme(for: session.activeTab?.kind) ?? colorScheme)
        .padding(.horizontal, 10)
        .padding(.top, AppGlassLayout.toolbarMargin)
    }

    private func markdownBreadcrumb(for tab: TabState, maxWidth: CGFloat) -> some View {
        let root = session.workspace.rootURL?.standardizedFileURL
        let inside = session.isTabInsideWorkspace(tab)
        var path = [tab.fileURL.standardizedFileURL]
        var folder = tab.fileURL.deletingLastPathComponent().standardizedFileURL
        while folder.path != "/" && folder != root && path.count < 64 {
            path.insert(folder, at: 0)
            if !inside { break }
            folder.deleteLastPathComponent()
        }
        // Drop the folders before squeezing the file name: that is the part worth reading.
        if ToolbarMetrics.breadcrumbWidth(path) > maxWidth { path = Array(path.suffix(1)) }
        return breadcrumbPill(path, inside: inside)
            .frame(maxWidth: maxWidth, alignment: .leading)
            .fixedSize(horizontal: ToolbarMetrics.breadcrumbWidth(path) <= maxWidth, vertical: false)
    }

    private func breadcrumbPill(_ path: [URL], inside: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(path, id: \.self) { item in
                if item != path.first {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Button(item.lastPathComponent) {
                    if inside {
                        session.showLeftSidebar()
                        session.revealInSidebar(item)
                    } else {
                        NSWorkspace.shared.activateFileViewerSelecting([item])
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(item == path.last ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(item.path)
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 11)
        .modifier(ToolbarGlassPill())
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
                                if layout.visiblePanes.count > 1, session.uiState.focusedPaneID == resolved.id, !session.isSidebarFocused {
                                    FocusedPaneLine(color: session.headerColor.swiftUIColor)
                                }
                            }
                            .contentShape(Rectangle())
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("workspaceWindow"))
                            } action: { frame in
                                if frame.width > 0, frame.height > 0 {
                                    dropTargetFrames.paneFrames[resolved.id] = frame
                                }
                            }
                            .onDisappear {
                                dropTargetFrames.paneFrames.removeValue(forKey: resolved.id)
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                focusClickedPane(resolved.id)
                            })
                        if index + 1 < layout.visiblePanes.count {
                            SplitPaneResizeDivider(
                                onDrag: { distance in
                                    let start = splitDragStart ?? session.resolvedSplitLayout.visiblePanes
                                    splitDragStart = start
                                    session.updatePaneWeightsAfterDrag(leftIndex: index, deltaX: distance, from: start, commit: false)
                                },
                                onEnded: {
                                    splitDragStart = nil
                                    session.commitSplitPaneDrag()
                                }
                            )
                        }
                    }
                }

                if !layout.hiddenPanes.isEmpty {
                    parkedPanesPill(hiddenPanes: layout.hiddenPanes)
                        .padding(10)
                        .padding(.top, max(toolbarInset, focusModeBarInset))
                }
            }
            .overlay { TabDropPreview(controller: session.tabDragController, accent: session.headerColor.swiftUIColor) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("workspaceWindow")) } action: { frame in
                dropTargetFrames.canvasFrame = frame
                session.tabDragController.dropFrames = dropTargetFrames
            }
        }
    }

    func focusClickedPane(_ paneID: UUID) {
        guard !session.isEntryPanelOpen, !session.isWorkspaceSwitcherPresented,
              !session.isTabSwitcherPresented, !isToolbarClick else { return }
        session.focusPane(paneID)
    }

    /// Documents watch every click inside their bounds. The pills float over them but act on the
    /// focused pane, so a click on a pill must not focus the pane underneath first.
    private var isToolbarClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown, let window = event.window else { return false }
        let point = CGPoint(x: event.locationInWindow.x, y: window.frame.height - event.locationInWindow.y)
        return dropTargetFrames.toolbarFrames.values.contains { $0.contains(point) }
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
            Label("\(hiddenPanes.count) more", systemImage: "rectangle.split.3x1")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("\(hiddenPanes.count) split panes that do not fit")
        .help("Widen the window or hide a side pane to see every split pane")
    }
}

private extension View {
    func trackingToolbarFrame(_ name: String, in frames: DropTargetFramesBox) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("workspaceWindow")) } action: { frames.toolbarFrames[name] = $0 }
            .onDisappear { frames.toolbarFrames[name] = nil }
    }
}

/// Sizes of the fixed parts of the toolbar row.
private enum ToolbarMetrics {
    static let navigationWidth: CGFloat = 150
    static let controlsWidth: CGFloat = 432
    static let compactControlsWidth: CGFloat = 262

    @MainActor
    static func breadcrumbWidth(_ path: [URL]) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium)]
        let text = path.reduce(CGFloat.zero) { $0 + ceil(($1.lastPathComponent as NSString).size(withAttributes: attributes).width) }
        return text + CGFloat(path.count - 1) * 16 + 24
    }
}
