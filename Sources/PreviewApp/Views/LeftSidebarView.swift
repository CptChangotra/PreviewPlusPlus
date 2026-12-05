import PDFKit
import PreviewCore
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

/// Left sidebar (`Cmd+B`) with an Arc-style 3-space bottom switcher:
/// 1. Directory View (dot), 2. PDF Pages Grid with drag-drop (pencil), 3. Highlights & Notes (brain).
struct LeftSidebarView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch session.sidebarSpace {
                case .directory:
                    directorySpaceView
                case .pdfPages:
                    PDFPagesGridSpaceView(session: session)
                case .notes:
                    NotesAndHighlightsSpaceView(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().opacity(0.45)
            bottomSpaceSwitcher
        }
        .frame(minWidth: 220, idealWidth: 250, maxWidth: 325)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    // MARK: - Bottom Arc-Style Space Switcher

    private var bottomSpaceSwitcher: some View {
        HStack(spacing: 14) {
            let isDirectoryActive = session.sidebarSpace == .directory
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    session.sidebarSpace = .directory
                }
            } label: {
                Text("📚")
                    .font(.system(size: 12.5))
                    .opacity(isDirectoryActive ? 1.0 : 0.6)
                    .frame(width: 30, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isDirectoryActive ? session.workspace.color.swiftUIColor.opacity(0.15) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Workspace Directory")

            spaceButton(
                space: .pdfPages,
                icon: "pencil",
                iconSize: 12.5,
                help: "PDF Pages Grid (Drag & Drop)"
            )
            spaceButton(
                space: .notes,
                icon: "brain",
                iconSize: 12.5,
                help: "Highlights & Notes"
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
    }

    private func spaceButton(
        space: SidebarSpace,
        icon: String,
        iconSize: CGFloat,
        help: String
    ) -> some View {
        let isActive = session.sidebarSpace == space
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                session.sidebarSpace = space
            }
        } label: {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)
                .frame(width: 30, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isActive ? session.workspace.color.swiftUIColor.opacity(0.15) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Space 1: Directory View

    private var directorySpaceView: some View {
        VStack(alignment: .leading, spacing: 0) {
            directoryHeaderBar

            tagFilterStrip
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Divider().opacity(0.45)

            if session.activeGroup == nil && session.workspace.rootURL == nil {
                emptyFolderState
            } else if session.fileTree.isEmpty {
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
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(session.fileTree) { node in
                            FileTreeRow(node: node, depth: 0, session: session)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    private var directoryHeaderBar: some View {
        HStack(spacing: 6) {
            Text(session.activeGroup?.name ?? session.workspace.rootURL?.lastPathComponent ?? "Folder")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if session.activeGroup == nil {
                Button {
                    session.isNewGroupSheetPresented = true
                } label: {
                    Image(systemName: "t.square")
                        .font(.system(size: 12))
                        .frame(width: 16, height: 16, alignment: .center)
                }
                .buttonStyle(.borderless)
                .help("New Group")
            } else {
                Button {
                    session.openFilePanel()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.borderless)
                .help("Add File to Group (⌘O)")

                Button {
                    session.exitGroup()
                } label: {
                    Image(systemName: "arrow.uturn.left")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Exit Group")
            }

            Button {
                session.presentNewDocumentPopup()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("New Document (.md or .pdf) (⌘N)")

            Button {
                session.refreshFileTree()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
            .help("Refresh")

            if session.activeGroup == nil {
                Button {
                    session.openFolderPanel()
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help("Select Workspace Vault (⌘⇧O)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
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
                        .fill(isSelected ? (tag?.swiftUIColor.opacity(0.22) ?? Color.primary.opacity(0.10)) : Color.clear)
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
            Text("No Vault Linked")
                .font(.callout.weight(.medium))
            Text("Link a course or project folder to browse PDFs, notes, and images.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Button("Select Vault…") {
                session.openFolderPanel()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    .foregroundStyle(.secondary)
                Spacer()
                if let (_, doc) = session.activePDFDocument() {
                    Text("\(doc.pageCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Button {
                    session.isSlideInSheetPresented = true
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 12))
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
                    .foregroundStyle(isCurrent ? .primary : .secondary)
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
                .foregroundStyle(isDropZoneTargeted ? Color.accentColor : .secondary)
            Text("Drop a PDF here to slide in pages")
                .font(.caption2)
                .foregroundStyle(isDropZoneTargeted ? Color.accentColor : .secondary)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.activeTab?.kind == .markdown ? "Outline & Tasks" : "Highlights & Notes")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.activeTab?.kind == .pdf {
                    Text("\(session.activePDFAnnotations().count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let tab = session.activeTab {
                switch tab.kind {
                case .pdf:
                    let entries = session.activePDFAnnotations()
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
                    if outline.isEmpty {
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
                                                .foregroundStyle(item.isCompleted ? Color.green : .secondary)
                                        } else {
                                            Text("H\(item.level)")
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(session.workspace.color.swiftUIColor)
                                                .frame(width: 18)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 12))
                                            .lineLimit(2)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
                                }
                            }
                            .padding(10)
                        }
                    }

                case .image, .unsupported:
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
    }

    private func pdfAnnotationRow(_ entry: PDFAnnotationEntry) -> some View {
        Button {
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
                        .foregroundStyle(.secondary)
                    Text(entry.kindLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("p.\(entry.pageIndex + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Text(entry.excerpt)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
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

private struct FileTreeRow: View {
    @Environment(AppCoordinator.self) private var coordinator
    let node: FileTreeNode
    let depth: Int
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        if node.isDirectory {
            let isExpanded = session.isFolderExpanded(node.url)
            VStack(alignment: .leading, spacing: 1) {
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        session.toggleFolderExpanded(node.url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 10)
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(session.workspace.color.swiftUIColor)
                        Text(node.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.leading, CGFloat(depth) * 14 + 6)
                    .padding(.trailing, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    ForEach(node.children) { child in
                        FileTreeRow(node: child, depth: depth + 1, session: session)
                    }
                }
            }
        } else {
            let isActive = session.activeTab?.filePath == node.url.path
            let tag = session.tag(for: node.url.path)

            Button {
                session.openFile(node.url)
            } label: {
                HStack(spacing: 6) {
                    Spacer().frame(width: 10)
                    Image(systemName: node.kind.systemImage)
                        .font(.system(size: 12))
                        .foregroundStyle(isActive ? session.workspace.color.swiftUIColor : .secondary)
                    Text(node.name)
                        .font(.system(size: 12.5, weight: isActive ? .medium : .regular))
                        .lineLimit(1)
                    Spacer()
                    if tag != .none {
                        Circle()
                            .fill(tag.swiftUIColor)
                            .frame(width: 7, height: 7)
                            .help(tag.displayName)
                    }
                }
                .padding(.leading, CGFloat(depth) * 14 + 6)
                .padding(.trailing, 8)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? session.workspace.color.swiftUIColor.opacity(0.15) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onDrag {
                NSItemProvider(object: node.url as NSURL)
            }
            .contextMenu {
                Button("Open in Tab") {
                    session.openFile(node.url)
                }
                Button("Open in Split Pane") {
                    session.openFileInSplitPane(node.url)
                }
                if session.activeGroup != nil {
                    Button("Remove from Group") {
                        session.removeFileFromActiveGroup(node.url)
                    }
                } else if !coordinator.groups.isEmpty {
                    Menu("Add to Group") {
                        ForEach(coordinator.groups) { group in
                            Button(group.headerTitle(parentWorkspaceName: session.workspace.name)) {
                                session.addFile(node.url, toGroup: group)
                            }
                        }
                    }
                }
                Divider()
                Menu("Tag") {
                    ForEach(DocumentTag.allCases) { option in
                        Button {
                            session.setTag(option, for: node.url)
                        } label: {
                            Label(option.displayName, systemImage: option.symbolName)
                        }
                    }
                }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([node.url])
                }
            }
        }
    }
}
