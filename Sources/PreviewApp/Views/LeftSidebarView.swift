import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

/// Workspace files, document navigation, and tabs in the left pane.
struct LeftSidebarView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch session.visibleSidebarSpace {
                case .directory:
                    directorySpaceView
                case .pdfPages:
                    PDFPagesGridSpaceView(session: session)
                case .notes:
                    NotesAndHighlightsSpaceView(session: session)
                case .outline:
                    TableOfSectionsSpaceView(session: session)
                case .verticalTabs:
                    GeometryReader { geometry in
                        VerticalTabsSpaceView(session: session, availableHeight: geometry.size.height)
                    }
                case nil:
                    ContentUnavailableView(
                        "No Left Pane Spaces",
                        systemImage: "sidebar.left",
                        description: Text("Enable a space in Settings → Panels & Views.")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !coordinator.appSettings.visibleSidebarSpaces.isEmpty {
                Divider().opacity(0.45)
                bottomSpaceSwitcher
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollContentBackground(.hidden)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
            WorkspaceFileDrop.accept(providers, in: session)
        }
        .overlay {
            if isDropTargeted { SidebarDropBorder() }
        }
        .onChange(of: session.workspace.rootURL) { _, _ in
            session.pendingSidebarDraft = nil
            session.renamingSidebarPath = nil
        }
        .onChange(of: session.activeGroup?.id) { _, _ in
            session.pendingSidebarDraft = nil
            session.renamingSidebarPath = nil
        }
        .onChange(of: session.pendingSidebarDraft?.id) { _, _ in
            if let draft = session.pendingSidebarDraft {
                session.expandedFolderPaths.insert(draft.parentDirectoryURL.standardizedFileURL.path)
            }
        }
        .background(
            SidebarShortcutMonitor(session: session)
                .frame(width: 0, height: 0)
        )
    }

    private var bottomSpaceSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(coordinator.appSettings.visibleSidebarSpaces) { space in
                let isActive = session.visibleSidebarSpace == space
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        session.selectSidebarSpace(space)
                    }
                } label: {
                    Image(systemName: space.symbolName)
                        .font(.system(size: 10, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)
                        .frame(width: 26, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isActive ? session.workspace.color.swiftUIColor.opacity(0.18) : AppSurfaceColors.sidebarButtonFill)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(space.title)
                .help(space.title)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    // MARK: - Space 1: Directory View

    private var directorySpaceView: some View {
        VStack(alignment: .leading, spacing: 0) {
            directoryHeaderBar
                .modifier(FolderDropTarget(session: session, folder: session.workspace.rootURL))

            tagFilterStrip
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Divider().opacity(0.45)

            if let deniedURL = session.permissionDeniedFolderURL {
                VStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text("Permission Needed")
                        .font(.callout.weight(.semibold))
                    Text("macOS denied access to “\(deniedURL.lastPathComponent)”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 8) {
                        Button("Grant Access…") {
                            session.promptAccessForDeniedWorkspaceFolder()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Privacy Settings") {
                            LocationPermissionPrompter.shared.openPrivacyFilesAndFoldersSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.activeGroup == nil && session.workspace.rootURL == nil && session.fileTree.isEmpty {
                emptyFolderState
            } else if session.fileTree.isEmpty && session.pendingSidebarDraft == nil {
                ContentUnavailableView(
                    session.activeGroup != nil
                        ? (session.uiState.activeTagFilter == nil ? "Empty Group" : "No Matching Files")
                        : (session.uiState.activeTagFilter == nil ? "No Supported Files" : "No Matching Files"),
                    systemImage: session.activeGroup != nil ? "rectangle.stack" : "folder",
                    description: Text(
                        session.activeGroup != nil
                            ? "Open or add PDFs, Markdown notes, or images to collect them in this group."
                            : "Add PDFs, Markdown notes, or images to this folder."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .contextMenu {
                    WorkspaceContextMenu(session: session)
                }
            } else {
                directoryRows
            }
        }
    }

    private var directoryRows: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let draft = session.pendingSidebarDraft,
                       let root = session.workspace.rootURL,
                       draft.parentDirectoryURL.standardizedFileURL.path == root.standardizedFileURL.path {
                        SidebarInlineDraftRow(draft: draft, depth: 0, session: session)
                            .id(draft.id)
                    }
                    ForEach(session.fileTree.filter(\.isDirectory)) { node in
                        FileTreeRow(node: node, depth: 0, session: session)
                    }
                    ForEach(session.fileTree.filter { !$0.isDirectory }) { node in
                        FileTreeRow(node: node, depth: 0, session: session)
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .persistVerticalScrollOffset(
                    contextKey: "left:\(session.workspace.id.uuidString):\(session.activeGroup?.id.uuidString ?? "ws"):directory",
                    storedOffsetY: session.uiState.leftScrollOffsetY,
                    onScrollOffsetChanged: { session.updateLeftSidebarScrollOffset($0) }
                )
            }
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        session.isSidebarInteractionActive = true
                        session.selectedSidebarPaths.removeAll()
                    }
                    .contextMenu {
                        WorkspaceContextMenu(session: session)
                    }
            )
            .task(id: session.pendingSidebarDraft?.id) {
                guard let id = session.pendingSidebarDraft?.id else { return }
                await Task.yield()
                guard !Task.isCancelled, session.pendingSidebarDraft?.id == id else { return }
                reader.scrollTo(id, anchor: .center)
            }
            .onChange(of: session.revealScrollTargetPath) { _, path in
                guard let path else { return }
                withAnimation(.easeOut(duration: 0.16)) {
                    reader.scrollTo(path, anchor: .center)
                }
                session.revealScrollTargetPath = nil
            }
        }
    }

    private func startFolderDraft() {
        guard session.activeGroup == nil, let root = session.workspace.rootURL else { return }
        session.pendingSidebarDraft = SidebarDraftRequest(kind: .folder, parentDirectoryURL: root)
    }

    private var directoryHeaderBar: some View {
        HStack(alignment: .center, spacing: 4) {
            Text(session.activeGroup?.name ?? session.workspace.rootURL?.lastPathComponent ?? "Folder")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if session.activeGroup == nil {
                Button {
                    session.requestNewGroup()
                } label: {
                    Image(systemName: "t.square")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("New Group")
            } else {
                Button {
                    session.openFilePanel()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Add File to Group (⌘O)")

                Button {
                    session.exitGroup()
                } label: {
                    Image(systemName: "arrow.uturn.left")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Exit Group")
            }

            Button {
                session.presentNewDocumentPopup()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20, alignment: .center)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("New Document (.md or .pdf) (⌘N)")

            if session.activeGroup == nil {
                Button(action: startFolderDraft) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(session.workspace.rootURL == nil || session.permissionDeniedFolderURL != nil)
                .accessibilityLabel("New Folder")
                .help("New Folder")

                Button {
                    session.openFolderPanel()
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Open Workspace Folder (⌘⇧O)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            WorkspaceContextMenu(session: session)
        }
    }

    private var tagFilterStrip: some View {
        HStack(spacing: 4) {
            filterChip(title: "All", tag: nil)
            filterChip(title: "Todo", tag: .todo)
            filterChip(title: "Doing", tag: .doing)
            filterChip(title: "Done", tag: .done)
        }
    }

    private func filterChip(title: String, tag: DocumentTag?) -> some View {
        let isSelected = session.uiState.activeTagFilter == tag
        return Button {
            session.setTagFilter(tag)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isSelected
                                ? (tag?.swiftUIColor.opacity(0.22) ?? AppSurfaceColors.sidebarButtonHoverFill)
                                : AppSurfaceColors.sidebarButtonFill
                        )
                )
                .foregroundStyle(isSelected ? (tag?.swiftUIColor ?? .primary) : .secondary)
        }
        .buttonStyle(.plain)
    }

    private var emptyFolderState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Workspace Folder Linked")
                .font(.callout.weight(.medium))
            Text("Preview++ opens files independently by default. Optionally link a folder to browse files.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Button("Open Workspace Folder…") {
                session.openFolderPanel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            WorkspaceContextMenu(session: session)
        }
    }
}

// MARK: - Space 2: PDF Pages Grid View (Drag & Drop from Other PDFs + Reorder)

private struct PDFPagesGridSpaceView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var draggedPageIndex: Int?
    @State private var dropTargetedPageIndex: Int?
    @State private var isDropZoneTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PDF Pages")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if let (_, doc) = session.activePDFDocument() {
                    Text("\(doc.pageCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
                Button {
                    session.isSlideInSheetPresented = true
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                }
                .buttonStyle(.borderless)
                .disabled(session.activeTab?.kind != .pdf)
                .help("Slide In Pages from PDF (⌘⌥S)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let (tab, doc) = session.activePDFDocument() {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                        ForEach(0..<doc.pageCount, id: \.self) { index in
                            pageGridCard(tab: tab, doc: doc, index: index)
                        }
                    }
                    .padding(10)

                    // Bottom drop target to append another PDF
                    dropAppendZone(doc: doc)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                }
            } else {
                ContentUnavailableView(
                    "No Active PDF",
                    systemImage: "doc.richtext",
                    description: Text("Open a PDF to view pages in a grid and drag-and-drop pages from other PDFs.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func pageGridCard(tab: TabState, doc: PDFDocument, index: Int) -> some View {
        let isCurrent = tab.pdfPageIndex == index
        let isDropTarget = dropTargetedPageIndex == index
        let thumb = coordinator.pdfEngine.thumbnail(for: doc, pageIndex: index, size: CGSize(width: 110, height: 145))

        return Button {
            session.goToPDFPage(index)
        } label: {
            VStack(spacing: 4) {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(
                                    isDropTarget
                                        ? Color.accentColor
                                        : (isCurrent ? session.workspace.color.swiftUIColor : Color.primary.opacity(0.12)),
                                    lineWidth: isDropTarget || isCurrent ? 2 : 1
                                )
                        )
                } else {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.secondary.opacity(0.1))
                        .frame(width: 78, height: 104)
                }

                Text("Page \(index + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
            }
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isCurrent ? session.workspace.color.swiftUIColor.opacity(0.13) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onDrag {
            draggedPageIndex = index
            return NSItemProvider(object: "previewpp-page:\(index)" as NSString)
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(
            get: { dropTargetedPageIndex == index },
            set: { targeted in
                dropTargetedPageIndex = targeted ? index : (dropTargetedPageIndex == index ? nil : dropTargetedPageIndex)
            }
        )) { providers in
            handleDrop(providers: providers, insertAt: index + 1, reorderTargetIndex: index)
        }
        .contextMenu {
            Button("Go to Page \(index + 1)") {
                session.goToPDFPage(index)
            }
            Divider()
            Button("Add Blank Page After") {
                session.goToPDFPage(index)
                session.addStyledPage(.blank)
            }
            Button("Add Ruled Page After") {
                session.goToPDFPage(index)
                session.addStyledPage(.ruled)
            }
            Divider()
            Button("Rotate Left") {
                session.goToPDFPage(index)
                session.rotateCurrentPDFPage(by: -90)
            }
            Button("Rotate Right") {
                session.goToPDFPage(index)
                session.rotateCurrentPDFPage(by: 90)
            }
            if doc.pageCount > 1 {
                Divider()
                Button("Delete Page", role: .destructive) {
                    session.goToPDFPage(index)
                    session.deleteCurrentPDFPage()
                }
            }
        }
    }

    private func dropAppendZone(doc: PDFDocument) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "plus.rectangle.on.rectangle")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
            Text("Drop a PDF here to slide in pages")
                .font(.caption2)
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
                .foregroundStyle(isDropZoneTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropZoneTargeted) { providers in
            handleDrop(providers: providers, insertAt: doc.pageCount, reorderTargetIndex: nil)
        }
    }

    private func handleDrop(providers: [NSItemProvider], insertAt: Int, reorderTargetIndex: Int?) -> Bool {
        if let sourceIdx = draggedPageIndex, let targetIdx = reorderTargetIndex {
            draggedPageIndex = nil
            if sourceIdx != targetIdx {
                session.movePDFPage(from: sourceIdx, to: targetIdx)
                return true
            }
        }

        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    session.slideInPDFFromURL(url, at: insertAt)
                }
            }
        }
        return accepted
    }
}

// MARK: - Space 3: Thinking / Highlights & Notes Inspector

private struct NotesAndHighlightsSpaceView: View {
    @Bindable var session: WorkspaceSessionController

    @AppStorage("sidebarShowHighlights") private var showHighlights = true
    @AppStorage("sidebarShowNotes") private var showNotes = true
    @AppStorage("sidebarShowTextBoxes") private var showTextBoxes = true
    @AppStorage("sidebarShowLinks") private var showLinks = true
    @AppStorage("sidebarShowHyperlinks") private var showHyperlinks = true
    @AppStorage("sidebarShowOtherAnnotations") private var showOther = true

    private var pdfEntries: [PDFAnnotationEntry] {
        session.activePDFAnnotations().filter { entry in
            switch entry.annotation.type {
            case "Highlight", "Underline", "StrikeOut": showHighlights
            case "Text": showNotes
            case "FreeText": showTextBoxes
            case "Link": entry.annotation.action is PDFActionURL ? showHyperlinks : showLinks
            default: showOther
            }
        }
    }

    private func markdownLinks(_ tabID: UUID) -> [(offset: Int, element: MarkdownParsedLink)] {
        WorkspaceLinkParser.parse(markdown: session.markdownTexts[tabID] ?? "").links.enumerated().filter { _, link in
            let scheme = URL(string: link.rawTarget)?.scheme
            return !link.isWikilink && scheme != nil ? showHyperlinks : showLinks
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.activeTab?.kind == .markdown ? "Outline & Tasks" : "Highlights & Notes")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if session.activeTab?.kind == .pdf {
                    Text("\(pdfEntries.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let tab = session.activeTab {
                switch tab.kind {
                case .pdf:
                    let entries = pdfEntries
                    if entries.isEmpty {
                        ContentUnavailableView(
                            "No Highlights or Notes",
                            systemImage: "brain",
                            description: Text("Highlights, underlines, sticky notes, text boxes, and ink strokes in this PDF will appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(entries) { entry in
                                    pdfAnnotationRow(entry)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .markdown:
                    let outline = session.activeMarkdownOutline()
                    let links = markdownLinks(tab.id)
                    if outline.isEmpty && links.isEmpty {
                        ContentUnavailableView(
                            "No Headings or Tasks",
                            systemImage: "brain",
                            description: Text("Headings (#) and checklists (- [ ]) from your note appear here.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(outline) { item in
                                    HStack(spacing: 7) {
                                        if item.isTask {
                                            Image(systemName: item.isCompleted ? "checkmark.square.fill" : "square")
                                                .font(.system(size: 11))
                                                .foregroundStyle(item.isCompleted ? Color.green : AppSurfaceColors.sidebarLabel)
                                        } else {
                                            Text("H\(item.level)")
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                                                .frame(width: 18)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 12))
                                            .lineLimit(2)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(AppSurfaceColors.sidebarButtonFill))
                                }
                                ForEach(links, id: \.offset) { _, link in
                                    Button {
                                        session.openMarkdownLink(.init(target: link.rawTarget, isWikilink: link.isWikilink, openInNewTab: false), from: tab)
                                    } label: {
                                        Label(link.displayLabel.isEmpty ? link.rawTarget : link.displayLabel, systemImage: "link")
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(10)
                        }
                    }

                case .epub, .image, .graph, .unsupported:
                    ContentUnavailableView(
                        "No Notes Available",
                        systemImage: "brain",
                        description: Text("Open a PDF or Markdown note to review highlights and notes.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView(
                    "Nothing Open",
                    systemImage: "brain",
                    description: Text("Open a PDF or Markdown note to inspect all highlights and notes.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func pdfAnnotationRow(_ entry: PDFAnnotationEntry) -> some View {
        Button {
            if let external = entry.annotation.action as? PDFActionURL, let url = external.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
                return
            }
            if let destination = (entry.annotation.action as? PDFActionGoTo)?.destination,
               let page = destination.page, let doc = page.document {
                session.goToPDFPage(doc.index(for: page))
                return
            }
            session.goToPDFPage(entry.pageIndex)
            if entry.annotation.type == "FreeText" {
                session.editExistingFreeText(entry.annotation, onPageAt: entry.pageIndex)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(nsColor: entry.color.alphaComponent < 0.1 ? .secondaryLabelColor : entry.color))
                        .frame(width: 7, height: 7)
                    Image(systemName: entry.symbolName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Text(entry.kindLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Spacer()
                    Text("p.\(entry.pageIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }

                Text(entry.excerpt)
                    .font(.system(size: 12))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppSurfaceColors.sidebarButtonFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Jump to Page \(entry.pageIndex + 1)") {
                session.goToPDFPage(entry.pageIndex)
            }
            if entry.annotation.type == "FreeText" {
                Button("Edit Text Box") {
                    session.goToPDFPage(entry.pageIndex)
                    session.editExistingFreeText(entry.annotation, onPageAt: entry.pageIndex)
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                session.deletePDFAnnotation(entry)
            }
        }
    }
}

// MARK: - Directory Tree Row

private struct SidebarInlineDraftRow: View {
    let draft: SidebarDraftRequest
    let depth: Int
    @Bindable var session: WorkspaceSessionController

    @State private var name = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if draft.kind == .folder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                } else {
                    Spacer().frame(width: 10)
                }

                InlineRenameTextField(
                    text: $name,
                    isDirectory: draft.kind == .folder,
                    placeholder: draft.kind == .folder ? "New Folder (or a/b/c)" : "File name (e.g. notes.md)",
                    onCommit: commit,
                    onCancel: { session.pendingSidebarDraft = nil }
                )
                .frame(height: 22)
                .onChange(of: name) { _, _ in
                    errorMessage = nil
                }

                Button(action: commit) {
                    Image(systemName: "checkmark")
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(draft.kind == .folder ? "Create Folder" : "Create File")

                Button {
                    session.pendingSidebarDraft = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Cancel")
            }
            .font(.system(size: 10))
            .buttonStyle(.borderless)
            .foregroundStyle(AppSurfaceColors.sidebarLabel)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.leading, 18)
            }
        }
        .padding(.leading, CGFloat(depth) * 14 + 6)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            session.pendingSidebarDraft = nil
            return
        }
        let result: Result<URL, Error> = switch draft.kind {
        case .folder:
            session.createSidebarFolder(named: trimmed, in: draft.parentDirectoryURL)
        case .file:
            session.createSidebarFile(named: trimmed, in: draft.parentDirectoryURL)
        }
        switch result {
        case .success:
            session.pendingSidebarDraft = nil
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private struct FileTreeRow: View {
    @Environment(AppCoordinator.self) private var coordinator
    @State private var isHovered = false
    @State private var renameText = ""
    @State private var renameError: String?
    @State private var rowWindowFrame: CGRect = .zero
    let node: FileTreeNode
    let depth: Int
    @Bindable var session: WorkspaceSessionController

    private var stdPath: String { node.url.standardizedFileURL.path }
    private var isSelected: Bool { session.selectedSidebarPaths.contains(stdPath) }
    private var isRenaming: Bool { session.renamingSidebarPath == stdPath }

    var body: some View {
        if node.isDirectory {
            let isExpanded = session.isFolderExpanded(node.url)
            let hasNestedDraft = session.pendingSidebarDraft?.parentDirectoryURL.standardizedFileURL.path == stdPath
            VStack(alignment: .leading, spacing: 1) {
                if isRenaming {
                    inlineRenameRow(isDirectory: true)
                } else {
                    Button {
                        let modifiers = NSEvent.modifierFlags
                        session.isSidebarInteractionActive = true
                        session.handleSidebarSelectionClick(for: node, modifiers: modifiers)
                        if !modifiers.contains(.shift) && !modifiers.contains(.option) {
                            withAnimation(.easeOut(duration: 0.14)) {
                                session.toggleFolderExpanded(node.url)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 10)
                            Text(node.name)
                                .font(.system(size: 12.5))
                                .foregroundStyle(isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, CGFloat(depth) * 14 + 6)
                        .padding(.trailing, 6)
                        .padding(.vertical, 4)
                        .background(rowBackground)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(stdPath)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("workspaceWindow"))
                    } action: { frame in
                        rowWindowFrame = frame
                    }
                    .onHover(perform: updateHover)
                    .modifier(FolderDropTarget(session: session, folder: node.url))
                    .contextMenu {
                        FolderContextMenu(session: session, folderURL: node.url, anchorWindowRect: rowWindowFrame)
                    }
                }

                if isExpanded || hasNestedDraft {
                    if let draft = session.pendingSidebarDraft, hasNestedDraft {
                        SidebarInlineDraftRow(draft: draft, depth: depth + 1, session: session)
                            .id(draft.id)
                    }
                    ForEach(node.children) { child in
                        FileTreeRow(node: child, depth: depth + 1, session: session)
                    }
                }
            }
        } else {
            let tag = session.tag(for: node.url.path)

            if isRenaming {
                inlineRenameRow(isDirectory: false)
            } else {
                Button {
                    let modifiers = NSEvent.modifierFlags
                    session.isSidebarInteractionActive = true
                    session.handleSidebarSelectionClick(for: node, modifiers: modifiers)
                    if !modifiers.contains(.shift) && !modifiers.contains(.option) {
                        session.openFile(node.url, inNewTab: modifiers.contains(.command))
                    }
                } label: {
                    HStack(spacing: 6) {
                        Spacer().frame(width: 10)
                        Text(node.url.deletingPathExtension().lastPathComponent)
                            .font(.system(size: 12.5))
                            .foregroundStyle(isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if tag != .none {
                            Circle()
                                .fill(tag.swiftUIColor)
                                .frame(width: 7, height: 7)
                                .help(tag.displayName)
                        }

                        FileExtensionBadgeView(url: node.url)                    }
                    .padding(.leading, CGFloat(depth) * 14 + 6)
                    .padding(.trailing, 8)
                    .padding(.vertical, 4.5)
                    .background(rowBackground)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(stdPath)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("workspaceWindow"))
                } action: { frame in
                    rowWindowFrame = frame
                }
                .accessibilityLabel(node.name)
                .modifier(CommandFileHoverPreview(url: node.url))
                .onHover(perform: updateHover)
                .onDrag { NSItemProvider(object: node.url as NSURL) }
                .contextMenu {
                    FileContextMenu(session: session, fileURL: node.url, anchorWindowRect: rowWindowFrame)
                }
            }
        }
    }

    private var rowBackground: some View {
        let isActiveOpenFile = !node.isDirectory
            && session.activeTab.map { URL(fileURLWithPath: $0.filePath).standardizedFileURL.path == stdPath } == true
        let fill: Color = if isSelected {
            session.headerColor.swiftUIColor.opacity(0.20)
        } else if isActiveOpenFile {
            AppSurfaceColors.sidebarButtonHoverFill
        } else if isHovered {
            AppSurfaceColors.sidebarButtonFill
        } else {
            Color.clear
        }
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill)
    }

    @ViewBuilder
    private func inlineRenameRow(isDirectory: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if isDirectory {
                    Image(systemName: session.isFolderExpanded(node.url) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 10)
                } else {
                    Spacer().frame(width: 10)
                }

                InlineRenameTextField(
                    text: $renameText,
                    isDirectory: isDirectory,
                    placeholder: node.name,
                    onCommit: commitRename,
                    onCancel: {
                        renameError = nil
                        session.renamingSidebarPath = nil
                    }
                )
                .frame(height: 22)
                .onChange(of: renameText) { _, _ in
                    renameError = nil
                }
            }
            .padding(.leading, CGFloat(depth) * 14 + 6)
            .padding(.trailing, 6)
            .padding(.vertical, 3)

            if let renameError {
                Text(renameError)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.leading, CGFloat(depth) * 14 + 24)
            }
        }
        .onAppear {
            renameText = node.name
            renameError = nil
        }
        .id(stdPath)
    }

    private func commitRename() {
        switch session.renameSidebarItem(at: node.url, to: renameText) {
        case .success:
            renameError = nil
        case .failure(let error):
            renameError = error.localizedDescription
        }
    }

    private func updateHover(_ hovering: Bool) {
        withAnimation(.easeOut(duration: 0.14)) {
            isHovered = hovering
        }
    }
}

private struct SidebarShortcutMonitor: NSViewRepresentable {
    let session: WorkspaceSessionController

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        context.coordinator.session = session
        context.coordinator.attach(to: nsView.window)
    }

    final class MonitorView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator {
        weak var session: WorkspaceSessionController?
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var monitor: Any?

        init(session: WorkspaceSessionController) {
            self.session = session
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        func attach(to window: NSWindow?) {
            guard let window, observedWindow !== window else { return }
            observedWindow = window
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self,
                          let win = self.observedWindow,
                          event.window === win,
                          let session = self.session,
                          session.uiState.isLeftSidebarVisible,
                          session.visibleSidebarSpace == .directory,
                          !session.isQuickOpenPresented,
                          !session.isWorkspaceSwitcherPresented,
                          !session.isTabSwitcherPresented,
                          session.renamingSidebarPath == nil,
                          session.pendingSidebarDraft == nil,
                          !(win.firstResponder is NSTextView) else {
                        return event
                    }

                    let modifiers = event.modifierFlags
                        .intersection(.deviceIndependentFlagsMask)
                        .intersection([.command, .option, .control, .shift])

                    let selectedURLs = session.visibleSidebarNodePaths()
                        .filter { session.selectedSidebarPaths.contains($0) }
                        .map { URL(fileURLWithPath: $0) }

                    // Ctrl+Cmd+N: New Folder in workspace root (or selected folder)
                    if modifiers == [.control, .command],
                       event.charactersIgnoringModifiers?.lowercased() == "n",
                       session.activeGroup == nil {
                        let parent = selectedURLs.first(where: {
                            var isDir: ObjCBool = false
                            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
                        }) ?? session.workspace.rootURL
                        if let parent {
                            session.pendingSidebarDraft = SidebarDraftRequest(kind: .folder, parentDirectoryURL: parent)
                            return nil
                        }
                    }

                    guard !selectedURLs.isEmpty || (session.isSidebarInteractionActive && modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "v") else {
                        return event
                    }

                    // Return (keyCode 36): inline rename single selected row when sidebar was interacted with
                    if modifiers.isEmpty && event.keyCode == 36 && session.isSidebarInteractionActive && selectedURLs.count == 1 {
                        session.renamingSidebarPath = selectedURLs[0].standardizedFileURL.path
                        return nil
                    }

                    // Cmd+Backspace (keyCode 51): Move to Trash
                    if modifiers == .command && event.keyCode == 51 && !selectedURLs.isEmpty {
                        session.trashSidebarItems(selectedURLs)
                        return nil
                    }

                    // Cmd+D: Duplicate
                    if modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == "d" && !selectedURLs.isEmpty {
                        session.duplicateSidebarItems(selectedURLs)
                        return nil
                    }

                    // Opt+Cmd+C: Copy Path
                    if modifiers == [.option, .command] && event.charactersIgnoringModifiers?.lowercased() == "c" && !selectedURLs.isEmpty {
                        FilePasteboardHelper.copyStrings(selectedURLs.map { $0.standardizedFileURL.path })
                        session.showStatus("Copied path")
                        return nil
                    }

                    // Opt+Cmd+R: Reveal in Finder
                    if modifiers == [.option, .command] && event.charactersIgnoringModifiers?.lowercased() == "r" && !selectedURLs.isEmpty {
                        NSWorkspace.shared.activateFileViewerSelecting(selectedURLs)
                        return nil
                    }

                    // Cmd+C / Cmd+V when sidebar is active and PDF doesn't hold a text selection
                    if session.isSidebarInteractionActive && session.activePDFSelection == nil && modifiers == .command {
                        let ch = event.charactersIgnoringModifiers?.lowercased()
                        if ch == "c", !selectedURLs.isEmpty {
                            FilePasteboardHelper.copyFiles(selectedURLs)
                            session.showStatus("Copied \(selectedURLs.count == 1 ? selectedURLs[0].lastPathComponent : "\(selectedURLs.count) items")")
                            return nil
                        }
                        if ch == "v", FilePasteboardHelper.hasFileURLsOnPasteboard {
                            let targetDir: URL? = if let first = selectedURLs.first {
                                {
                                    var isDir: ObjCBool = false
                                    let exists = FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
                                    return (exists && isDir.boolValue) ? first : first.deletingLastPathComponent()
                                }()
                            } else {
                                session.workspace.rootURL
                            }
                            if let targetDir {
                                session.pasteSidebarItems(into: targetDir)
                                return nil
                            }
                        }
                    }

                    return event
                }
            }
        }
    }
}

@MainActor
enum WorkspaceFileDrop {
    static func accept(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController,
        folder: URL? = nil, openInTab: Bool = false
    ) -> Bool {
        let workspaceID = session.workspace.id
        let workspaceRoot = session.workspace.rootURL
        let groupID = session.activeGroup?.id
        let type = UTType.fileURL.identifier
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                let errorDescription = error?.localizedDescription
                Task { @MainActor in
                    guard session.workspace.id == workspaceID,
                          session.workspace.rootURL == workspaceRoot,
                          session.activeGroup?.id == groupID else { return }
                    if let url {
                        session.receiveDroppedFile(url, into: folder, openInTab: openInTab)
                    } else {
                        session.showStatus(errorDescription ?? "Could not read the dropped file.", duration: 6)
                    }
                }
            }
        }
        return !fileProviders.isEmpty
    }
}

private struct FolderDropTarget: ViewModifier {
    let session: WorkspaceSessionController
    let folder: URL?
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let folder, session.workspace.rootURL != nil, session.activeGroup == nil {
            content
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $targeted) {
                    WorkspaceFileDrop.accept($0, in: session, folder: folder)
                }
                .overlay {
                    if targeted { SidebarDropBorder() }
                }
        } else {
            content
        }
    }
}

private struct SidebarDropBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { timeline in
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(reduceMotion || Int(timeline.date.timeIntervalSinceReferenceDate / 0.35).isMultiple(of: 2) ? 1 : 0.28)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TableOfSectionsSpaceView: View {
    @Bindable var session: WorkspaceSessionController
    @State private var collapsedSectionIDsByTab: [UUID: Set<String>] = [:]

    private struct SectionNode: Identifiable {
        let id: String
        let title: String
        let level: Int
        let pageIndex: Int?
        let chapterIndex: Int?
        var children: [SectionNode] = []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let activeTab = session.activeTab
            let roots = activeTab.map { buildSectionTree(for: $0) } ?? []
            let hasNestedBranches = roots.contains(where: { !$0.children.isEmpty })

            HStack {
                Label("Table of Sections", systemImage: "pin")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if let activeTab, hasNestedBranches {
                    let branchIDs = collectBranchIDs(roots)
                    let collapsed = collapsedSectionIDsByTab[activeTab.id] ?? []
                    let allCollapsed = !branchIDs.isEmpty && branchIDs.isSubset(of: collapsed)
                    Button {
                        if allCollapsed {
                            collapsedSectionIDsByTab[activeTab.id] = []
                        } else {
                            collapsedSectionIDsByTab[activeTab.id] = branchIDs
                        }
                    } label: {
                        Image(systemName: allCollapsed ? "chevron.down.square" : "chevron.up.square")
                            .font(.system(size: 11))
                            .foregroundStyle(AppSurfaceColors.sidebarLabel)
                            .frame(width: 20, height: 20, alignment: .center)
                    }
                    .buttonStyle(.borderless)
                    .help(allCollapsed ? "Expand All Sections" : "Collapse All Sections")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            if let tab = activeTab {
                if roots.isEmpty {
                    ContentUnavailableView(
                        "No Sections",
                        systemImage: "pin",
                        description: Text("Headings, PDF outline items, or EPUB chapters appear here.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(roots) { node in
                                sectionRowTree(node: node, depth: 0, in: tab)
                            }
                        }
                        .padding(6)
                        .persistVerticalScrollOffset(
                            contextKey: "left:\(session.workspace.id.uuidString):outline:\(tab.id.uuidString)",
                            storedOffsetY: session.uiState.leftScrollOffsetY,
                            onScrollOffsetChanged: { session.updateLeftSidebarScrollOffset($0) }
                        )
                    }
                }
            } else {
                ContentUnavailableView(
                    "Nothing Open",
                    systemImage: "pin",
                    description: Text("Open a PDF, Markdown note, or EPUB to browse its sections.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func isCollapsed(_ sectionID: String, in tabID: UUID) -> Bool {
        collapsedSectionIDsByTab[tabID]?.contains(sectionID) ?? false
    }

    private func toggleCollapsed(_ sectionID: String, in tabID: UUID) {
        var set = collapsedSectionIDsByTab[tabID] ?? []
        if set.contains(sectionID) {
            set.remove(sectionID)
        } else {
            set.insert(sectionID)
        }
        collapsedSectionIDsByTab[tabID] = set
    }

    private func sectionRowTree(node: SectionNode, depth: Int, in tab: TabState) -> AnyView {
        let hasChildren = !node.children.isEmpty
        let collapsed = isCollapsed(node.id, in: tab.id)

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if depth > 0 {
                        Spacer().frame(width: CGFloat(min(depth, 5) * 12))
                    }
                    if hasChildren {
                        Button {
                            toggleCollapsed(node.id, in: tab.id)
                        } label: {
                            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                                .frame(width: 14, height: 18, alignment: .center)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 14)
                    }

                    Button {
                        jump(to: node, in: tab)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: depth == 0 ? "pin.fill" : "circle.fill")
                                .font(.system(size: depth == 0 ? 8.5 : 4.5))
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                            Text(node.title)
                                .font(.system(size: 12, weight: depth == 0 ? .medium : .regular))
                                .lineLimit(1)
                            Spacer()
                            if let pageIndex = node.pageIndex {
                                Text("p.\(pageIndex + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

                if hasChildren && !collapsed {
                    ForEach(node.children) { child in
                        sectionRowTree(node: child, depth: depth + 1, in: tab)
                    }
                }
            }
        )
    }

    private func collectBranchIDs(_ nodes: [SectionNode]) -> Set<String> {
        var ids: Set<String> = []
        for node in nodes where !node.children.isEmpty {
            ids.insert(node.id)
            ids.formUnion(collectBranchIDs(node.children))
        }
        return ids
    }

    private func buildSectionTree(for tab: TabState) -> [SectionNode] {
        switch tab.kind {
        case .pdf:
            guard let doc = session.pdfDocuments[tab.id] else { return [] }
            if let root = doc.outlineRoot, root.numberOfChildren > 0 {
                func buildChildren(from outline: PDFOutline, prefix: String, level: Int) -> [SectionNode] {
                    var result: [SectionNode] = []
                    for i in 0..<outline.numberOfChildren {
                        guard let child = outline.child(at: i) else { continue }
                        let pageIdx = child.destination?.page.map { doc.index(for: $0) }
                        let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let nodePrefix = "\(prefix)/\(i)"
                        let nested = buildChildren(from: child, prefix: nodePrefix, level: level + 1)
                        if !label.isEmpty {
                            result.append(SectionNode(
                                id: "\(nodePrefix):\(label)",
                                title: label,
                                level: level,
                                pageIndex: pageIdx,
                                chapterIndex: nil,
                                children: nested
                            ))
                        } else {
                            result.append(contentsOf: nested)
                        }
                    }
                    return result
                }
                let outlineNodes = buildChildren(from: root, prefix: "pdf", level: 0)
                if !outlineNodes.isEmpty { return outlineNodes }
            }
            return (0..<doc.pageCount).map { idx in
                SectionNode(id: "page-\(idx)", title: "Page \(idx + 1)", level: 0, pageIndex: idx, chapterIndex: nil)
            }

        case .markdown:
            let text = session.markdownTexts[tab.id] ?? ""
            var flatHeadings: [(index: Int, level: Int, title: String)] = []
            for (lineIndex, line) in text.components(separatedBy: .newlines).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") {
                    let hashes = trimmed.prefix(while: { $0 == "#" })
                    let level = max(1, min(6, hashes.count))
                    let title = String(trimmed.dropFirst(hashes.count)).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty {
                        flatHeadings.append((lineIndex, level, title))
                    }
                }
            }
            return buildMarkdownHeadingTree(flatHeadings)

        case .epub:
            guard let epub = session.epubDocuments[tab.id] else { return [] }
            return epub.chapters.enumerated().map { idx, ch in
                SectionNode(id: "epub-\(idx):\(ch.title)", title: ch.title, level: 0, pageIndex: nil, chapterIndex: idx)
            }

        case .image, .graph, .unsupported:
            return []
        }
    }

    private func buildMarkdownHeadingTree(_ headings: [(index: Int, level: Int, title: String)]) -> [SectionNode] {
        // Recursive construction using slice ranges keeps tree building immutable and clean.
        func buildRange(_ start: Int, _ end: Int, minLevel: Int) -> [SectionNode] {
            var nodes: [SectionNode] = []
            var i = start
            while i < end {
                let current = headings[i]
                var childEnd = i + 1
                while childEnd < end, headings[childEnd].level > current.level {
                    childEnd += 1
                }
                let children = buildRange(i + 1, childEnd, minLevel: current.level + 1)
                nodes.append(SectionNode(
                    id: "md-\(current.index):\(current.level):\(current.title)",
                    title: current.title,
                    level: current.level,
                    pageIndex: nil,
                    chapterIndex: nil,
                    children: children
                ))
                i = childEnd
            }
            return nodes
        }
        return buildRange(0, headings.count, minLevel: 1)
    }

    private func jump(to item: SectionNode, in tab: TabState) {
        if let pageIndex = item.pageIndex, let idx = session.tabs.firstIndex(where: { $0.id == tab.id }) {
            if session.activeFreeTextSession?.tabID == tab.id {
                session.finishFreeTextEditing()
            }
            session.updateTabPDFPosition(
                tabID: tab.id,
                pageIndex: pageIndex,
                zoomScale: session.tabs[idx].zoomScale,
                recordHistoryJump: true
            )
        } else if let chapterIndex = item.chapterIndex {
            session.setEPUBChapter(chapterIndex, for: tab.id)
        } else if tab.kind == .markdown, let textView = session.markdownController(for: tab.id).textView {
            let nsString = textView.string as NSString
            let range = nsString.range(of: item.title)
            if range.location != NSNotFound {
                session.jumpToMarkdownLocation(range.location, in: tab.id)
            }
        }
    }
}

struct VerticalTabsSpaceView: View {
    private static let headerHeight: CGFloat = 36
    private static let rowHeight: CGFloat = 38
    private static let rowSpacing: CGFloat = 2
    private static let listPadding: CGFloat = 6
    private static let footerHeight: CGFloat = 32

    @Bindable var session: WorkspaceSessionController
    let availableHeight: CGFloat
    @State private var hoveredTabID: UUID?
    @State private var currentPage = 0

    static func rowsPerPage(availableHeight: CGFloat, tabCount: Int) -> Int {
        let rowStride = rowHeight + rowSpacing
        let listHeight = availableHeight - headerHeight - 1 - 2 * listPadding + rowSpacing
        let visibleRows = max(1, Int(listHeight / rowStride))
        if tabCount <= visibleRows { return visibleRows }
        // Make room for the page controls only when the full list cannot fit.
        return max(1, Int((listHeight - footerHeight) / rowStride))
    }

    var body: some View {
        let rowsPerPage = Self.rowsPerPage(availableHeight: availableHeight, tabCount: session.tabs.count)
        let pageCount = max(1, (session.tabs.count + rowsPerPage - 1) / rowsPerPage)
        let page = min(currentPage, pageCount - 1)
        let start = page * rowsPerPage
        let end = min(start + rowsPerPage, session.tabs.count)
        let fullPageHeight = CGFloat(rowsPerPage) * (Self.rowHeight + Self.rowSpacing)
            - Self.rowSpacing + 2 * Self.listPadding
        let activePage = session.tabs.firstIndex { $0.id == session.uiState.activeTabID }
            .map { $0 / rowsPerPage }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Open Tabs", systemImage: "rectangle.stack")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.activeGroup == nil {
                    Button {
                        session.requestNewGroup()
                    } label: {
                        Image(systemName: "t.square")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20, alignment: .center)
                    }
                    .buttonStyle(.borderless)
                    .help("New Group")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Self.headerHeight)

            Divider().opacity(0.45).frame(height: 1)

            if session.tabs.isEmpty {
                ContentUnavailableView(
                    "No Open Tabs",
                    systemImage: "rectangle.stack",
                    description: Text("Open files from the workspace or press ⌘T to start.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(Array(zip(start..<end, session.tabs[start..<end])), id: \.1.id) { index, tab in
                        verticalTabRow(tab: tab, index: index)
                    }
                }
                .padding(Self.listPadding)
                .frame(height: pageCount > 1 ? fullPageHeight : nil, alignment: .top)

                if pageCount > 1 {
                    pageControls(page: page, pageCount: pageCount)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: !session.tabs.isEmpty)
        .onChange(of: pageCount) { _, count in
            currentPage = min(currentPage, count - 1)
        }
        .onChange(of: activePage, initial: true) { _, activePage in
            if let activePage { currentPage = activePage }
        }
    }

    private func pageControls(page: Int, pageCount: Int) -> some View {
        HStack {
            Button("Previous Page", systemImage: "chevron.left") {
                currentPage = page - 1
            }
            .disabled(page == 0)
            Spacer()
            Text("\(page + 1) of \(pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button("Next Page", systemImage: "chevron.right") {
                currentPage = page + 1
            }
            .disabled(page + 1 == pageCount)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: Self.footerHeight)
    }

    private func verticalTabRow(tab: TabState, index: Int) -> some View {
        let isDirty = session.markdownDirtyTabs.contains(tab.id) || session.pdfDirtyTabs.contains(tab.id)
        let isHovered = hoveredTabID == tab.id
        let tag = session.tag(for: tab.filePath)

        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text((tab.title as NSString).deletingPathExtension)
                        .font(.system(size: 12.5))
                        .foregroundStyle(isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                        .lineLimit(1)
                    if isDirty {
                        Circle()
                            .fill(session.headerColor.swiftUIColor)
                            .frame(width: 5, height: 5)
                    }
                }
                Text(tab.fileURL.deletingLastPathComponent().lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if tab.splitGroupID != nil {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .help("Part of a split group")
            }
            if tag != .none {
                Circle()
                    .fill(tag.swiftUIColor)
                    .frame(width: 7, height: 7)
                    .help(tag.displayName)
            }

            FileExtensionBadgeView(url: tab.fileURL)
            if index < 9 && !isHovered {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.quaternary)
            }

            if isHovered {
                Button {
                    session.requestCloseTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Tab (⌘W)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? AppSurfaceColors.sidebarButtonFill : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                if hovering || hoveredTabID == tab.id {
                    hoveredTabID = hovering ? tab.id : nil
                }
            }
        }
        .onTapGesture {
            session.selectTab(tab.id)
        }
        .onDrag { TabReorderDrag.provider(for: tab.id, in: session.tabDragSessionID) }
        .modifier(TabReorderDropTarget(tab: tab, session: session, axis: .vertical))
        .contextMenu {
            TabContextMenu(session: session, tab: tab)
        }
    }
}
