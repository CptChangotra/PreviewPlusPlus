import AppKit
import PDFKit
import PreviewCore
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceWindowView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var showNewWorkspaceSheet = false
    @State private var showSlideInSheet = false
    @State private var showSignaturePadSheet = false
    @State private var pendingNotePlacement: (point: CGPoint, pageIndex: Int, isFreeText: Bool)?

    var body: some View {
        VStack(spacing: 0) {
            TopTabBarView(session: session) {
                showNewWorkspaceSheet = true
            }

            HStack(spacing: 0) {
                if session.uiState.isLeftSidebarVisible {
                    LeftSidebarView(session: session)
                    Divider().opacity(0.45)
                }

                GeometryReader { geo in
                    splitPanesCanvas(availableWidth: geo.size.width)
                        .onAppear {
                            session.availableCanvasWidth = geo.size.width
                        }
                        .onChange(of: geo.size.width) { _, newWidth in
                            session.availableCanvasWidth = newWidth
                        }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if session.uiState.isRightInspectorVisible {
                    Divider().opacity(0.45)
                    RightInspectorView(
                        session: session,
                        onRequestSlideInSheet: { showSlideInSheet = true },
                        onRequestSignaturePad: { showSignaturePadSheet = true }
                    )
                }
            }
        }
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
        .animation(.easeOut(duration: 0.16), value: session.uiState.isLeftSidebarVisible)
        .animation(.easeOut(duration: 0.16), value: session.uiState.isRightInspectorVisible)
        .sheet(isPresented: $showNewWorkspaceSheet) {
            NewWorkspaceSheet { created in
                session.switchWorkspace(to: created)
            }
        }
        .sheet(isPresented: $showSlideInSheet) {
            SlideInPagesSheet(session: session)
        }
        .sheet(isPresented: $showSignaturePadSheet) {
            SignaturePadView(
                onSave: { name, pngData in
                    coordinator.saveNewSignature(name: name, pngData: pngData)
                    showSignaturePadSheet = false
                    session.showStatus("Saved signature “\(name)”")
                },
                onCancel: {
                    showSignaturePadSheet = false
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
        .background(
            WindowChromeConfigurator(titleBarHeight: TopTabBarView.barHeight) {
                coordinator.markWorkspaceActive(session.workspace.id)
            }
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDroppedFileURLs(providers)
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

                ZStack(alignment: .bottomLeading) {
                    PDFCanvasView(
                        document: session.pdfDocuments[tab.id],
                        currentPageIndex: pageBinding,
                        zoomScale: zoomBinding,
                        interactionMode: isFocusedPane ? session.pdfInteractionMode : .browse,
                        inkColor: NSColor.systemBlue,
                        searchQuery: isFocusedPane ? session.pdfSearchQuery : "",
                        documentRevision: session.pdfRevisions[tab.id, default: 0],
                        onSelectionChanged: { selection in
                            if isFocusedPane {
                                session.activePDFSelection = selection
                            }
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
                            pendingNotePlacement = (point, pageIndex, true)
                        },
                        onSignaturePlacementRequested: { point, pageIndex in
                            session.focusPane(pane.id)
                            if let sig = session.pendingSignatureForPlacement {
                                session.placeSignature(sig, at: point, onPageAt: pageIndex)
                            }
                        },
                        onImageDropped: { image, pageIndex, rect in
                            session.focusPane(pane.id)
                            session.embedImage(image, onPageAt: pageIndex, rect: rect)
                        }
                    )

                    if let doc = session.pdfDocuments[tab.id] {
                        pdfPagePill(currentPage: pageBinding.wrappedValue, totalPages: doc.pageCount)
                            .padding(14)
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
                    controller: session.markdownController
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

            case .unsupported:
                ContentUnavailableView("Unsupported File", systemImage: "doc", description: Text(tab.title))
            }
        } else {
            emptyWelcomeCanvas
        }
    }

    private func pdfPagePill(currentPage: Int, totalPages: Int) -> some View {
        HStack(spacing: 8) {
            Text("Page \(currentPage + 1) of \(max(1, totalPages))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if session.pdfInteractionMode != .browse {
                Text("• \(session.pdfInteractionMode.rawValue.capitalized)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Button("Done") {
                    session.pdfInteractionMode = .browse
                    session.pendingSignatureForPlacement = nil
                }
                .font(.caption)
                .buttonStyle(.link)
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
                Text("Minimal PDF reading, editing, and Markdown notes.")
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

                Button("Select Vault…", systemImage: "folder") {
                    session.openFolderPanel()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 16) {
                shortcutHint("⌘N", label: "New")
                shortcutHint("⌘O", label: "Open File")
                shortcutHint("⌘⇧O", label: "Select Vault")
                shortcutHint("⌘B", label: "Sidebar")
                shortcutHint("⌘⌥B", label: "Tools")
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func shortcutHint(_ keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.caption2.monospaced().weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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

    @State private var isHovering = false
    @State private var lastTranslationX: CGFloat = 0

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isHovering ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.10))
                .frame(width: isHovering ? 2 : 1)
        }
        .frame(width: 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let delta = value.translation.width - lastTranslationX
                    lastTranslationX = value.translation.width
                    onDragDelta(delta)
                }
                .onEnded { _ in
                    lastTranslationX = 0
                }
        )
        .frame(width: 1)
    }
}

struct ActiveWorkspaceSessionKey: FocusedValueKey {
    typealias Value = WorkspaceSessionController
}

extension FocusedValues {
    var activeWorkspaceSession: WorkspaceSessionController? {
        get { self[ActiveWorkspaceSessionKey.self] }
        set { self[ActiveWorkspaceSessionKey.self] = newValue }
    }
}
