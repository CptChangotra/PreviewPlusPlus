import AppKit
import XCTest
@testable import PreviewMarkdown

final class MarkdownRedesignTests: XCTestCase {
    func testSharedEmphasisAndSourceLines() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "LivePreview", withExtension: "md", subdirectory: "Fixtures"))
        let text = try String(contentsOf: url, encoding: .utf8)
        let ns = text as NSString
        let tokens = MarkdownSyntaxHighlighter().tokenize(text)
        let strong = try XCTUnwrap(tokens.first { $0.kind == .bold })
        XCTAssertEqual(ns.substring(with: strong.range), "**Sharp / Portfolio (`cptchangotra.html`):**")
        XCTAssertEqual(tokens.filter { $0.kind == .math }.map { ns.substring(with: $0.range) }, ["$a*b$", "$a$", "$b$"])
        XCTAssertEqual(tokens.filter { $0.kind == .italic }.count, 1)
        XCTAssertEqual(tokens.filter { $0.kind == .boldItalic }.count, 1)
        var context = MarkdownHTMLRenderContext()
        context.mapsSourceLines = true
        let html = MarkdownHTMLRenderer(context: context).renderBodyHTML(text)
        XCTAssertTrue(html.contains("<strong>Sharp / Portfolio (<code>cptchangotra.html</code>):</strong> #0a0a0a"))
        XCTAssertTrue(html.contains("data-md-line=\"7\""))
        XCTAssertTrue(html.contains("left | right"))
        XCTAssertTrue(html.contains("snake_case_word"))
        XCTAssertTrue(html.contains("<details"))
        XCTAssertTrue(html.contains("First<br>"))
    }

    func testStatisticsExcludeYAMLAndHandleSelection() {
        let source = "---\ntitle: Some title\n---\nHello beautiful world"
        let counts = MarkdownStatistics(text: source, selection: (source as NSString).range(of: "Hello beautiful"))
        XCTAssertEqual(counts.words, 3)
        XCTAssertEqual(counts.selected, 2)
        XCTAssertEqual(counts.characters, source.count)
        XCTAssertNil(MarkdownFrontMatter.rows("---\nmissing colon\n---"))
        XCTAssertTrue(MarkdownFrontMatter.html("---\na: <b>\n---", expanded: false).contains("&lt;b&gt;"))
    }

    func testIgnoredIdentifiersAndProse() {
        let text = "Read fooBar snake_case foo-bar file.ext src/file v42 [label](relative) today"
        let ranges = MarkdownSyntaxHighlighter().ignoredSpellCheckRanges(in: text)
        for word in ["fooBar", "snake_case", "foo-bar", "file.ext", "src/file", "v42", "relative"] {
            XCTAssertTrue(ranges.contains { NSLocationInRange((text as NSString).range(of: word).location, $0) }, word)
        }
        XCTAssertFalse(ranges.contains { NSLocationInRange((text as NSString).range(of: "today").location, $0) })
    }

    @MainActor
    func testReadableWidthAndNarrowSplit() {
        _ = NSApplication.shared
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1100, height: 500))
        let view = MarkdownNSTextView()
        view.textContainerInset = NSSize(width: 24, height: 24)
        let host = MarkdownSplitContentView(textView: view)
        scroll.documentView = host
        host.updateLayout()
        let count = host.measurementCount
        scroll.setFrameSize(NSSize(width: 910, height: 500))
        host.updateLayout()
        XCTAssertEqual(host.measurementCount, count)
        XCTAssertEqual(view.textContainer?.size.width, 700)
        host.contentWidth = .fullWidth
        host.updateLayout()
        XCTAssertGreaterThan(view.frame.width, 748)
        host.setShowsPreview(true)
        host.ratio = 0.1
        host.updateLayout()
        XCTAssertEqual(view.frame.width, 300)
        scroll.setFrameSize(NSSize(width: 680, height: 500))
        host.updateLayout()
        XCTAssertFalse(host.splitVisible)
        XCTAssertTrue(host.showsPreview)
        scroll.setFrameSize(NSSize(width: 810, height: 500))
        host.updateLayout()
        XCTAssertTrue(host.splitVisible)
    }

    @MainActor
    func testGlyphHidingAndListCommandsKeepRawText() throws {
        _ = NSApplication.shared
        let source = "Intro\n**bold**\n- [ ] task"
        let editor = MarkdownEditorView(text: .constant(source))
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        coordinator.applyHighlighting(to: view, cursor: 0)
        let layout = try XCTUnwrap(view.layoutManager)
        let marker = (source as NSString).range(of: "**").location
        XCTAssertTrue(layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: marker)).contains(.null))
        view.setSelectedRange(NSRange(location: marker + 2, length: 0))
        coordinator.applyHighlighting(to: view, cursor: marker + 2)
        XCTAssertFalse(layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: marker)).contains(.null))
        XCTAssertEqual(view.string, source)
        XCTAssertFalse(view.isolatedUndoManager.canUndo)
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: "task").location, length: 0))
        XCTAssertTrue(view.handleListCommand(#selector(NSResponder.insertTab(_:))))
        XCTAssertTrue(view.string.hasSuffix("  - [ ] task"))
        XCTAssertTrue(view.handleListCommand(#selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(view.string, source)
    }

    @MainActor
    func testOfflineLiveMathAndInvalidFallback() async throws {
        _ = NSApplication.shared
        let renderer = MarkdownLiveRenderer()
        let keys = ["$x^2$", "$\\frac{$"].map {
            MarkdownLiveRenderer.Element(source: $0, kind: .math, width: 0, size: 16, dark: false, expanded: nil)
        }
        try await renderer.render(keys)
        guard case .image(let image) = renderer.value(for: keys[0]) else { return XCTFail("No image") }
        XCTAssertGreaterThan(image.size.width, 4)
        guard case .invalid = renderer.value(for: keys[1]) else { return XCTFail("Invalid TeX rendered") }
    }

    @MainActor
    func testSplitRevealUsesUTF16OffsetsAndRejectsStaleLines() {
        _ = NSApplication.shared
        let view = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        let host = MarkdownSplitContentView(textView: view)
        view.string = "🐈\r\nα\nthird"
        host.reveal(line: 3)
        XCTAssertEqual(view.selectedRange().location, 6)
        view.string = "🦊e\u{301}\nsecond"
        host.reveal(line: 2)
        XCTAssertEqual(view.selectedRange().location, 5)
        host.reveal(line: 3)
        XCTAssertEqual(view.selectedRange().location, 5)
    }

    @MainActor
    private func makeEditor(_ source: String, editable: Bool = true, onLink: @escaping (MarkdownRenderedLinkClick) -> Void)
        -> (MarkdownNSTextView, NSWindow, MarkdownEditorView.Coordinator) {
        _ = NSApplication.shared
        let editor = MarkdownEditorView(text: .constant(source), controller: MarkdownEditorController(), onLinkClick: onLink)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        view.isEditable = editable
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (view, window, coordinator)
    }

    @MainActor
    private func point(of needle: String, in view: MarkdownNSTextView) throws -> NSPoint {
        let layout = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
        let glyphs = layout.glyphRange(forCharacterRange: (view.string as NSString).range(of: needle), actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        return NSPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
    }

    @MainActor
    private func click(_ point: NSPoint, in view: MarkdownNSTextView, dragTo end: NSPoint? = nil) throws {
        let window = try XCTUnwrap(view.window)
        func event(_ type: NSEvent.EventType, _ location: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(location, to: nil), modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        if let end { window.postEvent(try event(.leftMouseDragged, end), atStart: false) }
        window.postEvent(try event(.leftMouseUp, end ?? point), atStart: false)
        view.mouseDown(with: try event(.leftMouseDown, point))
    }

    /// A hidden `#` used to be laid out at the end of the line above, so the heading lost its space above and stuck
    /// to a block over it, then jumped down once the cursor showed the `#`.
    @MainActor
    func testHeadingKeepsItsSpaceAboveWhetherOrNotItsMarkIsHidden() throws {
        let source = "---\nname: Dijkstra\ntags: [a, b]\n---\n# Shortest paths\n\nBody"
        let ns = source as NSString
        let mark = ns.range(of: "# Shortest").location, closing = ns.range(of: "---\n#").location
        func measure(cursor: Int) throws -> (lineStart: Int, gap: CGFloat, top: CGFloat) {
            let (view, window, coordinator) = makeEditor(source) { _ in }
            defer { window.close() }
            view.setSelectedRange(NSRange(location: cursor, length: 0))
            coordinator.applyHighlighting(to: view, cursor: cursor)
            let layout = try XCTUnwrap(view.layoutManager)
            layout.ensureLayout(for: try XCTUnwrap(view.textContainer))
            var glyphs = NSRange()
            let heading = layout.glyphIndexForCharacter(at: ns.range(of: "Shortest").location)
            let used = layout.lineFragmentUsedRect(forGlyphAt: heading, effectiveRange: &glyphs)
            let above = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: closing), effectiveRange: nil)
            return (layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location, used.minY - above.maxY, used.minY)
        }
        let hidden = try measure(cursor: 0), shown = try measure(cursor: mark + 4)
        XCTAssertEqual(hidden.lineStart, mark, "the hidden # stays on the heading's line")
        XCTAssertEqual(hidden.top, shown.top, accuracy: 0.5, "the heading stays put when the cursor enters it")
        XCTAssertGreaterThan(hidden.gap, MarkdownBlockMetrics.margin + MarkdownBlockMetrics.padding + 16, "space between the block and the heading")
    }

    @MainActor
    func testClickFollowsRenderedLinkInEditAndReadOnly() throws {
        let source = "Intro\nSee [[Plan|the plan]] and [local](Other.md) or [top](#intro) now."
        for editable in [true, false] {
            var clicks: [MarkdownRenderedLinkClick] = []
            let (view, window, coordinator) = makeEditor(source, editable: editable) { clicks.append($0) }
            defer { window.close() }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            coordinator.applyHighlighting(to: view, cursor: 0)

            for needle in ["the plan", "local", "top"] { try click(try point(of: needle, in: view), in: view) }
            XCTAssertEqual(clicks.map(\.target), ["Plan", "Other.md", "#intro"])
            XCTAssertEqual(clicks.map(\.isWikilink), [true, false, false])
            XCTAssertEqual(clicks.map(\.openInNewTab), [false, false, false])

            XCTAssertNil(view.renderedLink(at: try point(of: "See", in: view)))
            let end = try point(of: "now.", in: view)
            XCTAssertNil(view.renderedLink(at: NSPoint(x: end.x + 200, y: end.y)), "Blank space after the line is not a link")
        }
    }

    @MainActor
    func testClickInLinkBeingEditedPlacesCaretAndDragSelects() throws {
        let source = "Intro\nSee [[Plan]] now."
        var clicks = 0
        let (view, window, coordinator) = makeEditor(source) { _ in clicks += 1 }
        defer { window.close() }
        let link = (source as NSString).range(of: "Plan")

        coordinator.applyHighlighting(to: view, cursor: 0)
        try click(try point(of: "Plan", in: view), in: view, dragTo: try point(of: "now", in: view))
        XCTAssertEqual(clicks, 0)
        XCTAssertGreaterThan(view.selectedRange().length, 0)

        view.setSelectedRange(NSRange(location: link.location + 1, length: 0))
        coordinator.applyHighlighting(to: view, cursor: link.location + 1)
        XCTAssertNil(view.renderedLink(at: try point(of: "Plan", in: view)))
        try click(try point(of: "Plan", in: view), in: view)
        XCTAssertEqual(clicks, 0)
    }

    @MainActor
    func testCopyingCodeReportsItAndLeavesOutTheFence() throws {
        let saved = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        }
        let source = "Intro\n\n```swift\nlet a = 1\nlet b = 2\n```\n"
        let (view, window, coordinator) = makeEditor(source) { _ in }
        defer { window.close() }
        view.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.applyHighlighting(to: view, cursor: 0)
        var copies = 0
        coordinator.parent.controller?.onCodeCopied = { copies += 1 }
        let inside = try point(of: "let b", in: view)
        let move = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(inside, to: nil), modifierFlags: [],
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   eventNumber: 0, clickCount: 0, pressure: 0))
        view.mouseMoved(with: move)
        let button = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(button.frame.midY, try point(of: "let a", in: view).y, accuracy: 4, "The button sits on the first line of code")
        button.performClick(nil)
        XCTAssertEqual(copies, 1)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "let a = 1\nlet b = 2")
    }

    @MainActor
    func testDarkSheetMatchesDarkPaper() throws {
        var color: NSColor?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { color = MarkdownStyle.background.usingColorSpace(.sRGB) }
        for component in [color?.redComponent, color?.greenComponent, color?.blueComponent] {
            XCTAssertEqual(try XCTUnwrap(component) * 255, 30, accuracy: 0.01)
        }
    }

    @MainActor
    func testTaskClickKeepsSelectionAndUndoesAsTextOnly() throws {
        _ = NSApplication.shared
        let source = "Intro\n- [ ] Read"
        let controller = MarkdownEditorController()
        let editor = MarkdownEditorView(text: .constant(source), controller: controller)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        let saved = NSRange(location: 1, length: 2)
        view.setSelectedRange(saved)
        coordinator.applyHighlighting(to: view, cursor: saved.location)
        let layout = try XCTUnwrap(view.layoutManager)
        let glyph = layout.glyphIndexForCharacter(at: (source as NSString).range(of: "Read").location)
        let line = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let point = NSPoint(x: line.minX + view.textContainerOrigin.x - 12, y: line.midY + view.textContainerOrigin.y)
        XCTAssertTrue(view.toggleTask(at: point))
        XCTAssertEqual(view.string, "Intro\n- [x] Read")
        XCTAssertEqual(view.selectedRange(), saved)
        controller.undo()
        XCTAssertEqual(view.string, source)
        XCTAssertFalse(controller.canUndo)
        controller.redo()
        XCTAssertEqual(view.string, "Intro\n- [x] Read")
        view.isEditable = false
        XCTAssertFalse(view.toggleTask(at: point))
    }

    @MainActor
    func testReadOnlySelectionDoesNotRevealDelimiters() throws {
        _ = NSApplication.shared
        let source = "**bold**"
        let editor = MarkdownEditorView(text: .constant(source), readOnly: true)
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.setSelectedRange(NSRange(location: 0, length: 8))
        coordinator.applyHighlighting(to: view, cursor: 0)
        let storage = try XCTUnwrap(view.textStorage)
        XCTAssertNotNil(storage.attribute(.markdownHidden, at: 0, effectiveRange: nil))
        XCTAssertFalse(view.isEditable)
        XCTAssertEqual(view.string, source)
    }

    @MainActor
    func testTableCellsUseEditorTypographyAndProtectLiteralCode() throws {
        let cell = MarkdownTableCellFormatter.attributedCell("Body `**literal**` and **bold**",
                                                              isHeader: false, alignment: .left, isDark: false)
        XCTAssertEqual(cell.string, "Body **literal** and bold")
        let font = try XCTUnwrap(cell.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.pointSize, MarkdownStyle().size)
        let code = try XCTUnwrap(cell.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(code.fontDescriptor.symbolicTraits.contains(.monoSpace))
        XCTAssertFalse(code.fontDescriptor.symbolicTraits.contains(.bold))
    }

    @MainActor
    func testEmptyAndUnclosedBlocksStayVisibleAsSource() {
        let renderer = MarkdownHTMLRenderer()
        for source in ["~~~swift\n~~~\n", "```mermaid\nA-->B", "$$  $$", "$$\n$$"] {
            let html = renderer.renderBodyHTML(source)
            XCTAssertTrue(html.contains("<pre>"), html)
            XCTAssertFalse(html.contains("data-preview-tex"))
            XCTAssertFalse(html.contains("class=\"mermaid\""))
            let storage = NSTextStorage(string: source)
            MarkdownSyntaxHighlighter().applyHighlighting(to: storage, cursorLocation: -1, roundedCodeBlocks: true)
            XCTAssertNil(storage.attribute(.markdownCodeBlock, at: 0, effectiveRange: nil))
            XCTAssertNil(storage.attribute(.markdownHidden, at: 0, effectiveRange: nil))
            XCTAssertNotEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .clear)
        }
    }

    @MainActor
    func testArrowKeysEnterAndLeaveBoldAtBothEdges() throws {
        _ = NSApplication.shared
        let source = "a **bold** z"
        let editor = MarkdownEditorView(text: .constant(source))
        let coordinator = editor.makeCoordinator()
        let view = editor.makeConfiguredTextView(coordinator: coordinator)
        coordinator.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        let storage = try XCTUnwrap(view.textStorage)
        let range = (source as NSString).range(of: "**bold**")
        for forward in [true, false] {
            let edge = forward ? range.location : range.upperBound
            let start = edge + (forward ? -1 : 1)
            view.setSelectedRange(NSRange(location: start, length: 0))
            coordinator.applyHighlighting(to: view, cursor: start)
            XCTAssertNotNil(storage.attribute(.markdownHidden, at: range.location, effectiveRange: nil))
            if forward { view.moveRight(nil) } else { view.moveLeft(nil) }
            XCTAssertEqual(view.selectedRange().location, edge)
            XCTAssertNil(storage.attribute(.markdownHidden, at: range.location, effectiveRange: nil))
            if forward { view.moveLeft(nil) } else { view.moveRight(nil) }
            XCTAssertEqual(view.selectedRange().location, start)
            XCTAssertNotNil(storage.attribute(.markdownHidden, at: range.location, effectiveRange: nil))
        }
        XCTAssertEqual(view.string, source)
        XCTAssertFalse(view.isolatedUndoManager.canUndo)
    }

    @MainActor
    func testStrictBreaksKeepExplicitBreaksAndJoinSoftLines() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(MarkdownStyle(defaults: defaults).spelling)
        defaults.set(true, forKey: "markdown.strictBreaks")
        var context = MarkdownHTMLRenderContext()
        context.style = MarkdownStyle(defaults: defaults)
        context.accent = MarkdownStyle.webAccent
        XCTAssertTrue(MarkdownHTMLRenderer(context: context).renderDocument("text").contains("--accent: light-dark(rgb("))
        let html = MarkdownHTMLRenderer(context: context).renderBodyHTML("alpha\nbeta  \ngamma")
        XCTAssertTrue(html.contains("alpha beta<br>\ngamma"))
    }

    @MainActor
    func testReadOnlyCompactsBlankLinesWithoutChangingTheText() throws {
        let source = "\n\nFirst\n\n\n\nSecond\n\n- one\n\n\n- two\n\n```\na\n\n\nb\n```\n\nEnd"
        func heights(editable: Bool) throws -> (String, [CGFloat]) {
            let (view, window, coordinator) = makeEditor(source, editable: editable) { _ in }
            defer { window.close() }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            coordinator.applyHighlighting(to: view, cursor: 0)
            let layout = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
            layout.ensureLayout(for: container)
            func gap(_ upper: String, _ lower: String) -> CGFloat {
                func fragment(_ text: String) -> NSRect {
                    layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: (source as NSString).range(of: text).location + (text.hasPrefix("- ") ? 2 : 0)), effectiveRange: nil)
                }
                return fragment(lower).minY - fragment(upper).maxY
            }
            return (view.string, [gap("First", "Second"), gap("- one", "- two"), gap("a\n\n", "b\n```"), fragmentTop(layout, "First", source)])
        }
        let (readText, read) = try heights(editable: false)
        let (_, edit) = try heights(editable: true)
        XCTAssertEqual(readText, source)
        XCTAssertGreaterThan(read[0], 6)
        XCTAssertLessThan(read[0], edit[0] / 2)
        XCTAssertLessThan(read[1], 3)
        XCTAssertEqual(read[2], edit[2], accuracy: 1, "code keeps its blank lines")
        XCTAssertLessThan(read[3], 3)
    }

    @MainActor
    private func fragmentTop(_ layout: NSLayoutManager, _ text: String, _ source: String) -> CGFloat {
        layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: (source as NSString).range(of: text).location), effectiveRange: nil).minY
    }

    @MainActor
    func testEscapingBackslashIsHiddenOutsideCode() throws {
        let source = "A\\* and 5 \\< 6, `a\\*b`, C:\\Users"
        let escapes = MarkdownSyntaxHighlighter().tokenize(source).filter { $0.kind == .escape }.map { (source as NSString).substring(with: $0.range) }
        XCTAssertEqual(escapes, ["\\*", "\\<"])
        let (view, window, coordinator) = makeEditor(source, editable: false) { _ in }
        defer { window.close() }
        coordinator.applyHighlighting(to: view, cursor: 0)
        XCTAssertNotNil(view.textStorage?.attribute(.markdownHidden, at: 1, effectiveRange: nil))
        XCTAssertNil(view.textStorage?.attribute(.markdownHidden, at: 2, effectiveRange: nil))
    }

    @MainActor
    func testUnpaintedSnapshotsAreRefused() throws {
        let empty = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(try XCTUnwrap(empty.bitmapData), 0, empty.bytesPerRow * empty.pixelsHigh)
        let blank = NSImage(size: NSSize(width: 4, height: 4))
        blank.addRepresentation(empty)
        XCTAssertNil(MarkdownLiveRenderer.ownedCopy(of: blank))
        let painted = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        XCTAssertEqual(MarkdownLiveRenderer.ownedCopy(of: painted)?.size, NSSize(width: 4, height: 4))
    }

    @MainActor
    func testClickOnTagReportsItWithItsPlace() throws {
        let source = "Intro\nSome #deep/idea here"
        for editable in [true, false] {
            let (view, window, coordinator) = makeEditor(source, editable: editable) { _ in }
            defer { window.close() }
            var tags: [String] = []
            coordinator.parent.controller?.onTagClick = { name, _, rect in
                tags.append(name)
                XCTAssertGreaterThan(rect.width, 10)
            }
            view.setSelectedRange(NSRange(location: 0, length: 0))
            coordinator.applyHighlighting(to: view, cursor: 0)
            try click(try point(of: "#deep/idea", in: view), in: view)
            XCTAssertEqual(tags.map { $0.trimmingCharacters(in: ["#"]) }, ["deep/idea"])
        }
    }
}
