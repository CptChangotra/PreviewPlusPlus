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
            WorkspaceFileDrop.loadDroppedFileURL(from: provider) { resolved, _ in
                if let resolved {
                    collected.set(resolved, at: idx)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let ordered = collected.ordered(count: fileProviders.count)
            guard !ordered.isEmpty else {
                session.showStatus("Could not read the dropped files.")
                return
            }
            routeResolvedURLs(ordered, insertAt: insertAt, tabID: tabID, session: session)
        }
        return true
    }

    nonisolated static func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let directURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        let items = pasteboard.pasteboardItems ?? []
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        let filenamePaths = (pasteboard.propertyList(forType: filenamesType) as? [String]) ?? []
        return extractFileURLs(items: items, directURLs: directURLs, filenamePaths: filenamePaths)
    }

    nonisolated static func extractFileURLs(
        items: [NSPasteboardItem],
        directURLs: [URL],
        filenamePaths: [String]
    ) -> [URL] {
        var collected: [URL] = directURLs

        for item in items {
            if let data = item.data(forType: .fileURL),
               let url = WorkspaceFileDrop.resolveDroppedFileURL(from: data as NSData) {
                collected.append(url)
            } else if let str = item.string(forType: .fileURL),
                      let url = WorkspaceFileDrop.resolveDroppedFileURL(from: str as NSString) {
                collected.append(url)
            }
        }

        for path in filenamePaths where !path.isEmpty {
            collected.append(URL(fileURLWithPath: path))
        }

        var seen: Set<String> = []
        var result: [URL] = []
        for raw in collected {
            let normalized = ((raw as NSURL).filePathURL ?? raw).standardizedFileURL
            guard normalized.isFileURL else { continue }
            if seen.insert(normalized.path).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    nonisolated static func insertionIndex(
        for point: CGPoint,
        cardFrames: [Int: CGRect],
        pageCount: Int
    ) -> Int {
        guard pageCount > 0 else { return 0 }
        let validFrames = cardFrames.filter { $0.key >= 0 && $0.key < pageCount }
        guard !validFrames.isEmpty else { return pageCount }

        // 1. Direct hit on a page card: left half inserts before, right half inserts after.
        for (idx, frame) in validFrames where frame.contains(point) {
            return point.x < frame.midX ? idx : min(pageCount, idx + 1)
        }

        // 2. Point lies in the horizontal band of a row (in a gap or beside a card).
        let rowCards = validFrames.filter { point.y >= $0.value.minY - 8 && point.y <= $0.value.maxY + 8 }
        if let nearest = rowCards.min(by: { abs(point.x - $0.value.midX) < abs(point.x - $1.value.midX) }) {
            return point.x < nearest.value.midX ? nearest.key : min(pageCount, nearest.key + 1)
        }

        // 3. Above everything vs below the grid / in append drop zone.
        if let minTop = validFrames.values.map(\.minY).min(), point.y < minTop - 8 {
            return 0
        }
        return pageCount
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

    static func acceptLeftSidebarDrop(
        providers: [NSItemProvider],
        session: WorkspaceSessionController
    ) -> Bool {
        if session.visibleSidebarSpace == .directory {
            return WorkspaceFileDrop.acceptInDirectory(providers, in: session)
        }
        if session.visibleSidebarSpace == .pdfPages,
           let (tab, doc) = session.activePDFDocument() {
            return handleExternalFileDrop(providers: providers, insertAt: doc.pageCount, tabID: tab.id, session: session)
        }
        return WorkspaceFileDrop.accept(providers, in: session)
    }
}

// MARK: - Space 2: PDF Pages Grid View (Identity-Based Operations + Drag & Drop Merge/Reorder)

@MainActor
@Observable
final class PDFPagesDropState {
    var dropGapIndex: Int?
    var isFileDropTargeted = false
    var reorderingSourceIndex: Int?
    var reorderingTabID: UUID?
    var dragTranslation: CGSize = .zero
    @ObservationIgnored var cardFrames: [Int: CGRect] = [:]

    func updateReorderDrag(
        sourceIndex: Int,
        tabID: UUID,
        location: CGPoint,
        translation: CGSize,
        pageCount: Int
    ) {
        reorderingSourceIndex = sourceIndex
        reorderingTabID = tabID
        dragTranslation = translation
        dropGapIndex = PDFPageDropSupport.insertionIndex(
            for: location,
            cardFrames: cardFrames,
            pageCount: pageCount
        )
    }

    @discardableResult
    func commitReorderDrag(
        at location: CGPoint,
        pageCount: Int,
        tabID: UUID,
        session: WorkspaceSessionController
    ) -> Bool {
        let sourceIndex = reorderingSourceIndex
        let activeTabID = reorderingTabID
        cancelReorderDrag()

        guard let sourceIndex,
              activeTabID == tabID,
              let doc = session.pdfDocuments[tabID],
              let sourcePage = doc.page(at: sourceIndex) else {
            return false
        }
        let effectiveCount = doc.pageCount > 0 ? doc.pageCount : pageCount
        let gap = PDFPageDropSupport.insertionIndex(
            for: location,
            cardFrames: cardFrames,
            pageCount: effectiveCount
        )
        guard let dest = PDFPageReorderDrag.resolvedMoveDestination(
            sourceIndex: sourceIndex,
            gapIndex: gap,
            pageCount: doc.pageCount
        ) else {
            return false
        }
        session.movePDFPage(sourcePage, to: dest, in: tabID)
        return true
    }

    func cancelReorderDrag() {
        reorderingSourceIndex = nil
        reorderingTabID = nil
        dragTranslation = .zero
        dropGapIndex = nil
    }
}

private struct PDFPagesNativeFileDropContainer<Content: View>: NSViewRepresentable {
    let session: WorkspaceSessionController
    let dropState: PDFPagesDropState
    let content: Content

    init(
        session: WorkspaceSessionController,
        dropState: PDFPagesDropState,
        @ViewBuilder content: () -> Content
    ) {
        self.session = session
        self.dropState = dropState
        self.content = content()
    }

    func makeNSView(context: Context) -> PDFPagesNativeFileDropNSView<Content> {
        let view = PDFPagesNativeFileDropNSView(rootView: content)
        view.session = session
        view.dropState = dropState
        return view
    }

    func updateNSView(_ nsView: PDFPagesNativeFileDropNSView<Content>, context: Context) {
        nsView.session = session
        nsView.dropState = dropState
        nsView.hostingView.rootView = content
    }
}

@MainActor
private final class PDFPagesNativeFileDropNSView<Content: View>: NSView {
    let hostingView: NSHostingView<Content>
    weak var session: WorkspaceSessionController?
    weak var dropState: PDFPagesDropState?

    private static var filenamesPasteboardType: NSPasteboard.PasteboardType {
        NSPasteboard.PasteboardType("NSFilenamesPboardType")
    }

    init(rootView: Content) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        registerForDraggedTypes([.fileURL, Self.filenamesPasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func topLeftPoint(for sender: NSDraggingInfo) -> CGPoint {
        let local = convert(sender.draggingLocation, from: nil)
        return CGPoint(x: local.x, y: isFlipped ? local.y : (bounds.height - local.y))
    }

    private func acceptsExternalFileDrop(_ sender: NSDraggingInfo) -> Bool {
        guard let session, session.activePDFDocument() != nil else { return false }
        let pb = sender.draggingPasteboard
        if !PDFPageDropSupport.extractFileURLs(from: pb).isEmpty {
            return true
        }
        if pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return true
        }
        let types = pb.types ?? []
        return types.contains(.fileURL) || types.contains(Self.filenamesPasteboardType)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsExternalFileDrop(sender),
              let (_, doc) = session?.activePDFDocument() else {
            dropState?.isFileDropTargeted = false
            dropState?.dropGapIndex = nil
            return []
        }
        let point = topLeftPoint(for: sender)
        dropState?.isFileDropTargeted = true
        dropState?.dropGapIndex = PDFPageDropSupport.insertionIndex(
            for: point,
            cardFrames: dropState?.cardFrames ?? [:],
            pageCount: doc.pageCount
        )
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsExternalFileDrop(sender),
              let (_, doc) = session?.activePDFDocument() else {
            dropState?.isFileDropTargeted = false
            dropState?.dropGapIndex = nil
            return []
        }
        let point = topLeftPoint(for: sender)
        dropState?.isFileDropTargeted = true
        dropState?.dropGapIndex = PDFPageDropSupport.insertionIndex(
            for: point,
            cardFrames: dropState?.cardFrames ?? [:],
            pageCount: doc.pageCount
        )
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropState?.isFileDropTargeted = false
        dropState?.dropGapIndex = nil
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropState?.isFileDropTargeted = false
        dropState?.dropGapIndex = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let session, session.activePDFDocument() != nil else { return false }
        return !PDFPageDropSupport.extractFileURLs(from: sender.draggingPasteboard).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            dropState?.isFileDropTargeted = false
            dropState?.dropGapIndex = nil
        }
        guard let session,
              let (tab, doc) = session.activePDFDocument() else { return false }
        let urls = PDFPageDropSupport.extractFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        let point = topLeftPoint(for: sender)
        let insertAt = PDFPageDropSupport.insertionIndex(
            for: point,
            cardFrames: dropState?.cardFrames ?? [:],
            pageCount: doc.pageCount
        )
        PDFPageDropSupport.routeResolvedURLs(urls, insertAt: insertAt, tabID: tab.id, session: session)
        return true
    }
}

private struct IndexedGalleryPage: Identifiable {
    let page: PDFPage
    let index: Int
    var id: ObjectIdentifier { ObjectIdentifier(page) }
}

struct PDFPagesGridSpaceView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var dropState = PDFPagesDropState()
    @State private var isAppendDropTargeted = false

    var body: some View {
        PDFPagesNativeFileDropContainer(session: session, dropState: dropState) {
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
                    let rev = session.pdfRevisions[tab.id, default: 0]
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
                                            dropState: dropState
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
                        }
                    }
                    .onChange(of: rev) { _, _ in
                        dropState.cardFrames = dropState.cardFrames.filter { $0.key < doc.pageCount }
                    }
                    .onDisappear {
                        dropState.cancelReorderDrag()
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
            .overlay {
                if dropState.isFileDropTargeted {
                    SidebarDropHighlight()
                }
            }
            .coordinateSpace(name: "pdfPagesDropSpace")
            .environment(coordinator)
        }
    }

    private func dropAppendZone(doc: PDFDocument, tabID: UUID) -> some View {
        let highlighted = isAppendDropTargeted
            || ((dropState.isFileDropTargeted || dropState.reorderingSourceIndex != nil)
                && dropState.dropGapIndex == doc.pageCount)
        return VStack(spacing: 4) {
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
                .strokeBorder(style: StrokeStyle(lineWidth: highlighted ? 2 : 1, dash: [4, 3]))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary.opacity(0.35))
        )
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $isAppendDropTargeted) { providers in
            isAppendDropTargeted = false
            dropState.isFileDropTargeted = false
            dropState.dropGapIndex = nil
            return PDFPageDropSupport.handleExternalFileDrop(
                providers: providers, insertAt: doc.pageCount, tabID: tabID, session: session
            )
        }
    }
}

private struct PDFPageGridCardView: View {
    @Bindable var session: WorkspaceSessionController
    let tab: TabState
    let doc: PDFDocument
    let entry: IndexedGalleryPage
    let dropState: PDFPagesDropState

    var body: some View {
        let index = entry.index
        let page = entry.page
        let isCurrent = tab.pdfPageIndex == index
        let isSelected = session.isGalleryPageSelected(page, in: tab.id, document: doc)
        let isBeingDragged = dropState.reorderingSourceIndex == index && dropState.reorderingTabID == tab.id
        let hideNoOpIndicator = dropState.reorderingSourceIndex == index
        let showsBeforeIndicator = !hideNoOpIndicator && dropState.dropGapIndex == index
        let showsAfterIndicator = !hideNoOpIndicator && dropState.dropGapIndex == index + 1

        VStack(spacing: 4) {
            PDFThumbnailImage(
                session: session, tab: tab, page: page, document: doc, size: CGSize(width: 110, height: 145),
                revision: session.pdfRevisions[tab.id, default: 0]
            )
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
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("pdfPagesDropSpace"))
        } action: { frame in
            if dropState.reorderingSourceIndex == nil {
                dropState.cardFrames[index] = frame
            }
        }
        .scaleEffect(isBeingDragged ? 1.04 : 1.0)
        .opacity(isBeingDragged ? 0.88 : 1.0)
        .shadow(
            color: isBeingDragged ? Color.black.opacity(0.24) : .clear,
            radius: isBeingDragged ? 10 : 0,
            y: isBeingDragged ? 4 : 0
        )
        .offset(isBeingDragged ? dropState.dragTranslation : .zero)
        .zIndex(isBeingDragged ? 10 : 0)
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
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("pdfPagesDropSpace"))
                .onChanged { value in
                    dropState.updateReorderDrag(
                        sourceIndex: index,
                        tabID: tab.id,
                        location: value.location,
                        translation: value.translation,
                        pageCount: doc.pageCount
                    )
                }
                .onEnded { value in
                    dropState.commitReorderDrag(
                        at: value.location,
                        pageCount: doc.pageCount,
                        tabID: tab.id,
                        session: session
                    )
                }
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
