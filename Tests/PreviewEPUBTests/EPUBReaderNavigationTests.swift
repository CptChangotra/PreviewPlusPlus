import AppKit
import PDFKit
import PreviewCore
import WebKit
@testable import PreviewEPUB
import XCTest

final class EPUBReaderNavigationTests: XCTestCase {
    @MainActor
    func testUpDownScrollChapterAndLeftRightSwitchChapters() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        let markup = """
        <html xmlns="http://www.w3.org/1999/xhtml" style="overflow: hidden !important; height: 100px !important">
          <head><title>Test chapter</title></head>
          <body style="overflow: hidden !important; height: 100px !important">
            \(String(repeating: "<p>Example EPUB paragraph with enough text to scroll vertically across the full chapter.</p>", count: 100))
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        var chapterSteps: [Int] = []
        coordinator.onChapterStep = { delta in
            chapterSteps.append(delta)
        }
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "XHTML loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        let overflow = try await webView.evaluateJavaScript("getComputedStyle(document.documentElement).overflowY") as? String
        let styleNamespace = try await webView.evaluateJavaScript("document.getElementById('previewpp-epub-style').namespaceURI") as? String
        XCTAssertEqual(overflow, "auto")
        XCTAssertEqual(styleNamespace, "http://www.w3.org/1999/xhtml")

        // ArrowDown and ArrowUp scroll the chapter vertically.
        let initialScroll = try await webView.evaluateJavaScript("window.scrollTo(0, 120); Math.round(window.scrollY)") as? Int
        XCTAssertEqual(initialScroll, 120)
        let scrollOffsets = try await webView.evaluateJavaScript("""
        ['ArrowDown', 'ArrowUp'].map(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
            return Math.round(window.scrollY);
        });
        """) as? [Int]
        XCTAssertEqual(scrollOffsets, [168, 120])

        // ArrowLeft and ArrowRight switch chapters via bridge instead of scrolling horizontally.
        let stepDelivered = expectation(description: "Left/Right chapter steps delivered")
        stepDelivered.expectedFulfillmentCount = 2
        coordinator.onChapterStep = { delta in
            chapterSteps.append(delta)
            stepDelivered.fulfill()
        }
        _ = try await webView.evaluateJavaScript("""
        ['ArrowLeft', 'ArrowRight'].forEach(key => {
            document.body.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
        });
        """)
        await fulfillment(of: [stepDelivered], timeout: 5)
        XCTAssertEqual(chapterSteps, [-1, 1])

        // Modified arrows (Shift / Cmd / Opt) are not hijacked.
        let intercepted = try await webView.evaluateJavaScript("""
        [
            new KeyboardEvent('keydown', { key: 'ArrowRight', shiftKey: true, bubbles: true, cancelable: true }),
            new KeyboardEvent('keydown', { key: 'ArrowLeft', metaKey: true, bubbles: true, cancelable: true }),
            new KeyboardEvent('keydown', { key: 'ArrowDown', metaKey: true, bubbles: true, cancelable: true })
        ].map(event => {
            document.body.dispatchEvent(event);
            return event.defaultPrevented;
        });
        """) as? [Bool]
        let finalOffset = try await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        XCTAssertEqual(intercepted, [false, false, false])
        XCTAssertEqual(finalOffset, 120)
    }

    /// Opens a chapter long enough to scroll, set up as the reader sets it up.
    @MainActor
    private func openLongChapter(topInset: CGFloat = 0) async throws -> (WKWebView, EPUBWebView.Coordinator) {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        addTeardownBlock { try? FileManager.default.removeItem(at: chapter) }
        try """
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Long</title></head>
        <body>\(String(repeating: "<p>A paragraph of the chapter.</p>", count: 100))</body></html>
        """.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        coordinator.topInset = topInset
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        addTeardownBlock { @MainActor in EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "XHTML loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)
        withExtendedLifetime(observer) {}
        return (webView, coordinator)
    }

    /// WebKit keeps a page's first scroll bar until it is rebuilt, which left the stock wide one under the controls.
    @MainActor
    func testChapterGetsTheSlimScrollBarStartingBelowTheControls() async throws {
        let (webView, _) = try await openLongChapter(topInset: 52)

        let gutter = try await webView.evaluateJavaScript("window.innerWidth - document.documentElement.clientWidth") as? Int
        XCTAssertEqual(gutter, Int(ThinScroller.width))
        let css = try await webView.evaluateJavaScript(
            "document.getElementById('previewpp-scroller-style')?.textContent ?? ''"
        ) as? String
        XCTAssertTrue(try XCTUnwrap(css).contains("body::-webkit-scrollbar-track { margin-top: 52.0px; }"))
    }

    /// The reader scrolls one long page in the theme's colours. Paper gets every paragraph, in black.
    @MainActor
    func testPrintingAChapterInDarkModePrintsAllOfItInBlack() async throws {
        let (webView, _) = try await openLongChapter(topInset: 52)
        try await apply(isSystemDark: true, topInset: 52, to: webView)
        let window = NSWindow(contentRect: webView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        defer { window.contentView = nil; window.close() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        let reader = EPUBSelectionReader()
        reader.webView = webView
        let operation = try XCTUnwrap(reader.printOperation(title: "Book", info: info))
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        for _ in 0..<200 where PDFDocument(url: file) == nil { try await Task.sleep(for: .milliseconds(25)) }

        let printed = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertGreaterThan(printed.pageCount, 1)
        XCTAssertLessThan(printed.pageCount, 12)
        let text = try XCTUnwrap(printed.string)
        XCTAssertEqual(text.components(separatedBy: "A paragraph of the chapter.").count - 1, 100)
        // Each character of the first page: its colour as printed.
        let page = try XCTUnwrap(printed.page(at: 0)?.attributedString)
        let color = try XCTUnwrap(page.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        XCTAssertLessThan(try XCTUnwrap(color.usingColorSpace(.deviceGray)).whiteComponent, 0.2)
    }

    @MainActor
    private func apply(
        isSystemDark: Bool, topInset: CGFloat = 0, usesOverlayScrollers: Bool = false, to webView: WKWebView
    ) async throws {
        let config = EPUBPaginationScript.RenderConfiguration(
            fontScalePercent: 100, appearance: .default, isSystemDark: isSystemDark, isHighContrast: false,
            topInset: topInset, usesOverlayScrollers: usesOverlayScrollers
        )
        _ = try await webView.evaluateJavaScript(
            EPUBWebView.Coordinator.typographyScript(config), in: nil, contentWorld: EPUBWebView.Coordinator.readerWorld
        )
    }

    /// A new page colour rebuilds the scroll bar, which lays the page out twice.
    @MainActor
    func testRebuildingTheScrollBarKeepsThePlaceInTheChapter() async throws {
        let (webView, _) = try await openLongChapter(topInset: 52)
        let atEnd = try await webView.evaluateJavaScript("window.scrollTo(0, 1e6); window.scrollY") as? Double

        try await apply(isSystemDark: true, topInset: 52, to: webView)
        let css = try await webView.evaluateJavaScript("document.getElementById('previewpp-scroller-style').textContent") as? String
        XCTAssertTrue(try XCTUnwrap(css).contains("rgba(255, 255, 255, 0.26)"))
        let afterwards = try await webView.evaluateJavaScript("window.scrollY") as? Double
        XCTAssertEqual(afterwards, atEnd)
    }

    /// With auto-hiding scroll bars the thumb shows while the page moves, then goes.
    @MainActor
    func testAutoHidingScrollBarShowsOnlyWhileThePageMoves() async throws {
        let (webView, _) = try await openLongChapter()
        // As when the Mac's setting changes under an open book.
        try await apply(isSystemDark: true, usesOverlayScrollers: true, to: webView)
        let knob = "document.documentElement.style.getPropertyValue('--previewpp-knob')"
        try await Task.sleep(for: .milliseconds(1300))
        let atRest = try await webView.evaluateJavaScript(knob) as? String
        XCTAssertEqual(atRest, "")

        _ = try await webView.evaluateJavaScript("dispatchEvent(new Event('scroll')); 0")
        let moving = try await webView.evaluateJavaScript(knob) as? String
        XCTAssertEqual(moving, "rgba(255, 255, 255, 0.26)")

        try await Task.sleep(for: .milliseconds(1300))
        let stopped = try await webView.evaluateJavaScript(knob) as? String
        XCTAssertEqual(stopped, "")
    }

    @MainActor
    func testReaderReportsTheSelectedTextAndWhenItIsCleared() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        try """
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Selection</title></head>
        <body><p id="a">First words.</p><p id="b">Second words.</p></body></html>
        """.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }
        let loaded = expectation(description: "XHTML loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        // Moving straight from one selection to another must report the new text too.
        for (script, expected) in [
            ("getSelection().selectAllChildren(document.getElementById('a')); 0", "First words."),
            ("getSelection().selectAllChildren(document.getElementById('b')); 0", "Second words."),
            ("getSelection().removeAllRanges(); 0", "")
        ] {
            let reported = expectation(description: "Reported “\(expected)”")
            reported.assertForOverFulfill = false
            coordinator.onSelectedTextChanged = { if $0 == expected { reported.fulfill() } }
            _ = try await webView.evaluateJavaScript(script)
            await fulfillment(of: [reported], timeout: 5)
        }
    }

    @MainActor
    func testANewPageAndAClosedReaderClearTheSelection() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = EPUBWebView.Coordinator()
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        webView.navigationDelegate = coordinator
        coordinator.rootDirectoryURL = folder
        let reader = EPUBSelectionReader()
        reader.webView = webView
        coordinator.selectionReader = reader
        var hasSelection = true
        for name in ["one", "two"] {
            let page = folder.appendingPathComponent("\(name).xhtml")
            try "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(name)</p></body></html>"
                .write(to: page, atomically: true, encoding: .utf8)
            hasSelection = true
            let cleared = expectation(description: "Cleared for \(name)")
            cleared.assertForOverFulfill = false
            coordinator.onSelectionChanged = {
                hasSelection = $0
                if !$0 { cleared.fulfill() }
            }
            webView.loadFileURL(page, allowingReadAccessTo: folder)
            await fulfillment(of: [cleared], timeout: 15)
        }

        hasSelection = true
        let replacement = WKWebView(frame: .zero)
        reader.webView = replacement
        EPUBWebView.dismantleNSView(webView, coordinator: coordinator)
        XCTAssertFalse(hasSelection)
        XCTAssertTrue(reader.webView === replacement, "a tab that moved keeps its new page")
        EPUBWebView.dismantleNSView(replacement, coordinator: coordinator)
        XCTAssertNil(reader.webView)
    }

    func testOPFPackageParserExtractsMetadataAndChapters() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("opf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let opfXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Book Title</dc:title>
            <dc:creator>Author Name</dc:creator>
          </metadata>
          <manifest>
            <item id="p1" href="page1.xhtml" media-type="application/xhtml+xml"/>
            <item id="p2" href="page2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="p1"/>
            <itemref idref="p2"/>
          </spine>
        </package>
        """
        let parsed = OPFPackageParser.parse(data: Data(opfXML.utf8), opfDirectory: tmp, bookRoot: tmp)
        XCTAssertEqual(parsed.title, "Book Title")
        XCTAssertEqual(parsed.author, "Author Name")
        XCTAssertEqual(parsed.chapters.count, 2)
    }

    @MainActor
    func testEPUBAnnotationsRenderCreateViaSelectionAndScrollIntoView() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        let markup = """
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Annotations</title></head>
          <body>
            <p id="p1">First paragraph with highlighted sentence inside the book.</p>
            <p id="p2">Second paragraph with underlined words to annotate cleanly.</p>
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        var createdAnnotations: [(EPUBAnnotationKind, EPUBAnnotationColor, String, String, String)] = []
        let createdExpectation = expectation(description: "Selection converted to annotation")
        coordinator.onCreateAnnotation = { kind, color, startCFI, endCFI, quote in
            createdAnnotations.append((kind, color, startCFI, endCFI, quote))
            createdExpectation.fulfill()
        }
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "Loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        // Select text in #p1 and invoke __ppApplySelectionAnnotation
        let triggered = try await webView.evaluateJavaScript("""
        (() => {
          const textNode = document.getElementById('p1').firstChild;
          const r = document.createRange();
          r.setStart(textNode, 6);
          r.setEnd(textNode, 15);
          const sel = window.getSelection();
          sel.removeAllRanges();
          sel.addRange(r);
          return true;
        })()
        """) as? Bool
        XCTAssertEqual(triggered, true)
        coordinator.applySelectionAnnotation(.highlight, color: .green, in: webView)
        await fulfillment(of: [createdExpectation], timeout: 5)
        XCTAssertEqual(createdAnnotations.count, 1)
        XCTAssertEqual(createdAnnotations[0].0, .highlight)
        XCTAssertEqual(createdAnnotations[0].1, .green)
        XCTAssertEqual(createdAnnotations[0].4, "paragraph")

        // Render persisted stacked annotations (highlight + underline) cleanly in DOM and scroll to it.
        let ann = EPUBAnnotation(
            filePath: chapter.path,
            chapterIndex: 0,
            startCFI: createdAnnotations[0].2,
            endCFI: createdAnnotations[0].3,
            quotedText: createdAnnotations[0].4,
            kind: .highlight,
            color: .green
        )
        coordinator.annotations = [ann]
        coordinator.applyTypographyCSS(to: webView)
        let markText = try await webView.evaluateJavaScript("document.querySelector('mark.pp-epub-ann')?.textContent") as? String
        let markKind = try await webView.evaluateJavaScript("document.querySelector('mark.pp-epub-ann')?.dataset.ppKind") as? String
        XCTAssertEqual(markText, "paragraph")
        XCTAssertEqual(markKind, "highlight")

        coordinator.scrollToAnnotation(id: ann.id, in: webView)
    }

    @MainActor
    func testSelectingToolDoesNotScrollAndExactScrollYRestoresOnLoad() async throws {
        _ = NSApplication.shared
        let chapter = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).xhtml")
        defer { try? FileManager.default.removeItem(at: chapter) }
        let markup = """
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Scroll Stability</title></head>
          <body>
            \(String(repeating: "<p>Paragraph text repeated to create a long scrollable EPUB chapter for scroll checks.</p>", count: 90))
          </body>
        </html>
        """
        try markup.write(to: chapter, atomically: true, encoding: .utf8)

        let coordinator = EPUBWebView.Coordinator()
        coordinator.targetScrollY = 237
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }

        let loaded = expectation(description: "Chapter loaded")
        let observer = ChapterLoadObserver(coordinator: coordinator, didFinish: { loaded.fulfill() })
        webView.navigationDelegate = observer
        webView.loadFileURL(chapter, allowingReadAccessTo: chapter)
        await fulfillment(of: [loaded], timeout: 15)

        let restoredY = try await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        XCTAssertEqual(restoredY, 237)
        XCTAssertNil(coordinator.targetScrollY)

        // Arming an annotation tool and cycling color must NOT move scrollY by even 1 px.
        coordinator.activeTool = .highlight
        coordinator.applyTypographyCSS(to: webView)
        let afterToolY = try await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        XCTAssertEqual(afterToolY, 237)

        coordinator.highlightColor = .pink
        coordinator.applyTypographyCSS(to: webView)
        let afterColorY = try await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        XCTAssertEqual(afterColorY, 237)
    }
}

@MainActor
private final class ChapterLoadObserver: NSObject, WKNavigationDelegate {
    let coordinator: EPUBWebView.Coordinator
    let didFinish: () -> Void

    init(coordinator: EPUBWebView.Coordinator, didFinish: @escaping () -> Void) {
        self.coordinator = coordinator
        self.didFinish = didFinish
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        coordinator.webView(webView, didFinish: navigation)
        didFinish()
    }
}
