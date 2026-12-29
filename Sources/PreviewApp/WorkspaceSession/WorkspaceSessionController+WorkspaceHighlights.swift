import AppKit
import Observation
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewPDF

/// The workspace side of the Highlights & Notes panel. It outlives the panel, so reopening it shows the last list at once.
@MainActor
@Observable
final class WorkspaceHighlightsModel {
    struct Filter: Equatable {
        let query: String
        let categories: Set<WorkspaceHighlight.Category>
        let revision: Int
    }

    static let scopeKey = "sidebarHighlightsWorkspaceScope"

    /// Starts on the open file. After that, a new window or a relaunch starts with the last choice.
    var isWorkspaceScope = UserDefaults.standard.bool(forKey: scopeKey) {
        didSet { UserDefaults.standard.set(isWorkspaceScope, forKey: Self.scopeKey) }
    }
    var query = ""
    var selection: Set<String> = []

    fileprivate(set) var files: [WorkspaceHighlightFile] = []
    fileprivate(set) var visible: [WorkspaceHighlightFile] = []
    /// The filter behind `visible`. Until it catches up, an empty list doesn't mean there is nothing to show.
    fileprivate(set) var appliedFilter: Filter?
    fileprivate(set) var revision = 0
    fileprivate(set) var skippedCount = 0
    fileprivate(set) var offloadedCount = 0
    fileprivate(set) var isScanning = false

    @ObservationIgnored var isOffloaded: @Sendable (URL) -> Bool = WorkspaceHighlightScanner.isOffloaded
    @ObservationIgnored fileprivate var scope: WorkspaceHighlightScan.Scope?
    @ObservationIgnored fileprivate var scanID: UUID?
    @ObservationIgnored fileprivate var copyID: UUID?
    @ObservationIgnored fileprivate var openPDFs: [WorkspaceHighlightScan.OpenPDF: [WorkspaceHighlight]] = [:]

    var visibleCount: Int { visible.reduce(0) { $0 + $1.highlights.count } }

    /// Results from another scope must not stay on screen, not even for the length of a scan.
    fileprivate func start(_ scan: WorkspaceHighlightScan) -> UUID {
        if scope != scan.scope {
            scope = scan.scope
            files = []
            visible = []
            appliedFilter = nil
            selection = []
            skippedCount = 0
            offloadedCount = 0
            openPDFs = [:]
        }
        let id = UUID()
        scanID = id
        isScanning = true
        return id
    }

    fileprivate func knows(_ scan: WorkspaceHighlightScan) -> Bool { scope == scan.scope && revision > 0 }

    fileprivate func finish(_ id: UUID) {
        if scanID == id { isScanning = false }
    }

    fileprivate func show(_ found: [WorkspaceHighlightFile]) {
        files = found
        revision += 1
    }
}

/// Everything the list depends on. A change starts a new scan and cancels the running one.
struct WorkspaceHighlightScan: Equatable {
    struct Scope: Equatable {
        let workspace: UUID
        let group: UUID?
        let root: URL?
    }

    struct OpenPDF: Hashable {
        let tab: UUID
        let document: ObjectIdentifier
        let revision: Int
        let annotationRevision: Int
        let isLocked: Bool
    }

    let scope: Scope
    let files: [URL]
    let openPDFs: [OpenPDF]
    let openBooks: [UUID: [EPUBAnnotation]]
    let diskRevision: Int
}

extension WorkspaceSessionController {
    var workspaceHighlightScan: WorkspaceHighlightScan {
        let (root, files, _) = workspaceContentSearchScope()
        return WorkspaceHighlightScan(
            scope: .init(workspace: workspace.id, group: activeGroup?.id, root: root),
            files: files,
            openPDFs: tabs.compactMap { openPDF($0.id) },
            openBooks: epubAnnotationsByTab,
            // The folder watcher raises this for any change on disk, also in a PDF that keeps its name.
            diskRevision: markdownAssetRevision
        )
    }

    private func openPDF(_ tabID: UUID) -> WorkspaceHighlightScan.OpenPDF? {
        pdfDocuments[tabID].map {
            .init(tab: tabID, document: ObjectIdentifier($0), revision: pdfRevisions[tabID, default: 0],
                  annotationRevision: pdfAnnotationRevisions[tabID, default: 0], isLocked: $0.isLocked)
        }
    }

    func scanWorkspaceHighlights(_ scan: WorkspaceHighlightScan) async {
        let model = workspaceHighlights
        let isRepeat = model.knows(scan)
        let id = model.start(scan)
        defer { model.finish(id) }
        // An edit or a save often brings several changes in a row.
        if isRepeat { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled else { return }

        let sources = await WorkspaceHighlightScanner.sources(root: scan.scope.root, files: scan.files)
        guard !Task.isCancelled else { return }
        var openTabs: [String: UUID] = [:]
        for tab in tabs where pdfDocuments[tab.id] != nil || epubAnnotationsByTab[tab.id] != nil {
            let path = WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL).path
            // Two panes can hold the same PDF. The one with unsaved edits is newer.
            if openTabs[path] == nil || pdfDirtyTabs.contains(tab.id) { openTabs[path] = tab.id }
        }

        var found: [WorkspaceHighlightFile] = []
        var skipped = 0
        var offloaded = 0
        var lastUpdate = ContinuousClock.now
        for source in sources {
            var file: WorkspaceHighlightFile?
            var isOffloaded = false
            if let tabID = openTabs[source.path], let document = pdfDocuments[tabID], let key = openPDF(tabID) {
                if document.isLocked {
                    file = nil
                } else {
                    guard let highlights = await openPDFHighlights(document, key: key, path: source.path) else { return }
                    model.openPDFs[key] = highlights
                    file = WorkspaceHighlightFile(source: source, canCopy: document.allowsCopying, highlights: highlights)
                }
            } else if let tabID = openTabs[source.path], let annotations = epubAnnotationsByTab[tabID] {
                file = WorkspaceHighlightScanner.book(source, annotations: annotations)
            } else {
                do {
                    file = try await WorkspaceHighlightScanner.read(
                        source, engine: coordinator.pdfEngine, store: coordinator.store, isOffloaded: model.isOffloaded
                    )
                } catch {
                    isOffloaded = error is WorkspaceHighlightScanner.NotDownloaded
                }
            }
            guard !Task.isCancelled else { return }
            guard let file else {
                if isOffloaded { offloaded += 1 } else { skipped += 1 }
                continue
            }
            if !file.highlights.isEmpty { found.append(file) }
            // A repeated scan keeps the list it has until the new one has caught up, so rows don't vanish and return.
            if found.count > model.files.count, lastUpdate.duration(to: .now) >= .milliseconds(60) {
                model.show(found)
                lastUpdate = .now
            }
        }
        let current = Set(scan.openPDFs)
        model.openPDFs = model.openPDFs.filter { current.contains($0.key) }
        model.skippedCount = skipped
        model.offloadedCount = offloaded
        model.show(found)
    }

    /// An open PDF belongs to the main actor, so its pages are read in short turns. Returns nil when cancelled.
    private func openPDFHighlights(
        _ document: PDFDocument, key: WorkspaceHighlightScan.OpenPDF, path: String
    ) async -> [WorkspaceHighlight]? {
        if let known = workspaceHighlights.openPDFs[key] { return known }
        var highlights = WorkspaceHighlightScanner.bookmarks(of: document, path: path)
        var page = 0
        var turnStart = ContinuousClock.now
        while page < document.pageCount {
            highlights += WorkspaceHighlightScanner.highlights(onPage: page, of: document, path: path, engine: coordinator.pdfEngine)
            page += 1
            if turnStart.duration(to: .now) >= .milliseconds(6) {
                await Task.yield()
                guard !Task.isCancelled else { return nil }
                turnStart = .now
            }
        }
        return highlights
    }

    func filterWorkspaceHighlights(_ filter: WorkspaceHighlightsModel.Filter) async {
        let model = workspaceHighlights
        let visible = await WorkspaceHighlightScanner.filter(model.files, query: filter.query, showing: filter.categories)
        guard !Task.isCancelled else { return }
        model.visible = visible
        model.appliedFilter = filter
        let ids = Set(visible.lazy.flatMap(\.highlights).map(\.id))
        if !model.selection.isSubset(of: ids) { model.selection.formIntersection(ids) }
    }

    /// Opens the file in the window that lists it. The list can be older than the disk, so the file is checked again.
    func openWorkspaceHighlight(_ highlight: WorkspaceHighlight, in file: WorkspaceHighlightFile) {
        let source = file.source
        let openTab = tabs.first { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == source.path }
        guard openTab != nil || isInWorkspaceHighlightScope(source.url) else {
            showStatus("“\(source.url.lastPathComponent)” was moved or is no longer part of this list")
            return
        }
        openFile(openTab?.fileURL ?? source.url, inNewTab: panes.count <= 1, allowOutsideWorkspacePrompt: false)
        guard let tab = activeTab, WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL).path == source.path else { return }
        switch highlight.location {
        case .page(let page):
            goToPDFPage(page)
        case .chapter(let chapter, _):
            setEPUBChapter(chapter, for: tab.id)
            if let id = highlight.epubAnnotationID {
                epubRevealAnnotationRequest = EPUBAnnotationRevealRequest(annotationID: id, openEditor: false)
            }
        case .line, .file:
            break
        }
    }

    private func isInWorkspaceHighlightScope(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let (root, files, _) = workspaceContentSearchScope()
        // Files the user added to the workspace or group by hand count, wherever they are.
        return WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: root)
            || files.contains { $0.standardizedFileURL.path == url.standardizedFileURL.path }
    }

    /// Copies the given entries, or every visible one that isn't a bookmark. A PDF that forbids copying is left out, and the status says so.
    func copyWorkspaceHighlights(_ ids: Set<String>? = nil, to pasteboard: NSPasteboard = .general) async {
        let model = workspaceHighlights
        let id = UUID()
        model.copyID = id
        let clipboard = pasteboard.changeCount
        var quotes: [String] = []
        var blocked = 0
        for file in model.visible {
            let chosen = file.highlights.filter { ids?.contains($0.id) ?? ($0.category != .bookmark) }
            guard !chosen.isEmpty else { continue }
            guard file.canCopy else { blocked += chosen.count; continue }
            let source = citationSource(for: file.source.url)
            let titles = file.source.kind == .epub
                ? await WorkspaceHighlightScanner.chapterTitles(in: file.source.url, isOffloaded: model.isOffloaded) : []
            quotes += chosen.map {
                var title: String?
                if case .chapter(let index, _) = $0.location, titles.indices.contains(index) { title = titles[index] }
                return $0.location.markdown($0.excerpt, source: source, chapterTitle: title)
            }
        }
        // Reading a book takes a moment. Anything copied since then is newer.
        guard model.copyID == id, pasteboard.changeCount == clipboard else { return }
        copyMarkdown(quotes.joined(separator: "\n\n"), to: pasteboard)
        guard blocked > 0 else { return }
        showStatus(quotes.isEmpty
            ? "Nothing copied. PDFs that don’t allow copying are left out."
            : "Copied \(quotes.count) as Markdown. Left out \(blocked) from PDFs that don’t allow copying.")
    }
}
