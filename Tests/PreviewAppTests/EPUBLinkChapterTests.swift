import AppKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewEPUB
import SwiftUI
import WebKit
import XCTest

/// Links inside a book, followed in the real reader, because the page and the session must agree on the chapter.
@MainActor
final class EPUBLinkChapterTests: XCTestCase {
    private var folder: URL!
    private var coordinator: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var book: TabState!
    private var window: NSWindow!

    override func setUp() async throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let filler = String(repeating: "<p>Enough text to make this page scroll well past one screen.</p>", count: 80)
        let links = """
        <p><a id="to-three" href="three.xhtml#spot">Three</a> <a id="to-notes" href="notes.xhtml">Notes</a>
        <a id="to-one" href="one.xhtml">One</a> <a id="to-here" href="#spot">Here</a>
        <a id="to-named" href="#named">Named</a> <a id="to-top" href="#">Top</a></p>
        """
        let passages = """
        <p id="split">Ends here.</p><p id="next">Starts (again) &amp; costs 100% <i>mo</i>re, "sure"?</p><p id="chinese">他说:这是第一段很长的没有空格的中文文字,用来测试链接是否能找到它。</p>
        <p id="tall">\(String(repeating: "Long running text without a break. ", count: 300))<b id="buried">Buried words</b>
        \(String(repeating: "Long running text without a break. ", count: 300))</p>
        <p id="echo">\(String(repeating: "no ", count: 12))</p>
        <div id="box" style="height: 120px; overflow-y: auto">\(String(repeating: "<p>In the box.</p>", count: 40))<p id="boxed">Boxed words</p>\(String(repeating: "<p>In the box.</p>", count: 40))</div>
        """
        // Having a stylesheet file, as most books do, changes how WebKit holds on to a link's spot.
        try "p { color: black }".write(to: folder.appendingPathComponent("book.css"), atomically: true, encoding: .utf8)
        for name in ["one", "two", "three", "notes"] {
            try """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(name)</title>
            <link rel="stylesheet" type="text/css" href="book.css"/></head>
            <body>\(links)<p id="a">Words of \(name)</p>\(filler)\(name == "two" ? passages : "")<p id="spot">Spot</p>\(filler)<p><a name="named">Named</a></p>\(filler)</body></html>
            """.write(to: page(name), atomically: true, encoding: .utf8)
        }
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Read", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        coordinator = AppCoordinator(store: store)
        session = coordinator.session(for: workspace.id)
        let source = folder.appendingPathComponent("Book.epub")
        try Data().write(to: source)
        book = TabState(workspaceID: workspace.id, filePath: source.path)
        session.tabs = [book]
        session.epubDocuments[book.id] = EPUBDocument(
            sourceURL: source, title: "Book", author: nil, rootDirectoryURL: folder,
            chapters: ["one", "two", "three"].map { EPUBChapter(id: $0, title: $0, fileURL: page($0)) }
        )
        session.selectTab(book.id)
        window = NSWindow(
            contentRect: CGRect(x: -6000, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Reader(session: session, tabID: book.id))
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitForPage("one")
        try showPage()
        try await wait("the page is visible") { try await run("document.visibilityState") as? String == "visible" }
    }

    /// WebKit treats a page in a window that is off the screen as hidden, and a hidden page scrolls to links differently.
    private func showPage() throws {
        window.orderBack(nil)
        let web = try XCTUnwrap(webView)
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        try XCTSkipUnless(web.responds(to: selector), "WebKit no longer lets a test show a page off the screen")
        typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(web.method(for: selector), to: Setter.self)(web, selector, false)
        web.isHidden = true
        web.isHidden = false
    }

    override func tearDown() async throws {
        window.orderOut(nil)
        window.contentView = nil
        session.activeLinkIndex?.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    private var chapter: Int { session.epubChapterIndices[book.id, default: 0] }
    private var webView: WKWebView? { session.epubSelectionReader(for: book.id).webView }

    private func page(_ name: String) -> URL { folder.appendingPathComponent("\(name).xhtml") }

    @discardableResult
    private func run(_ script: String) async throws -> Any? {
        try await XCTUnwrap(webView).evaluateJavaScript(script)
    }

    private func wait(_ what: String, until done: () async throws -> Bool) async throws {
        for _ in 0..<250 {
            if try await done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out: \(what)")
    }

    /// The page is up, styled, and has had time to report where it is.
    private func waitForPage(_ name: String) async throws {
        try await wait("\(name) opens") {
            guard let webView, !webView.isLoading, webView.url?.lastPathComponent == "\(name).xhtml" else { return false }
            return try await run("!!document.getElementById('previewpp-layout-style')") as? Bool == true
        }
        try await Task.sleep(for: .milliseconds(300))
    }

    private func follow(_ link: String, to name: String) async throws {
        try await run("document.getElementById('\(link)').click(); 0")
        try await waitForPage(name)
    }

    private func spotTop() async throws -> Double {
        let top = try await run("document.getElementById('spot').getBoundingClientRect().top")
        return try XCTUnwrap(top as? Double)
    }

    private func scroll(to y: Int) async throws {
        try await run("scrollTo(0, \(y)); 0")
        try await wait("the place is saved") { abs((session.epubInitialScrollY(for: book.id) ?? -1) - Double(y)) < 2 }
    }

    private func waitForScroll(_ y: Double, _ what: String) async throws {
        try await wait(what) { abs((try await run("scrollY") as? Double ?? -1) - y) < 2 }
        // Nothing may move it once it is there.
        try await Task.sleep(for: .milliseconds(300))
        let settled = try await run("scrollY") as? Double
        XCTAssertEqual(settled ?? -1, y, accuracy: 2, what)
    }

    private func highlight() async throws {
        try await run("getSelection().selectAllChildren(document.getElementById('a')); 0")
        try await Task.sleep(for: .milliseconds(200))
        session.epubApplyAnnotationRequest = EPUBAnnotationApplyRequest(kind: .highlight, color: .yellow)
        try await Task.sleep(for: .milliseconds(400))
    }

    func testALinkChangesTheChapterAndKeepsItsSpot() async throws {
        try await follow("to-three", to: "three")
        XCTAssertEqual(chapter, 2)
        let top = try await spotTop()
        XCTAssertGreaterThanOrEqual(top, 40, "clear of the controls over the page")
        XCTAssertLessThan(top, 120)
        XCTAssertGreaterThan(session.epubInitialScrollY(for: book.id) ?? 0, 100, "the new place is what gets saved")
    }

    func testALinkWithinThePageKeepsTheChapter() async throws {
        session.setEPUBChapter(1, for: book.id)
        try await waitForPage("two")
        try await run("document.getElementById('to-here').click(); 0")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(chapter, 1)
        XCTAssertEqual(webView?.url?.lastPathComponent, "two.xhtml")
    }

    func testAHighlightAfterALinkBelongsToTheNewChapter() async throws {
        try await follow("to-three", to: "three")
        try await highlight()
        let made = try XCTUnwrap(session.epubAnnotationsByTab[book.id]?.first)
        XCTAssertEqual(made.chapterIndex, 2)
        XCTAssertEqual(made.quotedText, "Words of three")
        let marks = try await run("document.querySelectorAll('mark.pp-epub-ann').length") as? Int
        XCTAssertEqual(marks, 1)
    }

    func testBackAndForwardFollowTheLink() async throws {
        try await follow("to-three", to: "three")
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        XCTAssertEqual(chapter, 0)
        XCTAssertTrue(session.navigateForward())
        try await waitForPage("three")
        XCTAssertEqual(chapter, 2)
    }

    func testBackReturnsToTheSpotALinkWasFollowedFrom() async throws {
        try await scroll(to: 700)
        try await follow("to-three", to: "three")
        try await scroll(to: 1500)
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        try await waitForScroll(700, "back in one")
        XCTAssertEqual(session.epubInitialScrollY(for: book.id) ?? 0, 700, accuracy: 2, "and it is what gets saved")
        XCTAssertTrue(session.navigateForward())
        try await waitForPage("three")
        try await waitForScroll(1500, "forward in three")
    }

    func testBackReturnsFromALinkWithinTheChapter() async throws {
        for (link, target) in [("to-here", "document.getElementById('spot')"), ("to-named", "document.getElementsByName('named')[0]")] {
            try await scroll(to: 200)
            try await run("document.getElementById('\(link)').click(); 0")
            try await wait("\(link) scrolls") { (try await run("scrollY") as? Double ?? 0) > 1000 }
            let top = try await run("\(target).getBoundingClientRect().top") as? Double
            XCTAssertEqual(top ?? 0, 64, accuracy: 2, "clear of the controls over the page")
            let landed = try await run("scrollY") as? Double ?? 0
            // Right away, before the page has reported the new place on its own.
            XCTAssertTrue(session.navigateBack())
            try await waitForScroll(200, "back from \(link)")
            XCTAssertFalse(session.canGoBack, "one link is one step")
            XCTAssertTrue(session.navigateForward())
            try await waitForScroll(landed, "forward to \(link)")
            XCTAssertTrue(session.navigateBack())
            try await waitForScroll(200, "back again from \(link)")
        }
        XCTAssertEqual(chapter, 0)
    }

    func testAHighlightDoesNotMoveThePageBackToTheLastLink() async throws {
        try await run("document.getElementById('to-here').click(); 0")
        try await Task.sleep(for: .milliseconds(300))
        try await scroll(to: 300)
        try await highlight()
        try await waitForScroll(300, "after a link within the chapter")
        try await follow("to-three", to: "three")
        try await scroll(to: 300)
        try await highlight()
        try await waitForScroll(300, "after a link to another chapter")
    }

    func testALinkToTheTopCanBeUndoneAndOneThatGoesNowhereAddsNoStep() async throws {
        try await run("document.getElementById('to-top').click(); 0")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(session.canGoBack)
        try await scroll(to: 900)
        try await run("document.getElementById('to-top').click(); 0")
        try await waitForScroll(0, "at the top")
        XCTAssertTrue(session.navigateBack())
        try await waitForScroll(900, "back from the top")
    }

    func testBackReturnsToTheSpotAfterChangingTheChapterWithoutALink() async throws {
        try await scroll(to: 800)
        session.setEPUBChapter(1, for: book.id)
        try await waitForPage("two")
        try await scroll(to: 400)
        // Straight after a scroll, so the key has to report the place itself.
        try await run("scrollTo(0, 650); dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight' })); 0")
        try await waitForPage("three")
        XCTAssertEqual(chapter, 2)
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("two")
        try await waitForScroll(650, "back in two")
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        try await waitForScroll(800, "back in one")
    }

    func testBackReturnsFromAPageOutsideTheChapters() async throws {
        XCTAssertFalse(session.canGoBack)
        try await scroll(to: 700)
        try await follow("to-notes", to: "notes")
        XCTAssertTrue(session.canGoBack)
        try await run("document.getElementById('to-here').click(); 0")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        try await waitForScroll(700, "back in one")
        XCTAssertFalse(session.canGoBack)
        XCTAssertFalse(session.canGoForward)
    }

    func testBackStartsFromTheChapterTheBookWasResumedIn() async throws {
        // The history starts when the tab is selected, before the saved chapter is known.
        session.epubChapterIndices[book.id] = 1
        try await waitForPage("two")
        try await scroll(to: 500)
        try await follow("to-three", to: "three")
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("two")
        try await waitForScroll(500, "back in two")
        XCTAssertFalse(session.canGoBack)
    }

    func testAnOldSearchResultDoesNotMoveThePlaceBackReturnsTo() async throws {
        session.epubSearchReveals[book.id] = EPUBTextRevealRequest(text: "Words of", occurrence: 0)
        try await Task.sleep(for: .milliseconds(300))
        try await scroll(to: 1200)
        try await follow("to-three", to: "three")
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        try await waitForScroll(1200, "back in one")
    }

    func testBackReturnsFromASearchResultInAnotherChapter() async throws {
        try await scroll(to: 700)
        session.setEPUBChapter(2, for: book.id)
        session.epubSearchReveals[book.id] = EPUBTextRevealRequest(text: "Words of three", occurrence: 0)
        try await waitForPage("three")
        try await wait("the result is selected") { try await run("getSelection().toString()") as? String == "Words of three" }
        XCTAssertTrue(session.navigateBack())
        try await waitForPage("one")
        try await waitForScroll(700, "back in one")
    }

    // MARK: - Links to a passage

    /// Selects with a script, copies with the command, and returns the link as it is written in the note.
    private func copyLink(selecting script: String) async throws -> String {
        try await run("{ const r = document.createRange(); \(script); getSelection().removeAllRanges(); getSelection().addRange(r); } 0")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        await session.copyEPUBSelection(in: book, pasteboard: pasteboard)
        let markdown = try XCTUnwrap(pasteboard.string(forType: .string))
        return try XCTUnwrap(WorkspaceLinkParser.parse(markdown: markdown).links.first?.rawTarget)
    }

    private func open(_ link: String) throws {
        let note = folder.appendingPathComponent("Note.md")
        try Data().write(to: note)
        let tab = TabState(workspaceID: book.workspaceID, filePath: note.path)
        if !session.tabs.contains(where: { $0.filePath == note.path }) { session.tabs.append(tab) }
        session.activeLinkIndex?.rebuildSynchronously()
        session.openMarkdownLink(.init(target: link, isWikilink: false, openInNewTab: true), from: tab)
    }

    /// Where the selection is on the screen, and that it starts in the element the link was copied from.
    private func assertShown(_ element: String, _ what: String) async throws {
        try await wait("\(what) is selected") { try await run("!getSelection().isCollapsed && \(element).contains(getSelection().anchorNode)") as? Bool == true }
        let top = try await run("getSelection().getRangeAt(0).getBoundingClientRect().top") as? Double ?? -1
        XCTAssertTrue((40..<360).contains(top), "\(what) is on the screen, at \(top)")
        try await wait("the request is used up") { session.epubSearchReveals[book.id] == nil }
    }

    func testALinkOpensThePassageItWasCopiedFrom() async throws {
        session.setEPUBChapter(1, for: book.id)
        try await waitForPage("two")
        let filler = "document.querySelectorAll('p')[120]"
        let cases = [
            ("a repeated line", "r.selectNodeContents(\(filler))", filler, "&match="),
            ("across paragraphs", "r.setStart(document.getElementById('split').firstChild, 5); r.setEnd(document.getElementById('next').firstChild, 14)",
             "document.getElementById('split')", "text=here.%20Starts%20%28again%29"),
            ("punctuation", "r.selectNodeContents(document.getElementById('next'))", "document.getElementById('next')", "100%25%20more%2C%20%22sure%22%3F"),
            ("no spaces", "r.selectNodeContents(document.getElementById('chinese'))", "document.getElementById('chinese')", "&text=%E4%BB%96"),
            ("inside a tall paragraph", "r.selectNodeContents(document.getElementById('buried'))", "document.getElementById('buried')", "text=Buried%20words")
        ]
        for (what, script, element, part) in cases {
            let link = try await copyLink(selecting: script)
            XCTAssertTrue(link.contains(part), "\(what): \(link)")
            XCTAssertLessThan(link.count, 300, what)
            // From another chapter, then from another place in this one.
            session.setEPUBChapter(0, for: book.id)
            try await waitForPage("one")
            try open(link)
            try await waitForPage("two")
            try await assertShown(element, what)
            try await run("getSelection().removeAllRanges(); 0")
            try await scroll(to: 150)
            try open(link)
            try await assertShown(element, "\(what), again")
            XCTAssertTrue(session.navigateBack())
            try await waitForScroll(150, "back from \(what)")
        }
    }

    func testALinkFindsTheRightStartInWordsThatRepeat() async throws {
        session.setEPUBChapter(1, for: book.id)
        try await waitForPage("two")
        let link = try await copyLink(selecting: "const t = document.getElementById('echo').firstChild; r.setStart(t, 3); r.setEnd(t, 11)")
        try await run("getSelection().removeAllRanges(); 0")
        try open(link)
        try await assertShown("document.getElementById('echo')", "the echo")
        let start = try await run("getSelection().getRangeAt(0).startOffset") as? Int
        XCTAssertEqual(start, 3)
    }

    func testALinkScrollsABoxInsideThePage() async throws {
        try open("Book.epub#chapter=2&text=Boxed%20words")
        try await waitForPage("two")
        try await assertShown("document.getElementById('boxed')", "the boxed words")
        let inside = try await run("""
        (() => { const b = document.getElementById('box').getBoundingClientRect(), w = getSelection().getRangeAt(0).getBoundingClientRect(); return w.top >= b.top && w.bottom <= b.bottom; })()
        """) as? Bool
        XCTAssertEqual(inside, true, "not cut off by the box")
    }

    func testALinkClosesFindSoItCannotMoveThePage() async throws {
        session.openFind()
        session.findQuery = "Enough"
        XCTAssertNotNil(session.epubFindScan(for: book, focused: true))
        try open("Book.epub#chapter=2&text=Buried%20words")
        XCTAssertNil(session.epubFindScan(for: book, focused: true))
        try await waitForPage("two")
        try await assertShown("document.getElementById('buried')", "the passage")
    }

    func testABookThatOpensLateLeavesFindInAnotherTabAlone() throws {
        let note = TabState(workspaceID: book.workspaceID, filePath: folder.appendingPathComponent("Other.md").path)
        session.tabs.append(note)
        session.selectTab(note.id)
        session.openFind()
        session.openEPUBPassage(EPUBTextRevealRequest(text: "Spot"), inChapter: 2, for: book.id)
        XCTAssertTrue(session.isFindPresented)
        XCTAssertEqual(chapter, 2)
    }

    func testBackDropsAPassageThatWasNotShownYet() async throws {
        try open("Book.epub#chapter=3&text=Spot")
        XCTAssertNotNil(session.epubSearchReveals[book.id])
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(chapter, 0)
        XCTAssertNil(session.epubSearchReveals[book.id])
    }

    /// WebKit can say the old page finished after another chapter was asked for.
    private func finishTheOldPageLate() throws {
        window.contentView?.layoutSubtreeIfNeeded()
        let web = try XCTUnwrap(webView)
        let coordinator = try XCTUnwrap(web.navigationDelegate as? EPUBWebView.Coordinator)
        XCTAssertNotNil(coordinator.chapterNavigation, "the next chapter is on its way")
        coordinator.webView(web, didFinish: nil)
    }

    func testAPageThatFinishesLateDoesNotUseUpTheLink() async throws {
        try open("Book.epub#chapter=3&text=Spot")
        try finishTheOldPageLate()
        try await waitForPage("three")
        try await assertShown("document.getElementById('spot')", "the passage")
    }

    func testAPageThatFinishesLateDoesNotUndoBack() async throws {
        try await scroll(to: 700)
        session.setEPUBChapter(2, for: book.id)
        try await waitForPage("three")
        XCTAssertTrue(session.navigateBack())
        try finishTheOldPageLate()
        try await waitForPage("one")
        try await waitForScroll(700, "back in one")
    }

    func testTheSameWordsInTheNextChapterAreStillShown() async throws {
        let request = EPUBTextRevealRequest(text: "Words of")
        session.epubSearchReveals[book.id] = request
        window.contentView?.layoutSubtreeIfNeeded()
        // The first chapter's answer is still on its way.
        session.setEPUBChapter(2, for: book.id)
        session.epubSearchReveals[book.id] = request
        try await waitForPage("three")
        try await assertShown("document.getElementById('a')", "the match")
    }

    func testALinkWhoseWordsAreGoneOpensTheChapter() async throws {
        try open("Book.epub#chapter=3&text=Not%20in%20this%20edition")
        try await waitForPage("three")
        XCTAssertEqual(chapter, 2)
        try await waitForScroll(0, "at the top")
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(chapter, 0)
    }

    func testAPassageIsShownOnlyOnce() async throws {
        try open("Book.epub#chapter=1&text=Spot")
        try await assertShown("document.getElementById('spot')", "the passage")
        try await scroll(to: 150)
        // Another tab, and then this one again.
        window.contentView = nil
        window.contentView = NSHostingView(rootView: Reader(session: session, tabID: book.id))
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitForPage("one")
        try await waitForScroll(150, "the reader's own place")
    }

    func testTheRightClickMenuCopiesASelection() async throws {
        let page = try XCTUnwrap(webView as? EPUBPageView)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        func menu() -> [NSMenuItem] {
            let menu = NSMenu()
            menu.addItem(withTitle: "Copy", action: nil, keyEquivalent: "")
            page.willOpenMenu(menu, with: event)
            return menu.items
        }
        XCTAssertEqual(menu().map(\.title), ["Copy", "", "Add Bookmark"], "nothing is selected")
        try await run("getSelection().selectAllChildren(document.getElementById('a')); 0")
        try await wait("the selection is known") { page.hasSelection }
        let items = menu()
        XCTAssertEqual(items.map(\.title), ["Copy with Source", "Copy", "", "Add Bookmark"])
        let pasteboard = NSPasteboard(name: .init("link-\(book.id)"))
        defer { pasteboard.releaseGlobally() }
        _ = page.perform(try XCTUnwrap(items[0].action), with: items[0])
        try await wait("it is copied") { pasteboard.string(forType: .string)?.hasPrefix("> Words of one\n\n") == true }
        try await follow("to-three", to: "three")
        XCTAssertEqual(menu().map(\.title), ["Copy", "", "Add Bookmark"], "the selection went with its page")
        page.hasSelection = true
        page.onCopyWithSource = nil
        XCTAssertEqual(menu().map(\.title), ["Copy", "", "Add Bookmark"], "a picture has no command")
    }

    // MARK: - Bookmarks

    private var bookmarks: [EPUBAnnotation] { session.activeEPUBAnnotations().filter { $0.kind == .bookmark } }

    /// Right-clicks an element where it can be seen, and returns the reader's own command, if the menu has one.
    private func bookmarkItem(on id: String) async throws -> NSMenuItem? {
        try await run("""
        (() => {
            const box = document.getElementById('\(id)').getBoundingClientRect();
            document.getElementById('\(id)').dispatchEvent(new MouseEvent('contextmenu', {
                bubbles: true, clientX: box.left + Math.min(20, box.width / 2), clientY: Math.min(box.top + box.height / 2, innerHeight - 20)
            }));
        })(); 0
        """)
        // Whatever the page reported before this answer has arrived by now, also on a slow machine.
        try await run("0")
        try await Task.sleep(for: .milliseconds(100))
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let menu = NSMenu()
        try XCTUnwrap(webView as? EPUBPageView).willOpenMenu(menu, with: event)
        return menu.items.first { $0.title.hasSuffix("Bookmark") }
    }

    private func choose(_ item: NSMenuItem?) async throws {
        let item = try XCTUnwrap(item)
        let count = bookmarks.count
        _ = (item.target as? NSObject)?.perform(try XCTUnwrap(item.action), with: item)
        try await wait("\(item.title) takes effect") { bookmarks.count != count }
        // The page hears of it next, and then draws again.
        try await Task.sleep(for: .milliseconds(200))
    }

    func testARightClickBookmarksTheParagraph() async throws {
        try await run("document.getElementById('spot').scrollIntoView({ block: 'center' }); 0")
        try await Task.sleep(for: .milliseconds(200))
        let before = try await run("scrollY") as? Double
        let add = try await bookmarkItem(on: "spot")
        XCTAssertEqual(add?.title, "Add Bookmark")
        try await choose(add)

        let made = try XCTUnwrap(bookmarks.first)
        XCTAssertEqual(made.quotedText, "Spot")
        XCTAssertEqual(made.chapterIndex, 0)
        XCTAssertEqual(try coordinator.store.fetchEPUBAnnotations(forFilePath: book.fileURL.path).map(\.kind), [.bookmark])
        let marks = try await run("document.querySelectorAll('mark').length") as? Int
        XCTAssertEqual(marks, 0, "it is not drawn as a highlight")
        let after = try await run("scrollY") as? Double
        XCTAssertEqual(after, before)

        // From another chapter, and with a highlight splitting the text before it.
        try await run("scrollTo(0, 0); 0")
        try await highlight()
        session.setEPUBChapter(2, for: book.id)
        try await waitForPage("three")
        session.jumpToEPUBAnnotation(made)
        try await waitForPage("one")
        try await wait("the bookmark is reached") {
            let top = try await spotTop()
            return top >= 40 && top < 120
        }

        let remove = try await bookmarkItem(on: "spot")
        XCTAssertEqual(remove?.title, "Remove Bookmark")
        try await choose(remove)
        XCTAssertEqual(bookmarks, [])
        XCTAssertEqual(session.activeEPUBAnnotations().count, 1, "the highlight stays")
        session.undoManager(for: book.id).undo()
        XCTAssertEqual(bookmarks, [made])
        let other = try await bookmarkItem(on: "to-top")
        XCTAssertEqual(other?.title, "Add Bookmark", "only the bookmarked paragraph offers to remove it")
    }

    func testABookmarkQuotesTheStartOfTheWholeParagraph() async throws {
        session.setEPUBChapter(1, for: book.id)
        try await waitForPage("two")
        for id in ["next", "tall"] {
            try await run("document.getElementById('\(id)').scrollIntoView(); 0")
            try await choose(bookmarkItem(on: id))
        }
        let quotes = bookmarks.map(\.quotedText)
        XCTAssertEqual(quotes.first, "Starts (again) & costs 100% more, \"sure\"?")
        let sentence = "Long running text without a break. "
        XCTAssertEqual(quotes.last, String(repeating: sentence, count: 3) + "Long running", "cut between words")
    }

    func testAPageWithoutTextCanBeBookmarked() async throws {
        try await run("document.body.innerHTML = '<div id=\"cover\" style=\"height: 200px\"></div>'; 0")
        try await choose(bookmarkItem(on: "cover"))
        XCTAssertEqual(bookmarks.map(\.displayExcerpt), ["Bookmark"])
        try await wait("the page knows its bookmark") {
            try await bookmarkItem(on: "cover")?.title == "Remove Bookmark"
        }
    }

    func testAPageOutsideTheChaptersHasNoBookmarkCommand() async throws {
        try await follow("to-notes", to: "notes")
        let outside = try await bookmarkItem(on: "a")
        XCTAssertNil(outside)
        try await follow("to-one", to: "one")
        let inside = try await bookmarkItem(on: "a")
        XCTAssertNotNil(inside)
    }

    func testAPageOutsideTheChaptersSavesNothing() async throws {
        try await highlight()
        XCTAssertEqual(session.epubAnnotationsByTab[book.id]?.count, 1)
        try await run("scrollTo(0, 300); 0")
        try await wait("the place is saved") { abs((session.epubInitialScrollY(for: book.id) ?? 0) - 300) < 2 }

        try await follow("to-notes", to: "notes")
        let marks = try await run("document.querySelectorAll('mark.pp-epub-ann').length") as? Int
        XCTAssertEqual(marks, 0, "the chapter's highlights don't belong here")
        try await run("scrollTo(0, 900); 0")
        try await highlight()
        XCTAssertEqual(chapter, 0)
        XCTAssertEqual(session.epubInitialScrollY(for: book.id) ?? 0, 300, accuracy: 2)
        XCTAssertEqual(session.epubAnnotationsByTab[book.id]?.count, 1)

        // Highlights work again once a link leads back to the chapter.
        try await follow("to-one", to: "one")
        let restored = try await run("document.querySelectorAll('mark.pp-epub-ann').length") as? Int
        XCTAssertEqual(restored, 1)
    }

    func testAHighlightOrSearchResultLeadsBackFromAPageOutsideTheChapters() async throws {
        try await highlight()
        let made = try XCTUnwrap(session.epubAnnotationsByTab[book.id]?.first)
        try await follow("to-notes", to: "notes")
        session.jumpToEPUBAnnotation(made)
        try await waitForPage("one")

        try await follow("to-notes", to: "notes")
        session.epubSearchReveals[book.id] = EPUBTextRevealRequest(text: "Words of one", occurrence: 0)
        try await waitForPage("one")
        let found = try await run("getSelection().toString()") as? String
        XCTAssertEqual(found, "Words of one")
    }

    func testALateReportFromThePageBeforeIsIgnored() async throws {
        try await follow("to-three", to: "three")
        let place = session.epubInitialScrollY(for: book.id)
        for (name, saved) in [("one", place), ("three", 77)] {
            _ = try await XCTUnwrap(webView).callAsyncJavaScript(
                "webkit.messageHandlers.epubBridge.postMessage({ type: 'position', cfi: '', scrollY: 77, scrollRatio: 0.1, page });",
                arguments: ["page": page(name).absoluteString], contentWorld: EPUBWebView.Coordinator.readerWorld
            )
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(session.epubInitialScrollY(for: book.id), saved, "reported by \(name)")
        }
    }

    func testAnOldSearchResultDoesNotMoveTheLinkedPage() async throws {
        session.epubSearchReveals[book.id] = EPUBTextRevealRequest(text: "Words of", occurrence: 0)
        try await Task.sleep(for: .milliseconds(300))
        try await follow("to-three", to: "three")
        let top = try await spotTop()
        XCTAssertLessThan(top, 120)
        XCTAssertGreaterThanOrEqual(top, 40)
    }
}

/// The reader, connected to the session the way the workspace window connects it.
private struct Reader: View {
    let session: WorkspaceSessionController
    let tabID: UUID

    var body: some View {
        if let document = session.epubDocuments[tabID] {
            EPUBReaderView(
                document: document,
                chapterIndex: Binding(
                    get: { session.epubChapterIndices[tabID, default: 0] },
                    set: { session.setEPUBChapter($0, for: tabID) }
                ),
                initialCFI: session.epubInitialCFI(for: tabID),
                initialScrollY: session.epubInitialScrollY(for: tabID),
                initialScrollRatio: session.epubInitialScrollRatio(for: tabID),
                annotations: session.epubAnnotationsByTab[tabID] ?? [],
                applySelectionRequest: session.epubApplyAnnotationRequest,
                revealAnnotationRequest: session.epubRevealAnnotationRequest,
                revealRequest: session.epubSearchReveals[tabID],
                spotRequest: session.epubSpotRequests[tabID],
                onTextRevealed: { session.finishEPUBReveal($1, inChapter: $0, for: tabID) },
                onPositionChanged: { chapter, cfi, scrollY, ratio in
                    session.updateEPUBPosition(
                        chapterIndex: chapter, cfi: cfi, scrollOffsetY: scrollY, scrollRatio: ratio, for: tabID
                    )
                },
                onJumpWithinChapter: { session.recordEPUBJumpWithinChapter(for: tabID) },
                onOutsideChapters: { session.setEPUBOutsideChapters($0, for: tabID) },
                selectionReader: session.epubSelectionReader(for: tabID),
                onCopyWithSource: { Task { await session.copyEPUBSelection(in: session.tabs[0], pasteboard: .init(name: .init("link-\(tabID)"))) } },
                onCreateAnnotation: { session.addEPUBAnnotation($0, for: tabID) },
                onDeleteAnnotation: { session.deleteEPUBAnnotation($0, for: tabID) }
            )
            .environment(\.documentTopInset, 40)
        }
    }
}
