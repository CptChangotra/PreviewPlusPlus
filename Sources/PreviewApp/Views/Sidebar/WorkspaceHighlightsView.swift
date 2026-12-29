import AppKit
import PreviewCore
import SwiftUI

/// Chooses between the open file and every file in the window's scope.
struct HighlightsScopePicker: View {
    let session: WorkspaceSessionController
    let model: WorkspaceHighlightsModel

    private var wideScope: String {
        if session.activeGroup != nil { return "Group" }
        return session.workspace.rootURL == nil ? "Open Tabs" : "Workspace"
    }

    var body: some View {
        HStack(spacing: 4) {
            ChromeButton(title: "This File", symbol: "doc.text", isSelected: !model.isWorkspaceScope) {
                model.isWorkspaceScope = false
            }
            ChromeButton(title: wideScope, symbol: "square.stack", isSelected: model.isWorkspaceScope) {
                model.isWorkspaceScope = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show highlights and notes from")
        .padding(.horizontal, 12)
        .padding(.top, 9)
    }
}

/// Highlights and notes from every PDF and EPUB in the workspace, grouped by file.
struct WorkspaceHighlightsView: View {
    let session: WorkspaceSessionController
    @Bindable var model: WorkspaceHighlightsModel

    @AppStorage("sidebarShowBookmarks") private var showBookmarks = true
    @AppStorage("sidebarShowHighlights") private var showHighlights = true
    @AppStorage("sidebarShowNotes") private var showNotes = true
    @AppStorage("sidebarShowTextBoxes") private var showTextBoxes = true

    private var filter: WorkspaceHighlightsModel.Filter {
        var categories: Set<WorkspaceHighlight.Category> = []
        if showBookmarks { categories.insert(.bookmark) }
        if showHighlights { categories.insert(.markup) }
        if showNotes { categories.insert(.note) }
        if showTextBoxes { categories.insert(.textBox) }
        return .init(query: model.query, categories: categories, revision: model.revision)
    }

    var body: some View {
        let filter = filter
        VStack(alignment: .leading, spacing: 0) {
            header
            searchField
            Divider().opacity(0.45)
            if model.visible.isEmpty {
                emptyState(filter).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
            if model.skippedCount + model.offloadedCount > 0 {
                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: 3) {
                    if model.offloadedCount > 0 {
                        Text(model.offloadedCount == 1
                            ? "Skipped 1 file that isn’t downloaded"
                            : "Skipped \(model.offloadedCount) files that aren’t downloaded")
                    }
                    if model.skippedCount > 0 {
                        Text(model.skippedCount == 1
                            ? "Skipped 1 locked or unreadable file"
                            : "Skipped \(model.skippedCount) locked or unreadable files")
                    }
                }
                .font(.caption2)
                .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
        .background { ScanTrigger(session: session) }
        .task(id: filter) { await session.filterWorkspaceHighlights(filter) }
    }

    private var header: some View {
        HStack {
            Text("Highlights & Notes")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
            Spacer()
            if model.isScanning {
                ProgressView().controlSize(.mini).accessibilityLabel("Reading files")
            }
            Group {
                if model.selection.isEmpty {
                    Text("\(model.visibleCount)")
                } else {
                    Text("\(model.selection.count) selected")
                    Button("Clear") { model.selection = [] }
                        .buttonStyle(.borderless)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(AppSurfaceColors.sidebarMetadata)
            Button {
                let selection = model.selection
                Task { await session.copyWorkspaceHighlights(selection.isEmpty ? nil : selection) }
            } label: {
                Label(model.selection.isEmpty
                    ? "Copy Visible Highlights and Notes as Markdown"
                    : "Copy Selected Highlights and Notes as Markdown", systemImage: "doc.on.doc")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .disabled(!model.visible.contains { $0.canCopy && $0.highlights.contains { !model.selection.isEmpty || $0.category != .bookmark } })
            .help(model.selection.isEmpty
                ? "Copy visible highlights and notes with sources. ⌘-click entries to copy only those."
                : "Copy selected highlights and notes with sources")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Search highlights and notes…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .padding(.horizontal, 10)
        .padding(.bottom, 9)
    }

    @ViewBuilder
    private func emptyState(_ filter: WorkspaceHighlightsModel.Filter) -> some View {
        if model.isScanning || model.appliedFilter != filter {
            // The header already shows progress.
            Color.clear
        } else if model.files.isEmpty {
            ContentUnavailableView(
                "No Highlights or Notes",
                systemImage: "brain",
                description: Text("Bookmarks, highlights, notes, and text boxes from the PDFs and EPUBs here will appear in this list.")
            )
        } else if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView(
                "Highlights and Notes Are Hidden",
                systemImage: "brain",
                description: Text("Choose what to show under Left Pane Contents in Settings.")
            )
        } else {
            ContentUnavailableView.search(text: model.query)
        }
    }

    private var list: some View {
        SidebarKeyList(session: session, ids: model.visible.flatMap { $0.highlights.map(\.id) }, onOpen: { id in
            for file in model.visible {
                if let highlight = file.highlights.first(where: { $0.id == id }) {
                    return session.openWorkspaceHighlight(highlight, in: file)
                }
            }
        }) { cursor in
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(model.visible) { file in
                    fileHeader(file)
                    ForEach(file.highlights) { highlight in
                        row(highlight, in: file)
                            .background(SidebarCursor(isShown: cursor == highlight.id, color: session.headerColor.swiftUIColor))
                    }
                }
            }
            .padding(10)
        }
    }

    private func fileHeader(_ file: WorkspaceHighlightFile) -> some View {
        HStack(spacing: 6) {
            FileTypeIconView(kind: file.source.kind, url: file.source.url, size: 13)
            Text(file.source.url.lastPathComponent)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text("\(file.highlights.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(AppSurfaceColors.sidebarMetadata)
        }
        .padding(.horizontal, 2)
        .padding(.top, 6)
        .help(file.source.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func toggle(_ highlight: WorkspaceHighlight) {
        if model.selection.remove(highlight.id) == nil { model.selection.insert(highlight.id) }
    }

    private func row(_ highlight: WorkspaceHighlight, in file: WorkspaceHighlightFile) -> some View {
        let isSelected = model.selection.contains(highlight.id)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button {
            if NSEvent.modifierFlags.contains(.command) {
                toggle(highlight)
            } else {
                session.openWorkspaceHighlight(highlight, in: file)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle().fill(highlight.color).frame(width: 7, height: 7)
                    Image(systemName: highlight.symbolName).font(.system(size: 10.5))
                    Text(highlight.label).font(.system(size: 10.5, weight: .semibold))
                    Spacer()
                    Text(highlight.place)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
                Text(highlight.excerpt)
                    .font(.system(size: 12))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(AppSurfaceColors.sidebarLabel)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(AppSurfaceColors.sidebarButtonFill))
            .overlay {
                if isSelected { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Open") { session.openWorkspaceHighlight(highlight, in: file) }
            Button(isSelected ? "Deselect" : "Select") { toggle(highlight) }
            if file.canCopy {
                Divider()
                Button("Copy with Source") { Task { await session.copyWorkspaceHighlights([highlight.id]) } }
                if isSelected, model.selection.count > 1 {
                    Button("Copy \(model.selection.count) Selected with Sources") {
                        let selection = model.selection
                        Task { await session.copyWorkspaceHighlights(selection) }
                    }
                }
            }
        }
    }
}

/// Turning a page changes the session's tabs. Watching them here keeps that from redrawing the list.
private struct ScanTrigger: View {
    let session: WorkspaceSessionController

    var body: some View {
        let scan = session.workspaceHighlightScan
        Color.clear.task(id: scan) { await session.scanWorkspaceHighlights(scan) }
    }
}

private extension WorkspaceHighlight {
    var place: String {
        switch location {
        case .page(let page): "p.\(page + 1)"
        case .chapter(let chapter, _): "Ch. \(chapter + 1)"
        case .line, .file: ""
        }
    }
}
