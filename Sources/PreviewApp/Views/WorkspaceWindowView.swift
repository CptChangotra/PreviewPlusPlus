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

                if session.uiState.isRightInspectorVisible {
                    Divider().opacity(0.45)
                    RightInspectorView(
                        session: session,
                        onRequestSlideInSheet: { session.isSlideInSheetPresented = true },
                        onRequestSignaturePad: { session.isSignaturePadPresented = true }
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
        .overlay {
            if session.isQuickOpenPresented {
                QuickOpenAddressBar(session: session) {
                    session.isQuickOpenPresented = false
                }
                .transition(.opacity)
            }
        }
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
            WindowChromeConfigurator(titleBarHeight: TopTabBarView.barHeight) {
                coordinator.markWorkspaceActive(session.workspace.id)
            }
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleDroppedFileURLs(providers)
        }
        .onExitCommand {
            if session.isQuickOpenPresented {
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
                            inkColor: NSColor.systemBlue,
                            searchQuery: isFocusedPane ? session.pdfSearchQuery : "",
                            activeSearchMatchIndex: isFocusedPane ? session.pdfActiveSearchMatchIndex : 0,
                            documentRevision: session.pdfRevisions[tab.id, default: 0],
                            annotationRevision: session.pdfAnnotationRevisions[tab.id, default: 0],
                            zoomRevision: session.pdfZoomRevisions[tab.id, default: 0],
                            fitRevision: session.pdfFitRevisions[tab.id, default: 0],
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
                            onSignaturePlacementRequested: { point, pageIndex in
                                session.focusPane(pane.id)
                                if let sig = session.pendingSignatureForPlacement {
                                    session.placeSignature(sig, at: point, onPageAt: pageIndex)
                                }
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
                Text("• \(session.pdfInteractionMode.displayLabel)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                Button("Done") {
                    session.disarmAllTools()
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
