import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class WorkspaceHighlightsTests: XCTestCase {
    private var folder: URL!
    private var outside: URL!
    private var store: WorkspaceStore!
    private var coordinator: AppCoordinator!
    private var workspace: Workspace!
    private var session: WorkspaceSessionController!
    private var pasteboard: NSPasteboard!

    private var model: WorkspaceHighlightsModel { session.workspaceHighlights }
    private var excerpts: [String] { model.visible.flatMap { $0.highlights.map(\.excerpt) } }
    private var copied: String? { pasteboard.string(forType: .string) }

    override func setUp() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.removeObject(forKey: WorkspaceHighlightsModel.scopeKey)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Highlights-\(UUID().uuidString)")
        folder = base.appendingPathComponent("Library")
        outside = base.appendingPathComponent("Elsewhere")
        for url in [folder!, outside!] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        store = try WorkspaceStore(inMemory: true)
        workspace = Workspace(name: "Birds", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: WorkspaceHighlightsModel.scopeKey)
        session.activeLinkIndex?.stop()
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    // MARK: - Fixtures

    private func note(_ text: String, type: PDFAnnotationSubtype = .text) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 80, height: 30), forType: type, withProperties: nil)
        annotation.contents = text
        annotation.color = .systemYellow
        return annotation
    }

    /// Notes by page. Every PDF has three pages.
    @discardableResult
    private func makePDF(
        _ name: String, in directory: URL? = nil, notes: [Int: [PDFAnnotation]], options: [PDFDocumentWriteOption: Any] = [:]
    ) throws -> URL {
        let document = PDFDocument()
        for index in 0..<3 {
            let page = PDFPage()
            notes[index]?.forEach(page.addAnnotation)
            document.insert(page, at: index)
        }
        let url = (directory ?? folder).appendingPathComponent(name)
        XCTAssertTrue(document.write(to: url, withOptions: options))
        return url
    }

    @discardableResult
    private func makeBook(_ name: String, quotes: [(Int, String)], in directory: URL? = nil) throws -> URL {
        let url = (directory ?? folder).appendingPathComponent(name)
        try Data().write(to: url)
        for (chapter, quote) in quotes {
            try store.saveEPUBAnnotation(EPUBAnnotation(
                filePath: url.path, chapterIndex: chapter, startCFI: "a", endCFI: "b", quotedText: quote, kind: .highlight
            ))
        }
        return url
    }

    /// A real book. Its contents list names only the second chapter.
    @discardableResult
    private func makeTitledBook(_ name: String, quotes: [(Int, String)]) throws -> URL {
        let url = try makeBook(name, quotes: quotes)
        try FileManager.default.removeItem(at: url)
        let source = outside.appendingPathComponent("source")
        let page = "<html><body><p>Text</p></body></html>"
        for (path, text) in [
            "META-INF/container.xml": #"<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>"#,
            "content.opf": """
            <package><manifest><item id="a" href="a.xhtml"/><item id="b" href="b.xhtml"/>\
            <item id="nav" href="nav.xhtml" properties="nav"/></manifest>\
            <spine><itemref idref="a"/><itemref idref="b"/></spine></package>
            """,
            "nav.xhtml": #"<html><body><nav epub:type="toc"><ol><li><a href="b.xhtml">The Heron</a></li></ol></nav></body></html>"#,
            "a.xhtml": page, "b.xhtml": page,
        ] {
            let file = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-qr", url.path, "."]
        zip.currentDirectoryURL = source
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        try FileManager.default.removeItem(at: source)
        return url
    }

    private func refresh(
        query: String = "", showing categories: Set<WorkspaceHighlight.Category> = [.markup, .note, .textBox]
    ) async {
        await session.scanWorkspaceHighlights(session.workspaceHighlightScan)
        await filter(query, showing: categories)
    }

    private func filter(_ query: String, showing categories: Set<WorkspaceHighlight.Category> = [.markup, .note, .textBox]) async {
        await session.filterWorkspaceHighlights(.init(query: query, categories: categories, revision: model.revision))
    }

    private func entry(_ excerpt: String) throws -> (WorkspaceHighlight, WorkspaceHighlightFile) {
        for file in model.visible {
            if let highlight = file.highlights.first(where: { $0.excerpt == excerpt }) { return (highlight, file) }
        }
        return try XCTUnwrap(nil, "Missing \(excerpt)")
    }

    // MARK: - What the list holds

    func testListsPDFsAndBooksByFileAndLeavesOutMarksWithoutText() async throws {
        try makePDF("Herons.pdf", notes: [
            0: [note("Wades at dawn"), note("", type: .ink), note("", type: .link)],
            2: [note("Nest count", type: .freeText)],
        ])
        try makePDF("Empty.pdf", notes: [:])
        try makeBook("Atlas.epub", quotes: [(1, "Coastal range")])
        try Data("Wades".utf8).write(to: folder.appendingPathComponent("Note.md"))

        await refresh()

        XCTAssertEqual(model.visible.map { $0.source.url.lastPathComponent }, ["Atlas.epub", "Herons.pdf"])
        XCTAssertEqual(excerpts, ["Coastal range", "Wades at dawn", "Nest count"])
        let pages = model.visible.last?.highlights.map { highlight -> Int? in
            if case .page(let page) = highlight.location { page } else { nil }
        }
        XCTAssertEqual(pages, [0, 2])
        XCTAssertEqual(model.skippedCount, 0)
        XCTAssertFalse(model.isScanning)
    }

    /// One page of text, 18 points high with lines 20 points apart.
    private func paper(_ lines: [String]) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 300)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        for (index, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: 40, y: 240 - 20 * index)
            CTLineDraw(CTLineCreateWithAttributedString(
                NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 18)])
            ), context)
        }
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    private func mark(
        _ first: String, through last: String? = nil, as subtype: PDFAnnotationSubtype = .highlight,
        color: PDFHighlightColor = .yellow, in document: PDFDocument
    ) throws {
        let page = try XCTUnwrap(document.page(at: 0)), text = try XCTUnwrap(page.string) as NSString
        let start = text.range(of: first), end = text.range(of: last ?? first)
        let selection = try XCTUnwrap(page.selection(for: start.union(end)))
        coordinator.pdfEngine.addMarkup(subtype: subtype, for: selection, color: color, in: document)
    }

    func testHighlightedWordsAreTheExcerpt() async throws {
        let document = try paper(["Egrets follow cattle"])
        try mark("follow cattle", in: document)
        XCTAssertTrue(document.write(to: folder.appendingPathComponent("Egrets.pdf")))

        await refresh()

        XCTAssertEqual(model.visible.first?.highlights.map(\.category), [.markup])
        XCTAssertTrue(try XCTUnwrap(excerpts.first).contains("follow cattle"))
    }

    func testAHighlightOverSeveralLinesIsOneEntry() async throws {
        let document = try paper([
            "Egrets follow cattle across", "wet meadows and pick off", "the insects they disturb.", "Herons hunt alone at dawn.",
        ])
        try mark("cattle", through: "insects", in: document)
        XCTAssertEqual(document.page(at: 0)?.annotations.count, 3)
        try mark("Herons hunt", in: document)
        try mark("at dawn", in: document)
        try mark("Egrets", through: "meadows", as: .underline, in: document)
        let expected = [
            "cattle across wet meadows and pick off the insects", "Herons hunt", "at dawn", "Egrets follow cattle across wet meadows",
        ]
        let url = folder.appendingPathComponent("Egrets.pdf")
        XCTAssertTrue(document.write(to: url))

        // Read from disk, then from the open document.
        await refresh()
        XCTAssertEqual(excerpts, expected)
        session.openFile(url, inNewTab: true)
        await refresh()
        XCTAssertEqual(excerpts, expected)
        await filter("off the insects")
        XCTAssertEqual(excerpts, [expected[0]])
    }

    func testSeparateHighlightsOnNeighboringLinesStaySeparate() async throws {
        let document = try paper(["Egrets follow cattle across", "wet meadows and pick off", "the insects they disturb."])
        // The next line in another color, and then a line whose highlight stops short of its end.
        try mark("cattle across", in: document)
        try mark("wet meadows", color: .green, in: document)
        try mark("the insects", color: .green, in: document)
        XCTAssertTrue(document.write(to: folder.appendingPathComponent("Egrets.pdf")))
        await refresh()
        XCTAssertEqual(excerpts.count, 3)
    }

    func testSearchMatchesTextOrFileNameAndSettingsHideKinds() async throws {
        try makePDF("Herons.pdf", notes: [0: [note("Wades at dawn"), note("Résumé of counts", type: .freeText)]])
        try makePDF("Owls.pdf", notes: [0: [note("Hunts at night")]])
        await refresh(query: "resume")
        XCTAssertEqual(excerpts, ["Résumé of counts"])
        await filter("  herons ")
        XCTAssertEqual(excerpts, ["Wades at dawn", "Résumé of counts"])
        await filter("", showing: [.textBox])
        XCTAssertEqual(excerpts, ["Résumé of counts"])
        await filter("nothing like this")
        XCTAssertTrue(model.visible.isEmpty)
        XCTAssertEqual(model.files.count, 2)
    }

    func testLockedAndDamagedPDFsAreSkippedQuietly() async throws {
        try makePDF("Locked.pdf", notes: [0: [note("Secret")]],
                    options: [.userPasswordOption: "reader", .ownerPasswordOption: "owner"])
        try Data("not a pdf".utf8).write(to: folder.appendingPathComponent("Broken.pdf"))
        try makePDF("Open.pdf", notes: [0: [note("Plain")]])
        await refresh()
        XCTAssertEqual(excerpts, ["Plain"])
        XCTAssertEqual(model.skippedCount, 2)
        XCTAssertNil(session.statusMessage)

        // Open in a tab it still waits for its password.
        session.openFile(folder.appendingPathComponent("Locked.pdf"), inNewTab: true)
        await refresh()
        XCTAssertEqual(excerpts, ["Plain"])
        XCTAssertEqual(model.skippedCount, 2)
    }

    func testFilesThatAreNotDownloadedAreCountedAndLeftAlone() async throws {
        try makePDF("Away.pdf", notes: [0: [note("In the cloud")]])
        try makePDF("Here.pdf", notes: [0: [note("On this Mac")]])
        try makeBook("Atlas.epub", quotes: [(0, "From the library")])
        try Data("not a pdf".utf8).write(to: folder.appendingPathComponent("Broken.pdf"))
        XCTAssertFalse(WorkspaceHighlightScanner.isOffloaded(folder.appendingPathComponent("Here.pdf")))

        // The app keeps the highlights of a book itself, so the book doesn't have to be here.
        model.isOffloaded = { ["Away.pdf", "Atlas.epub"].contains($0.lastPathComponent) }
        await refresh()
        XCTAssertEqual(excerpts, ["From the library", "On this Mac"])
        XCTAssertEqual(model.offloadedCount, 1)
        XCTAssertEqual(model.skippedCount, 1)

        model.isOffloaded = { _ in false }
        await refresh()
        XCTAssertEqual(excerpts, ["From the library", "In the cloud", "On this Mac"])
        XCTAssertEqual(model.offloadedCount, 0)

        // A file read earlier and offloaded since is still known, so it stays in the list.
        model.isOffloaded = { $0.lastPathComponent != "Broken.pdf" }
        await refresh()
        XCTAssertEqual(excerpts, ["From the library", "In the cloud", "On this Mac"])
        XCTAssertEqual(model.offloadedCount, 0)
    }

    // MARK: - Open files and changes on disk

    func testOpenFilesShowUnsavedChanges() async throws {
        let pdf = try makePDF("Herons.pdf", notes: [0: [note("On disk")]])
        let book = try makeBook("Atlas.epub", quotes: [(0, "Stored")])
        await refresh()
        XCTAssertEqual(excerpts, ["Stored", "On disk"])

        session.openFile(pdf, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        let document = try XCTUnwrap(session.pdfDocuments[tab.id])
        await refresh()
        let before = session.workspaceHighlightScan
        document.page(at: 1)?.addAnnotation(note("Not saved yet"))
        session.pdfDirtyTabs.insert(tab.id)
        session.pdfAnnotationRevisions[tab.id, default: 0] += 1
        XCTAssertNotEqual(session.workspaceHighlightScan, before)

        let bookTab = TabState(workspaceID: workspace.id, filePath: book.path)
        session.tabs.append(bookTab)
        session.epubAnnotationsByTab[bookTab.id] = [EPUBAnnotation(
            filePath: book.path, chapterIndex: 2, startCFI: "a", endCFI: "b", quotedText: "In memory", kind: .underline
        )]
        await refresh()
        XCTAssertEqual(excerpts, ["In memory", "On disk", "Not saved yet"])
        session.pdfDirtyTabs.remove(tab.id)
    }

    func testAChangedFileIsReadAgainAndASelectionSurvives() async throws {
        let pdf = try makePDF("Herons.pdf", notes: [0: [note("First")]])
        await refresh()
        model.selection = [try entry("First").0.id]
        try makePDF("Herons.pdf", notes: [0: [note("First")], 1: [note("Second")]])
        await refresh()
        XCTAssertEqual(excerpts, ["First", "Second"])
        XCTAssertEqual(model.selection, [try entry("First").0.id])

        try FileManager.default.removeItem(at: pdf)
        await refresh()
        XCTAssertTrue(model.visible.isEmpty)
        XCTAssertTrue(model.selection.isEmpty)
    }

    func testAnUnchangedFileIsNotReadAgain() async throws {
        let pdf = try makePDF("Herons.pdf", notes: [0: [note("Cached")]])
        let sources = await WorkspaceHighlightScanner.sources(root: folder, files: [pdf])
        XCTAssertEqual(sources.count, 1)
        let source = try XCTUnwrap(sources.first)
        let first = try await WorkspaceHighlightScanner.read(source, engine: coordinator.pdfEngine, store: store)
        XCTAssertEqual(first?.highlights.map(\.excerpt), ["Cached"])

        // Unreadable now, but its size and dates are the same, so only the cache can answer.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: pdf.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: pdf.path) }
        XCTAssertNil(PDFDocument(url: pdf))
        let second = try await WorkspaceHighlightScanner.read(source, engine: coordinator.pdfEngine, store: store)
        XCTAssertEqual(second?.highlights.map(\.id), first?.highlights.map(\.id))
    }

    func testACancelledScanPublishesNothing() async throws {
        try makePDF("Herons.pdf", notes: [0: [note("Late")]])
        let scan = session.workspaceHighlightScan
        let task = Task { await session.scanWorkspaceHighlights(scan) }
        task.cancel()
        await task.value
        XCTAssertTrue(model.files.isEmpty)
        XCTAssertFalse(model.isScanning)

        let sources = await WorkspaceHighlightScanner.sources(root: folder, files: [])
        let source = try XCTUnwrap(sources.first)
        let engine = coordinator.pdfEngine, store = store!
        let read = Task { try await WorkspaceHighlightScanner.read(source, engine: engine, store: store) }
        read.cancel()
        do {
            _ = try await read.value
            XCTFail("A cancelled read should not return entries")
        } catch is CancellationError {}
    }

    func testThePanelReadsTheWorkspaceAndFollowsSearchAndEdits() async throws {
        let herons = try makePDF("Herons.pdf", notes: [0: [note("Wades at dawn")]])
        try makePDF("Owls.pdf", notes: [0: [note("Hunts at night")]])
        session.openFile(herons, inNewTab: true)
        let window = NSWindow(contentRect: CGRect(x: -4000, y: -4000, width: 280, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NotesAndHighlightsSpaceView(session: session))
        defer { window.contentView = nil }
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.files.isEmpty, "Nothing is read until the workspace is chosen")

        model.isWorkspaceScope = true
        try await waitForExcerpts(["Wades at dawn", "Hunts at night"])
        model.query = "night"
        try await waitForExcerpts(["Hunts at night"])
        model.query = ""
        let tab = try XCTUnwrap(session.activeTab)
        session.pdfDocuments[tab.id]?.page(at: 0)?.addAnnotation(note("Just added"))
        session.pdfAnnotationRevisions[tab.id, default: 0] += 1
        try await waitForExcerpts(["Wades at dawn", "Just added", "Hunts at night"])
    }

    private func waitForExcerpts(_ expected: [String], line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while excerpts != expected, .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(excerpts, expected, line: line)
    }

    // MARK: - Scope

    func testThePanelStartsOnTheOpenFileAndRemembersTheLastChoice() {
        XCTAssertFalse(model.isWorkspaceScope)
        model.isWorkspaceScope = true
        XCTAssertTrue(WorkspaceHighlightsModel().isWorkspaceScope)
        model.isWorkspaceScope = false
        XCTAssertFalse(WorkspaceHighlightsModel().isWorkspaceScope)
    }

    func testAGroupListsOnlyItsFilesAndDropsTheWorkspaceList() async throws {
        let herons = try makePDF("Herons.pdf", notes: [0: [note("In the group")]])
        try makePDF("Owls.pdf", notes: [0: [note("Not in the group")]])
        await refresh()
        XCTAssertEqual(excerpts.count, 2)
        model.selection = [try entry("Not in the group").0.id]

        let group = coordinator.createGroup(name: "Waders", workspaceID: workspace.id, color: .sage, filePaths: [herons.path])
        session.switchToGroup(group)
        let scan = Task { await session.scanWorkspaceHighlights(session.workspaceHighlightScan) }
        await Task.yield()
        XCTAssertFalse(excerpts.contains("Not in the group"), "The old scope must not stay on screen during the scan")
        await scan.value
        await filter("")
        XCTAssertEqual(excerpts, ["In the group"])
        XCTAssertTrue(model.selection.isEmpty)

        let (highlight, file) = try entry("In the group")
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertEqual(session.activeTab?.fileURL.lastPathComponent, "Herons.pdf")
        XCTAssertEqual(session.activeGroup?.id, group.id)
    }

    func testASoloWindowListsItsOpenTabs() async throws {
        let solo = WorkspaceSessionController(workspace: Workspace(name: "Solo"), coordinator: coordinator, isTemporaryWindow: true)
        defer { solo.activeLinkIndex?.stop() }
        try makePDF("Closed.pdf", notes: [0: [note("Never opened")]])
        let first = try makePDF("First.pdf", in: outside, notes: [1: [note("From the first tab")]])
        let second = try makePDF("Second.pdf", in: outside, notes: [0: [note("From the second tab")]])
        solo.openFile(first, inNewTab: true)
        solo.openFile(second, inNewTab: true)
        XCTAssertEqual(solo.tabs.count, 2)
        session = solo
        await refresh()
        XCTAssertEqual(excerpts, ["From the first tab", "From the second tab"])

        let (highlight, file) = try entry("From the first tab")
        solo.openWorkspaceHighlight(highlight, in: file)
        XCTAssertEqual(solo.activeTab?.fileURL.lastPathComponent, "First.pdf")
        XCTAssertEqual(solo.activeTab?.pdfPageIndex, 1)
        XCTAssertEqual(solo.tabs.count, 2)
    }

    func testFilesAddedFromOutsideAreListedAndOpen() async throws {
        let added = try makePDF("Added.pdf", in: outside, notes: [2: [note("Added by hand")]])
        session.externalFilePaths = [added.path]
        await refresh()
        let (highlight, file) = try entry("Added by hand")
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertEqual(session.activeTab?.fileURL.lastPathComponent, "Added.pdf")
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 2)
    }

    // MARK: - Opening

    func testOpeningGoesToThePageAndReusesTheTab() async throws {
        let herons = try makePDF("Herons.pdf", notes: [2: [note("Page three")]])
        try makePDF("Owls.pdf", notes: [1: [note("Page two")]])
        session.openFile(herons, inNewTab: true)
        let tabID = session.activeTab?.id
        await refresh()
        var (highlight, file) = try entry("Page two")
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertEqual(session.activeTab?.fileURL.lastPathComponent, "Owls.pdf")
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 1)

        (highlight, file) = try entry("Page three")
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertEqual(session.activeTab?.id, tabID)
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 2)
        XCTAssertEqual(session.tabs.count, 2)
    }

    func testOpeningABookRevealsTheHighlightOverTheSavedPlace() async throws {
        let book = try makeBook("Atlas.epub", quotes: [(3, "Coastal range")])
        try store.saveEPUBBookState(EPUBBookState(chapterIndex: 1), forFilePath: book.path)
        await refresh()
        let (highlight, file) = try entry("Coastal range")
        session.openWorkspaceHighlight(highlight, in: file)
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(tab.fileURL.lastPathComponent, "Atlas.epub")
        XCTAssertEqual(session.epubChapterIndices[tab.id], 3)
        XCTAssertEqual(session.epubRevealAnnotationRequest?.annotationID, highlight.epubAnnotationID)
    }

    func testAFileSwappedForALinkOutsideTheWorkspaceStaysClosed() async throws {
        let pdf = try makePDF("Herons.pdf", notes: [0: [note("Trusted")]])
        let secret = try makePDF("Private.pdf", in: outside, notes: [0: [note("Private")]])
        await refresh()
        let (highlight, file) = try entry("Trusted")
        try FileManager.default.removeItem(at: pdf)
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertTrue(session.tabs.isEmpty)
        try FileManager.default.createSymbolicLink(at: pdf, withDestinationURL: secret)
        session.openWorkspaceHighlight(highlight, in: file)
        XCTAssertTrue(session.tabs.isEmpty)
        XCTAssertNotNil(session.statusMessage)
        await refresh()
        XCTAssertTrue(model.visible.isEmpty)
    }

    // MARK: - Copying

    func testCopiesOneSeveralOrAllVisibleEntriesWithSources() async throws {
        try makePDF("Herons.pdf", notes: [0: [note("One")], 1: [note("Two")]])
        try makeBook("Atlas.epub", quotes: [(1, "Three")])
        await refresh()
        let one = "> One\n\n[Herons.pdf · p. 1](/Herons.pdf#page=1)"
        let two = "> Two\n\n[Herons.pdf · p. 2](/Herons.pdf#page=2)"
        let three = "> Three\n\n[Atlas.epub · ch. 2](/Atlas.epub#chapter=2)"

        await session.copyWorkspaceHighlights([try entry("Two").0.id], to: pasteboard)
        XCTAssertEqual(copied, two)
        await session.copyWorkspaceHighlights([try entry("One").0.id, try entry("Three").0.id], to: pasteboard)
        XCTAssertEqual(copied, [three, one].joined(separator: "\n\n"))
        await session.copyWorkspaceHighlights(to: pasteboard)
        XCTAssertEqual(copied, [three, one, two].joined(separator: "\n\n"))
        XCTAssertEqual(session.statusMessage, "Copied as Markdown")

        await filter("two")
        await session.copyWorkspaceHighlights(to: pasteboard)
        XCTAssertEqual(copied, two)
    }

    func testBookmarksAreListedFirstAndOnlyCopiedWhenChosen() async throws {
        let pdf = try makePDF("Herons.pdf", notes: [0: [note("One")]])
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        PDFDocumentEngine.setBookmark(true, on: try XCTUnwrap(document.page(at: 2)), in: document)
        XCTAssertTrue(document.write(to: pdf))
        let book = try makeBook("Atlas.epub", quotes: [(0, "Three")])
        try store.saveEPUBAnnotation(EPUBAnnotation(
            filePath: book.path, chapterIndex: 1, startCFI: "a", endCFI: "b", quotedText: "Marked", kind: .bookmark
        ))
        let all: Set<WorkspaceHighlight.Category> = [.bookmark, .markup, .note]
        await refresh(showing: all)
        XCTAssertEqual(excerpts, ["Marked", "Three", "Page 3", "One"])
        await session.copyWorkspaceHighlights(to: pasteboard)
        XCTAssertEqual(copied?.contains("Marked"), false)
        XCTAssertEqual(copied?.contains("Page 3"), false)
        XCTAssertEqual(copied?.contains("> One"), true)
        await session.copyWorkspaceHighlights([try entry("Marked").0.id], to: pasteboard)
        XCTAssertEqual(copied, "> Marked\n\n[Atlas.epub · ch. 2](/Atlas.epub#chapter=2)")

        // The same list once the PDF is open.
        session.openFile(pdf, inNewTab: true)
        await refresh(showing: all)
        XCTAssertEqual(excerpts, ["Marked", "Three", "Page 3", "One"])
        let (bookmark, file) = try entry("Page 3")
        session.openWorkspaceHighlight(bookmark, in: file)
        XCTAssertEqual(session.activeTab?.pdfPageIndex, 2)
        await filter("", showing: [.markup, .note])
        XCTAssertEqual(excerpts, ["Three", "One"])
    }

    func testCopiesNameTheChapterAndLinkIntoAPod() async throws {
        let atlas = try makeTitledBook("Atlas.epub", quotes: [(0, "Zero"), (1, "One")])
        await refresh()
        await session.copyWorkspaceHighlights(to: pasteboard)
        XCTAssertEqual(copied, """
        > Zero

        [Atlas.epub · ch. 1](/Atlas.epub#chapter=1)

        > One

        [Atlas.epub · The Heron](/Atlas.epub#chapter=2)
        """)

        // Opening a book that isn't on this Mac would download it.
        model.isOffloaded = { _ in true }
        await session.copyWorkspaceHighlights([try entry("One").0.id], to: pasteboard)
        XCTAssertEqual(copied, "> One\n\n[Atlas.epub · ch. 2](/Atlas.epub#chapter=2)")
        model.isOffloaded = { _ in false }
        try FileManager.default.removeItem(at: atlas)
        await session.copyWorkspaceHighlights([try entry("One").0.id], to: pasteboard)
        XCTAssertEqual(copied, "> One\n\n[Atlas.epub · ch. 2](/Atlas.epub#chapter=2)")

        session.setPodFolder(outside)
        session.openFile(try makePDF("Herons.pdf", in: outside, notes: [0: [note("In a Pod")]]), inNewTab: true)
        await refresh()
        await session.copyWorkspaceHighlights([try entry("In a Pod").0.id], to: pasteboard)
        XCTAssertEqual(copied, "> In a Pod\n\n[Herons.pdf · p. 1](/Elsewhere/Herons.pdf#page=1)")
    }

    func testTheNewestCopyStaysOnThePasteboard() async throws {
        try makeTitledBook("Atlas.epub", quotes: [(1, "One")])
        try makePDF("Herons.pdf", notes: [0: [note("Two")]])
        await refresh()
        let one = try entry("One").0.id, two = try entry("Two").0.id
        let book = Task { await session.copyWorkspaceHighlights([one], to: pasteboard) }
        await Task.yield()
        await session.copyWorkspaceHighlights([two], to: pasteboard)
        await book.value
        XCTAssertEqual(copied, "> Two\n\n[Herons.pdf · p. 1](/Herons.pdf#page=1)")

        let late = Task { await session.copyWorkspaceHighlights([one], to: pasteboard) }
        await Task.yield()
        pasteboard.clearContents()
        pasteboard.setString("from another app", forType: .string)
        await late.value
        XCTAssertEqual(copied, "from another app")
    }

    func testTextFromACopyProtectedPDFNeverReachesThePasteboard() async throws {
        let options: [PDFDocumentWriteOption: Any] = [
            .ownerPasswordOption: "owner", .userPasswordOption: "",
            .accessPermissionsOption: NSNumber(value: PDFAccessPermissions.allowsLowQualityPrinting.rawValue),
        ]
        let protected = try makePDF("Protected.pdf", notes: [0: [note("Do not copy")]], options: options)
        try makePDF("Open.pdf", notes: [0: [note("Fine to copy")]])

        // Read from disk, from the cache, and from the open document.
        for pass in 0..<3 {
            if pass == 2 { session.openFile(protected, inNewTab: true) }
            await refresh()
            XCTAssertEqual(excerpts, ["Fine to copy", "Do not copy"])
            await session.copyWorkspaceHighlights([try entry("Do not copy").0.id], to: pasteboard)
            XCTAssertEqual(copied, pass == 0 ? "untouched" : "> Fine to copy\n\n[Open.pdf · p. 1](/Open.pdf#page=1)")
            XCTAssertTrue(try XCTUnwrap(session.statusMessage).hasPrefix("Nothing copied"))
            await session.copyWorkspaceHighlights(to: pasteboard)
            XCTAssertEqual(copied, "> Fine to copy\n\n[Open.pdf · p. 1](/Open.pdf#page=1)")
            XCTAssertTrue(try XCTUnwrap(session.statusMessage).contains("Left out 1"))
        }
    }
}
