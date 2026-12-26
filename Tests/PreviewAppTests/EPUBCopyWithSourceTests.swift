import AppKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewEPUB
import SwiftUI
import WebKit
import XCTest

/// Copy with Source against a real page, because what the page shows is what must be copied.
@MainActor
final class EPUBCopyWithSourceTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var book: TabState!
    private var webView: WKWebView!
    private var pasteboard: NSPasteboard!
    private let long = String(repeating: "word ", count: 30_000) + "end"

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in [("one", "First page"), ("two é", "Second page"), ("three", long), ("notes", "Unlisted page")] {
            try """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(name)</title></head>
            <body><p id="a">\(text)</p><p id="b">Another line</p></body></html>
            """.write(to: page(name), atomically: true, encoding: .utf8)
        }
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Read", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        let source = folder.appendingPathComponent("A Book.epub")
        try Data().write(to: source)
        try Data("plain".utf8).write(to: folder.appendingPathComponent("Log.txt"))
        book = TabState(workspaceID: workspace.id, filePath: source.path)
        let other = TabState(workspaceID: workspace.id, filePath: folder.appendingPathComponent("Log.txt").path)
        session.tabs = [book, other]
        // The first file is listed twice, as some books do.
        session.epubDocuments[book.id] = EPUBDocument(
            sourceURL: source, title: "A Book", author: nil, rootDirectoryURL: folder,
            chapters: ["one", "two é", "three", "one"].enumerated().map {
                EPUBChapter(id: "c\($0.offset)", title: $0.element, fileURL: page($0.element))
            }
        )
        session.selectTab(book.id)
        webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: EPUBWebView.Coordinator.makeConfiguration()
        )
        session.epubSelectionReader(for: book.id).webView = webView
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
    }

    override func tearDown() async throws {
        session.activeLinkIndex?.stop()
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    private var copied: String? { pasteboard.string(forType: .string) }

    private func page(_ name: String) -> URL { folder.appendingPathComponent("\(name).xhtml") }

    private func show(_ name: String) async throws { try await show(page(name)) }

    private func show(_ url: URL) async throws {
        let loaded = expectation(description: "Loaded \(url.lastPathComponent)")
        let observer = LoadObserver { loaded.fulfill() }
        webView.navigationDelegate = observer
        webView.loadFileURL(url, allowingReadAccessTo: folder)
        await fulfillment(of: [loaded], timeout: 15)
        webView.navigationDelegate = nil
    }

    private func select(_ id: String) async throws {
        _ = try await webView.evaluateJavaScript("getSelection().selectAllChildren(document.getElementById('\(id)')); 0")
    }

    private func copy() async { await session.copyEPUBSelection(in: book, pasteboard: pasteboard) }

    func testCopiesTheLatestSelectionWithALinkToItsChapter() async throws {
        session.setEPUBChapter(1, for: book.id)
        try await show("two é")
        session.epubSelectedTexts[book.id] = "stale"
        try await select("a")
        try await select("b")
        await copy()
        let markdown = try XCTUnwrap(copied)
        XCTAssertEqual(markdown, "> Another line\n\n[A Book.epub · ch. 2](/A%20Book.epub#chapter=2&text=Another%20line)")
        XCTAssertEqual(WorkspaceLinkParser.parse(markdown: markdown).links.first?.headingAnchor, "chapter=2&text=Another line")
        XCTAssertEqual(session.statusMessage, "Copied as Markdown")
    }

    func testNamesTheChapterByItsTitleInTheBook() async throws {
        let old = try XCTUnwrap(session.epubDocuments[book.id])
        session.epubDocuments[book.id] = EPUBDocument(
            sourceURL: old.sourceURL, title: old.title, author: nil, rootDirectoryURL: folder,
            chapters: old.chapters.enumerated().map {
                EPUBChapter(id: $0.element.id, title: $0.element.title, contentsTitle: $0.offset == 1 ? "Chapter 1: Start" : nil, fileURL: $0.element.fileURL)
            }
        )
        try await show("two é")
        try await select("a")
        await copy()
        XCTAssertEqual(copied, "> Second page\n\n[A Book.epub · Chapter 1: Start](/A%20Book.epub#chapter=2&text=Second%20page)")
        XCTAssertEqual(session.epubChapterTitle(1, in: book.id), "Chapter 1: Start")
        // A saved highlight can outlive the chapter it was made in.
        for missing in [-1, 0, 4] { XCTAssertNil(session.epubChapterTitle(missing, in: book.id)) }
    }

    /// A drawing can be a chapter of its own, and it has no body.
    func testCopiesFromADrawing() async throws {
        let drawing = folder.appendingPathComponent("map.svg")
        try """
        <svg xmlns="http://www.w3.org/2000/svg" width="300" height="100"><text id="a" x="10" y="40">Map of the coast</text></svg>
        """.write(to: drawing, atomically: true, encoding: .utf8)
        let old = try XCTUnwrap(session.epubDocuments[book.id])
        session.epubDocuments[book.id] = EPUBDocument(
            sourceURL: old.sourceURL, title: old.title, author: nil, rootDirectoryURL: folder,
            chapters: [EPUBChapter(id: "map", title: "Map", fileURL: drawing)]
        )
        try await show(drawing)
        try await select("a")
        await copy()
        XCTAssertEqual(copied, "> Map of the coast\n\n[A Book.epub · ch. 1](/A%20Book.epub#chapter=1&text=Map%20of%20the%20coast)")
    }

    func testCitesThePageAnInBookLinkLedTo() async throws {
        try await show("two é")
        try await select("a")
        await copy()
        XCTAssertTrue(try XCTUnwrap(copied).hasSuffix("[A Book.epub · ch. 2](/A%20Book.epub#chapter=2&text=Second%20page)"), copied ?? "")

        try await show("notes")
        try await select("a")
        await copy()
        XCTAssertEqual(copied, "> Unlisted page\n\n[A Book.epub](/A%20Book.epub)", "a page outside the chapters has no number")
    }

    func testAFileListedTwiceKeepsTheChapterBeingRead() async throws {
        session.setEPUBChapter(3, for: book.id)
        try await show("one")
        try await select("a")
        await copy()
        XCTAssertTrue(try XCTUnwrap(copied).contains("#chapter=4"), copied ?? "")
    }

    func testCopiesALongSelectionWhole() async throws {
        XCTAssertGreaterThan(long.count, 100_000)
        session.setEPUBChapter(2, for: book.id)
        try await show("three")
        try await select("a")
        await copy()
        XCTAssertTrue(try XCTUnwrap(copied).hasPrefix("> \(long)\n\n"))
        XCTAssertTrue(try XCTUnwrap(copied).hasSuffix("#chapter=3&text=word%20word%20word%20word%20word%20word%20word%20word)"))
    }

    func testNothingSelectedLeavesTheClipboardAlone() async throws {
        try await show("one")
        session.epubSelectedTexts[book.id] = "left over from before"
        await copy()
        XCTAssertEqual(copied, "untouched")
        XCTAssertEqual(session.statusMessage, "Select text to copy it with its source")

        // The reader is gone, as after a switch to another tab.
        session.epubSelectionReader(for: book.id).webView = nil
        await copy()
        XCTAssertEqual(copied, "untouched")
    }

    func testChangingTabOrChapterWhileThePageAnswersCopiesNothing() async throws {
        try await show("one")
        try await select("a")
        let other = session.tabs[1]
        for change in [{ self.session.selectTab(other.id) }, { self.session.setEPUBChapter(1, for: self.book.id) }] {
            session.selectTab(book.id)
            session.setEPUBChapter(0, for: book.id)
            let copying = Task.immediate { await copy() }
            change()
            await copying.value
            XCTAssertEqual(copied, "untouched")
        }
    }

    func testGoingBackForgetsTheOtherChaptersSelection() {
        session.setEPUBChapter(2, for: book.id)
        session.epubSelectionStates[book.id] = true
        session.epubSelectedTexts[book.id] = "from chapter 3"
        session.navigateBack()
        XCTAssertEqual(session.epubChapterIndices[book.id], 0)
        XCTAssertNil(session.epubSelectedTexts[book.id])
        XCTAssertNil(session.epubSelectionStates[book.id])
    }

    /// The reader itself connects its page to the session's selection reader, and lets go of it when it closes.
    func testTheReaderViewConnectsItsPage() async throws {
        let reader = EPUBSelectionReader()
        let document = try XCTUnwrap(session.epubDocuments[book.id])
        let host = NSHostingView(rootView: AnyView(
            EPUBReaderView(document: document, chapterIndex: .constant(0), selectionReader: reader)
        ))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertNotNil(reader.webView)
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        for _ in 0..<50 where reader.webView != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(reader.webView)
        window.contentView = nil
    }
}

@MainActor
private final class LoadObserver: NSObject, WKNavigationDelegate {
    let didFinish: () -> Void
    init(didFinish: @escaping () -> Void) { self.didFinish = didFinish }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { didFinish() }
}
