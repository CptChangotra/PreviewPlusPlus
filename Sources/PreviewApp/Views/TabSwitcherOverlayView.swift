import AppKit
import PDFKit
import PreviewCore
import PreviewEPUB
import SwiftUI

/// Window-scoped `Ctrl + Tab` MRU switcher HUD with a live document preview pane.
struct TabSwitcherOverlayView: View {
    @Bindable var session: WorkspaceSessionController

    // Only the highlighted preview is visible. Cycling through tabs shouldn't retain every bitmap.
    @State private var preview: (id: UUID, image: NSImage, pageCount: Int?)?

    private var tabs: [TabState] {
        session.orderedTabsForSwitcher
    }

    private var selectedTab: TabState? {
        if let selectedID = session.tabSwitcherSelectedID,
           let match = tabs.first(where: { $0.id == selectedID }) {
            return match
        }
        return tabs.first
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture {
                    session.cancelTabSwitcher()
                }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    tabListColumn
                        .frame(width: 250)

                    Divider().opacity(0.45)

                    if let tab = selectedTab {
                        previewColumn(for: tab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView("No Tabs", systemImage: "rectangle.stack")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 330)

                Divider().opacity(0.45)

                HStack(spacing: 16) {
                    hintPill(keys: "⌃Tab", label: "Next")
                    hintPill(keys: "⌃⇧Tab", label: "Previous")
                    hintPill(keys: "Release ⌃", label: "Open")
                    Spacer()
                    hintPill(keys: "Esc", label: "Cancel")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.03))
            }
            .frame(width: 680)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.32), radius: 24, y: 12)
        }
        .task(id: selectedTab?.id) {
            guard let tab = selectedTab, preview?.id != tab.id else { return }
            preview = nil
            // Skip rendering tabs the user only crosses during a quick Ctrl-Tab sequence.
            guard tab.kind == .pdf || tab.kind == .image else { return }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            await loadPreview(for: tab)
        }
    }

    private var tabListColumn: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(tabs) { tab in
                        let isSelected = tab.id == selectedTab?.id
                        let isActive = tab.id == session.uiState.activeTabID
                        let isDirty = session.markdownDirtyTabs.contains(tab.id) || session.pdfDirtyTabs.contains(tab.id)
                        Button {
                            session.tabSwitcherSelectedID = tab.id
                            session.commitTabSwitcherSelection()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: tab.kind.systemImage)
                                    .font(.system(size: 12))
                                    .foregroundStyle(isSelected ? session.headerColor.swiftUIColor : .secondary)
                                    .frame(width: 16)

                                VStack(alignment: .leading, spacing: 1.5) {
                                    HStack(spacing: 4) {
                                        Text(tab.title)
                                            .font(.system(size: 12.5, weight: isSelected || isActive ? .semibold : .medium))
                                            .lineLimit(1)
                                        if isDirty {
                                            Circle()
                                                .fill(session.headerColor.swiftUIColor)
                                                .frame(width: 5, height: 5)
                                        }
                                    }
                                    Text(tab.fileURL.deletingLastPathComponent().lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()
                                if tab.splitGroupID != nil {
                                    Image(systemName: "rectangle.split.2x1")
                                        .foregroundStyle(.tertiary)
                                        .help("Part of a split group")
                                }
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.secondary)
                                        .help("Active tab")
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? session.headerColor.swiftUIColor.opacity(0.20) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isSelected ? session.headerColor.swiftUIColor.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(tab.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: session.tabSwitcherSelectedID) { _, newID in
                if let newID {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func previewColumn(for tab: TabState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: tab.kind.systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(tab.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if tab.kind == .pdf, let preview, preview.id == tab.id, let count = preview.pageCount {
                    Text("Page \(tab.pdfPageIndex + 1) of \(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.35)

            ZStack {
                switch tab.kind {
                case .pdf:
                    if let preview, preview.id == tab.id {
                        Image(nsImage: preview.image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
                            .padding(14)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }

                case .markdown, .text, .json:
                    let excerpt = session.markdownExcerpt(for: tab)
                    let emptyLabel = tab.kind == .json ? "(Empty JSON file)" : (tab.kind == .text ? "(Empty text file)" : "(Empty Markdown note)")
                    ScrollView {
                        Text(excerpt.isEmpty ? emptyLabel : excerpt)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(excerpt.isEmpty ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    }
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(12)

                case .image:
                    if let preview, preview.id == tab.id {
                        Image(nsImage: preview.image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(14)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }

                case .epub:
                    VStack(spacing: 8) {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(session.headerColor.swiftUIColor)
                        Text(session.epubDocuments[tab.id]?.title ?? tab.title)
                            .font(.headline)
                        if let doc = session.epubDocuments[tab.id] {
                            let idx = session.epubChapterIndices[tab.id, default: 0]
                            if doc.chapters.indices.contains(idx) {
                                Text("Chapter \(idx + 1) of \(doc.chapters.count): \(doc.chapters[idx].title)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(20)

                case .graph:
                    VStack(spacing: 10) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("Workspace Graph")
                            .font(.headline)
                    }
                    .padding(20)

                case .unsupported:
                    Text("No preview available")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func hintPill(keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func loadPreview(for tab: TabState) async {
        let url = tab.fileURL
        let image: NSImage?
        var count: Int?
        if tab.kind == .pdf, let doc = session.pdfDocuments[tab.id] {
            count = doc.pageCount
            let index = min(max(0, tab.pdfPageIndex), max(0, doc.pageCount - 1))
            guard let page = doc.page(at: index) else { return }
            image = await session.coordinator.pdfEngine.readerThumbnail(
                for: page, in: doc, size: CGSize(width: 520, height: 640), usesDarkPages: false, box: .mediaBox
            )
        } else {
            let worker = Task.detached(priority: .userInitiated) { () -> (NSImage?, Int?) in
                guard !Task.isCancelled else { return (nil, nil) }
                if tab.kind == .image { return (NSImage(contentsOf: url), nil) }
                guard let doc = PDFDocument(url: url), !Task.isCancelled else { return (nil, nil) }
                let index = min(max(0, tab.pdfPageIndex), max(0, doc.pageCount - 1))
                return (doc.page(at: index)?.thumbnail(of: CGSize(width: 520, height: 640), for: .mediaBox), doc.pageCount)
            }
            (image, count) = await withTaskCancellationHandler {
                await worker.value
            } onCancel: { worker.cancel() }
        }
        guard !Task.isCancelled, let image else { return }
        preview = (tab.id, image, count)
    }
}
