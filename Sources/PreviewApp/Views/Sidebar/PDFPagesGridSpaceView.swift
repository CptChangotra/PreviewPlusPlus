import AppKit
import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Reorder & External PDF Drop Models

struct PDFPageReorderDrag: Codable, Sendable {
    static let contentType = UTType(exportedAs: "com.previewplusplus.pdf-page-reorder", conformingTo: .data)

    let tabID: UUID
    let sourceIndex: Int

    static func provider(for sourceIndex: Int, in tabID: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Self(tabID: tabID, sourceIndex: sourceIndex)
        guard let data = try? JSONEncoder().encode(payload) else { return provider }
        provider.registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    /// Maps an insertion gap (`0...pageCount`) to the destination index expected by `PDFDocumentEngine.movePage`.
    static func resolvedMoveDestination(sourceIndex: Int, gapIndex: Int, pageCount: Int) -> Int? {
        guard sourceIndex >= 0, sourceIndex < pageCount else { return nil }
        let clampedGap = min(max(0, gapIndex), pageCount)
        if clampedGap == sourceIndex || clampedGap == sourceIndex + 1 {
            return nil
        }
        return clampedGap > sourceIndex ? clampedGap - 1 : clampedGap
    }
}

@MainActor
enum PDFPageDropSupport {
    static func handleExternalFileDrop(
        providers: [NSItemProvider],
        insertAt: Int,
        tabID: UUID,
        session: WorkspaceSessionController
    ) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let collected = DropURLCollector()

        for (idx, provider) in fileProviders.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let resolved = WorkspaceFileDrop.resolveDroppedFileURL(from: item) {
                    collected.set(resolved, at: idx)
                }
            }
        }

        group.notify(queue: .main) {
            let ordered = collected.ordered(count: fileProviders.count)
            guard !ordered.isEmpty else { return }
            routeResolvedURLs(ordered, insertAt: insertAt, tabID: tabID, session: session)
        }
        return true
    }

    static func routeResolvedURLs(
        _ urls: [URL],
        insertAt: Int,
        tabID: UUID,
        session: WorkspaceSessionController
    ) {
        let normalized = urls.map { (($0 as NSURL).filePathURL ?? $0).standardizedFileURL }
        let pdfURLs = normalized.filter { DocumentKind.detect(for: $0) == .pdf }
        let otherURLs = normalized.filter { DocumentKind.detect(for: $0) != .pdf }

        if !pdfURLs.isEmpty {
            _ = session.slideInPDFs(from: pdfURLs, at: insertAt, tabID: tabID)
        }
        for url in otherURLs {
            session.receiveDroppedFile(url, openInTab: true)
        }
    }

    static func handlePageReorderDrop(
        providers: [NSItemProvider],
        gapIndex: Int,
        tabID: UUID,
        session: WorkspaceSessionController
    ) -> Bool {
        let typeID = PDFPageReorderDrag.contentType.identifier
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(typeID) }) else {
            return false
        }
        provider.loadDataRepresentation(forTypeIdentifier: typeID) { [weak session] data, _ in
            guard let data, let drag = try? JSONDecoder().decode(PDFPageReorderDrag.self, from: data) else { return }
            Task { @MainActor in
                guard let session,
                      drag.tabID == tabID,
                      let doc = session.pdfDocuments[tabID],
                      let sourcePage = doc.page(at: drag.sourceIndex),
                      let destinationIndex = PDFPageReorderDrag.resolvedMoveDestination(
                          sourceIndex: drag.sourceIndex,
                          gapIndex: gapIndex,
                          pageCount: doc.pageCount
                      ) else { return }
                session.movePDFPage(sourcePage, to: destinationIndex, in: tabID)
            }
        }
        return true
    }

    /// Routes a left-sidebar file drop: merges PDFs when the PDF Pages space is open with an active PDF;
    /// opens files normally everywhere else.
    static func acceptLeftSidebarDrop(
        providers: [NSItemProvider],
        session: WorkspaceSessionController
    ) -> Bool {
        if session.visibleSidebarSpace == .pdfPages,
           let (tab, doc) = session.activePDFDocument() {
            return handleExternalFileDrop(providers: providers, insertAt: doc.pageCount, tabID: tab.id, session: session)
        }
        return WorkspaceFileDrop.accept(providers, in: session)
    }
}

// MARK: - Space 2: PDF Pages Grid View (Identity-Based Operations + Drag & Drop Merge/Reorder)

private struct IndexedGalleryPage: Identifiable {
    let page: PDFPage
    let index: Int
    var id: ObjectIdentifier { ObjectIdentifier(page) }
}

struct PDFPagesGridSpaceView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var dropGapIndex: Int?
    @State private var isDropZoneTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PDF Pages")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if let (tab, doc) = session.activePDFDocument() {
                    let _ = session.pdfRevisions[tab.id, default: 0]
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
                let _ = session.pdfRevisions[tab.id, default: 0]
                let indexedPages: [IndexedGalleryPage] = (0..<doc.pageCount).compactMap { idx in
                    doc.page(at: idx).map { IndexedGalleryPage(page: $0, index: idx) }
                }

                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 0) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                                ForEach(indexedPages) { entry in
                                    PDFPageGridCardView(
                                        session: session,
                                        tab: tab,
                                        doc: doc,
                                        entry: entry,
                                        dropGapIndex: $dropGapIndex
                                    )
                                }
                            }
                            .padding(10)

                            Spacer(minLength: 8)

                            dropAppendZone(doc: doc, tabID: tab.id)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 12)
                        }
                        .frame(minHeight: geo.size.height, alignment: .top)
                        .contentShape(Rectangle())
                        .onDrop(
                            of: [PDFPageReorderDrag.contentType, .fileURL],
                            delegate: GalleryAppendDropDelegate(
                                pageCount: doc.pageCount,
                                tabID: tab.id,
                                session: session,
                                dropGapIndex: $dropGapIndex,
                                isTargeted: $isDropZoneTargeted
                            )
                        )
                    }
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
        .contentShape(Rectangle())
    }
}

private struct PDFPageGridCardView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    let tab: TabState
    let doc: PDFDocument
    let entry: IndexedGalleryPage
    @Binding var dropGapIndex: Int?

    @State private var cardWidth: CGFloat = 100

    var body: some View {
        let index = entry.index
        let page = entry.page
        let isCurrent = tab.pdfPageIndex == index
        let isSelected = session.isGalleryPageSelected(page, in: tab.id, document: doc)
        let showsBeforeIndicator = dropGapIndex == index
        let showsAfterIndicator = dropGapIndex == index + 1
        let thumb = coordinator.pdfEngine.thumbnail(for: page, in: doc, size: CGSize(width: 110, height: 145))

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
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
        .onTapGesture {
            let flags = NSEvent.modifierFlags
            session.selectGalleryPage(
                page,
                in: tab.id,
                extending: flags.contains(.command),
                rangeToAnchor: flags.contains(.shift),
                document: doc
            )
        }
        .onDrag {
            PDFPageReorderDrag.provider(for: index, in: tab.id)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
        .onDrop(
            of: [PDFPageReorderDrag.contentType, .fileURL],
            delegate: GalleryPageDropDelegate(
                targetIndex: index,
                pageCount: doc.pageCount,
                cardWidth: cardWidth,
                tabID: tab.id,
                session: session,
                dropGapIndex: $dropGapIndex
            )
        )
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
            .allowsHitTesting(false)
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
    let tabID: UUID
    let session: WorkspaceSessionController
    @Binding var dropGapIndex: Int?

    private func gapIndex(for info: DropInfo) -> Int {
        let effectiveWidth = cardWidth > 0 ? cardWidth : 100
        return info.location.x < effectiveWidth * 0.5 ? targetIndex : min(pageCount, targetIndex + 1)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [PDFPageReorderDrag.contentType, .fileURL])
    }

    func dropEntered(info: DropInfo) {
        dropGapIndex = gapIndex(for: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropGapIndex = gapIndex(for: info)
        if info.hasItemsConforming(to: [PDFPageReorderDrag.contentType]) {
            return DropProposal(operation: .move)
        }
        if info.hasItemsConforming(to: [.fileURL]) {
            return DropProposal(operation: .copy)
        }
        return DropProposal(operation: .forbidden)
    }

    func dropExited(info: DropInfo) {
        if dropGapIndex == targetIndex || dropGapIndex == targetIndex + 1 {
            dropGapIndex = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let gap = gapIndex(for: info)
        dropGapIndex = nil
        if info.hasItemsConforming(to: [PDFPageReorderDrag.contentType]) {
            return PDFPageDropSupport.handlePageReorderDrop(
                providers: info.itemProviders(for: [PDFPageReorderDrag.contentType]),
                gapIndex: gap,
                tabID: tabID,
                session: session
            )
        }
        return PDFPageDropSupport.handleExternalFileDrop(
            providers: info.itemProviders(for: [.fileURL]),
            insertAt: gap,
            tabID: tabID,
            session: session
        )
    }
}

private struct GalleryAppendDropDelegate: DropDelegate {
    let pageCount: Int
    let tabID: UUID
    let session: WorkspaceSessionController
    @Binding var dropGapIndex: Int?
    @Binding var isTargeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [PDFPageReorderDrag.contentType, .fileURL])
    }

    func dropEntered(info: DropInfo) {
        isTargeted = true
        dropGapIndex = pageCount
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        isTargeted = true
        dropGapIndex = pageCount
        if info.hasItemsConforming(to: [PDFPageReorderDrag.contentType]) {
            return DropProposal(operation: .move)
        }
        if info.hasItemsConforming(to: [.fileURL]) {
            return DropProposal(operation: .copy)
        }
        return DropProposal(operation: .forbidden)
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
        if dropGapIndex == pageCount {
            dropGapIndex = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        dropGapIndex = nil
        if info.hasItemsConforming(to: [PDFPageReorderDrag.contentType]) {
            return PDFPageDropSupport.handlePageReorderDrop(
                providers: info.itemProviders(for: [PDFPageReorderDrag.contentType]),
                gapIndex: pageCount,
                tabID: tabID,
                session: session
            )
        }
        return PDFPageDropSupport.handleExternalFileDrop(
            providers: info.itemProviders(for: [.fileURL]),
            insertAt: pageCount,
            tabID: tabID,
            session: session
        )
    }
}
