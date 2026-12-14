import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Space 2: PDF Pages Grid View (Identity-Based Operations + Drag & Drop Merge/Reorder)

private struct IndexedGalleryPage: Identifiable {
    let page: PDFPage
    let index: Int
    var id: ObjectIdentifier { ObjectIdentifier(page) }
}

struct PDFPagesGridSpaceView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var draggedPage: PDFPage?
    @State private var dropGapIndex: Int?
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
                let indexedPages: [IndexedGalleryPage] = (0..<doc.pageCount).compactMap { idx in
                    doc.page(at: idx).map { IndexedGalleryPage(page: $0, index: idx) }
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                        ForEach(indexedPages) { entry in
                            pageGridCard(tab: tab, doc: doc, entry: entry)
                        }
                    }
                    .padding(10)

                    // Bottom drop target to append another PDF
                    dropAppendZone(doc: doc, tabID: tab.id)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropZoneTargeted) { providers in
                    // Empty gallery drop appends at the end
                    handleExternalPDFDrop(providers: providers, insertAt: dropGapIndex ?? doc.pageCount, tabID: tab.id)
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

    private func pageGridCard(tab: TabState, doc: PDFDocument, entry: IndexedGalleryPage) -> some View {
        let index = entry.index
        let page = entry.page
        let isCurrent = tab.pdfPageIndex == index
        let isSelected = session.isGalleryPageSelected(page, in: tab.id, document: doc)
        let showsBeforeIndicator = dropGapIndex == index
        let showsAfterIndicator = dropGapIndex == index + 1
        let thumb = coordinator.pdfEngine.thumbnail(for: page, in: doc, size: CGSize(width: 110, height: 145))

        return Button {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            session.selectGalleryPage(
                page,
                in: tab.id,
                extending: flags.contains(.command),
                rangeToAnchor: flags.contains(.shift),
                document: doc
            )
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(
                                isSelected
                                    ? session.workspace.color.swiftUIColor
                                    : (isCurrent ? session.workspace.color.swiftUIColor.opacity(0.6) : Color.primary.opacity(0.12)),
                                lineWidth: isSelected ? 2 : 1
                            )
                    )

                Text(page.label ?? "Page \(index + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
            }
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? session.workspace.color.swiftUIColor.opacity(0.16) : Color.clear)
            )
            .overlay(alignment: .leading) {
                if showsBeforeIndicator {
                    insertionBar
                }
            }
            .overlay(alignment: .trailing) {
                if showsAfterIndicator {
                    insertionBar
                }
            }
        }
        .buttonStyle(.plain)
        .onDrag {
            draggedPage = page
            return NSItemProvider(object: "previewpp-page:\(index)" as NSString)
        }
        .onDrop(of: [.fileURL, .plainText], delegate: GalleryPageDropDelegate(
            targetIndex: index,
            pageCount: doc.pageCount,
            cardWidth: 100,
            dropGapIndex: $dropGapIndex,
            onPerform: { info, resolvedGap in
                handleCardDrop(providers: info.itemProviders(for: [.fileURL, .plainText]), insertAt: resolvedGap, reorderTargetIndex: index, doc: doc, tabID: tab.id)
            }
        ))
        .contextMenu {
            let targets = session.actionTargetPages(for: page, in: tab.id, document: doc)
            let plural = targets.count > 1 ? " \(targets.count) Pages" : " Page"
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
            Button("Rotate\(targets.count > 1 ? " \(targets.count) Pages" : "") Left") {
                session.rotatePDFPages(targets, by: -90, in: tab.id)
            }
            Button("Rotate\(targets.count > 1 ? " \(targets.count) Pages" : "") Right") {
                session.rotatePDFPages(targets, by: 90, in: tab.id)
            }
            Button("Duplicate\(plural)") {
                session.duplicatePDFPages(targets, in: tab.id)
            }
            Button("Extract\(plural)…") {
                session.extractPDFPages(targets, from: tab.id)
            }
            if doc.pageCount - targets.count >= 1 {
                Divider()
                Button("Delete\(plural)", role: .destructive) {
                    session.deletePDFPages(targets, in: tab.id)
                }
            }
        }
    }

    private var insertionBar: some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 3, height: 108)
            .padding(.horizontal, -4)
    }

    private func dropAppendZone(doc: PDFDocument, tabID: UUID) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "plus.rectangle.on.rectangle")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
            Text("Drop PDF(s) here to copy & merge pages")
                .font(.caption2)
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    style: StrokeStyle(lineWidth: isDropZoneTargeted ? 2 : 1, dash: [4, 3])
                )
                .foregroundStyle(isDropZoneTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropZoneTargeted) { providers in
            handleExternalPDFDrop(providers: providers, insertAt: doc.pageCount, tabID: tabID)
        }
    }

    private func handleCardDrop(
        providers: [NSItemProvider],
        insertAt: Int,
        reorderTargetIndex: Int,
        doc: PDFDocument,
        tabID: UUID
    ) -> Bool {
        dropGapIndex = nil
        if let sourcePage = draggedPage {
            draggedPage = nil
            let sourceIdx = doc.index(for: sourcePage)
            if sourceIdx != NSNotFound, sourceIdx != reorderTargetIndex {
                session.movePDFPage(sourcePage, to: reorderTargetIndex, in: tabID)
                return true
            }
        }
        return handleExternalPDFDrop(providers: providers, insertAt: insertAt, tabID: tabID)
    }

    private func handleExternalPDFDrop(providers: [NSItemProvider], insertAt: Int, tabID: UUID) -> Bool {
        dropGapIndex = nil
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let collected = DropURLCollector()

        for (idx, provider) in fileProviders.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let resolved: URL? = if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    item as? URL
                }
                if let resolved {
                    collected.set(resolved, at: idx)
                }
            }
        }

        group.notify(queue: .main) {
            let ordered = collected.ordered(count: fileProviders.count)
            guard !ordered.isEmpty else { return }
            session.slideInPDFs(from: ordered, at: insertAt, tabID: tabID)
        }
        return true
    }
}

private final class DropURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [Int: URL] = [:]

    func set(_ url: URL, at index: Int) {
        lock.withLock { entries[index] = url }
    }

    func ordered(count: Int) -> [URL] {
        lock.withLock { (0..<count).compactMap { entries[$0] } }
    }
}

private struct GalleryPageDropDelegate: DropDelegate {
    let targetIndex: Int
    let pageCount: Int
    let cardWidth: CGFloat
    @Binding var dropGapIndex: Int?
    let onPerform: (DropInfo, Int) -> Bool

    private func gapIndex(for info: DropInfo) -> Int {
        info.location.x < cardWidth * 0.5 ? targetIndex : min(pageCount, targetIndex + 1)
    }

    func dropEntered(info: DropInfo) {
        dropGapIndex = gapIndex(for: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropGapIndex = gapIndex(for: info)
        let isFileDrag = info.hasItemsConforming(to: [.fileURL])
        return DropProposal(operation: isFileDrag ? .copy : .move)
    }

    func dropExited(info: DropInfo) {
        if dropGapIndex == targetIndex || dropGapIndex == targetIndex + 1 {
            dropGapIndex = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let gap = gapIndex(for: info)
        dropGapIndex = nil
        return onPerform(info, gap)
    }
}
