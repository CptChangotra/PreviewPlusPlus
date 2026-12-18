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

    func contentSurface(shape: RoundedRectangle) -> some View {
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
                if session.isTextBoxPanelVisible {
                    TextBoxInspector(session: session)
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named("workspaceWindow"))
                        } action: { frame in
                            session.textBoxInspectorFrame = frame
                        }
                        .onDisappear { session.textBoxInspectorFrame = .zero }
                        .padding(.top, session.isFullScreen ? fullScreenToolbarBottom + 12 : 44)
                        .padding(.trailing, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .clipShape(session.isFullScreen ? AnyShape(Rectangle()) : AnyShape(shape))
        .overlay {
            if !session.isFullScreen {
                shape.strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    private var contentNavigationBar: some View {
        HStack(spacing: 8) {
            NavigationPillView(session: session)
            Spacer(minLength: 0)
            if let tab = session.activeTab,
               tab.kind == .markdown,
               session.markdownViewMode(for: tab.id) != .edit {
                let isFullWidth = session.markdownContentWidth(for: tab.id) == .fullWidth
                Button {
                    session.toggleActiveMarkdownContentWidth()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFullWidth ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.right")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(isFullWidth ? "Full Width" : "Readable")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .foregroundStyle(isFullWidth ? Color.accentColor.opacity(0.9) : Color.secondary)
                    .background(
                        Capsule()
                            .fill(isFullWidth ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isFullWidth ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08),
                                lineWidth: 0.75
                            )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Full Width")
                .help("Toggle Content Width: Readable / Full width (⌃⌘W)")
            }
            WorkspaceDocumentControls(session: session)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
    }

    func rightIsland(width: CGFloat, shape: RoundedRectangle) -> some View {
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
                                onDragDelta: { deltaX in
                                    session.updatePaneWeightsAfterDrag(leftIndex: index, deltaX: deltaX, commit: false)
                                },
                                onEnded: {
                                    session.commitSplitPaneDrag()
                                }
                            )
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

    func focusClickedPane(_ paneID: UUID) {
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
}
