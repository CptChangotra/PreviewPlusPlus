import AppKit
@testable import PreviewMarkdown
import WebKit
import XCTest

/// The note Finder shows when the space bar is pressed.
final class MarkdownFilePreviewTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FilePreview-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    @MainActor
    func testNoteShowsTextMathAndDiagramsAndStaysOnItsPage() async throws {
        _ = NSApplication.shared
        let note = folder.appendingPathComponent("note.md")
        try "# Title\n\nInline $a^2$ and [site](https://example.com), [up](#title).\n\n```mermaid\ngraph LR\n  A --> B\n```\n<script>document.title = 'ran'</script>"
            .write(to: note, atomically: true, encoding: .utf8)
        let preview = MarkdownFilePreview()
        preview.view.setFrameSize(.zero)
        try await preview.load(note)
        await preview.enhancements?.value
        preview.view.setFrameSize(NSSize(width: 640, height: 480))
        preview.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(preview.webView.frame, preview.view.bounds, "Quick Look resizes the view after it is made")

        func evaluate(_ script: String) async throws -> String? { try await preview.webView.evaluateJavaScript(script) as? String }
        let found = try await evaluate("[document.querySelector('h1').textContent, !!document.querySelector('mjx-container svg'), !!document.querySelector('figure.mermaid svg'), document.title].join()")
        XCTAssertEqual(found, "Title,true,true,note.md")
        let links = try await evaluate("[...document.querySelectorAll('a')].filter(a => a.textContent.trim()).map(a => a.textContent + ' ' + a.getAttribute('href')).join()")
        XCTAssertEqual(links, "site null,up #title", "WebKit connects to a clicked link's website even when the click is refused")
        _ = try await preview.webView.evaluateJavaScript("for (const a of document.querySelectorAll('a')) if (a.textContent === 'site') a.click(); 0")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(preview.webView.url?.absoluteString, "about:blank")
    }

    func testPicturesBecomeLabelsAndNothingRemoteLoads() throws {
        try Data("x".utf8).write(to: folder.appendingPathComponent("here.png"))
        let html = MarkdownFilePreview.document(
            "![a](here.png) ![[wiki.png]] <img src=\"raw.png\"> ![b](https://example.com/b.png) <img src=\"https://example.com/c.png\">",
            isCut: false, title: "t", accent: "red"
        )
        for name in ["here.png", "wiki.png", "raw.png"] { XCTAssertTrue(html.contains("🖼 \(name)</span>"), name) }
        XCTAssertFalse(html.contains("<img"))
        XCTAssertFalse(html.contains("Missing image"))
        XCTAssertFalse(html.contains("example.com"))
        XCTAssertTrue(html.contains("default-src 'none'; script-src 'none'"))
        XCTAssertTrue(html.contains(".remote-load-button { display: none; }"), "There is no window to load pictures in")
        XCTAssertFalse(html.contains("This preview stops here"))
    }

    func testLongAndUnusualFilesAreReadSafely() throws {
        let file = folder.appendingPathComponent("file.md")
        try Data("aé€😀".utf8).write(to: file) // 1 + 2 + 3 + 4 bytes
        for (limit, text) in [(10, "aé€😀"), (9, "aé€"), (7, "aé€"), (5, "aé"), (2, "a")] {
            let read = try MarkdownFilePreview.read(file, maxBytes: limit)
            XCTAssertEqual(read.text, text)
            XCTAssertEqual(read.isCut, limit < 10)
        }
        XCTAssertTrue(MarkdownFilePreview.document("```\nopen", isCut: true, title: "t", accent: "red").contains("This preview stops here"))
        try XCTUnwrap("Größe".data(using: .utf16)).write(to: file)
        XCTAssertEqual(try MarkdownFilePreview.read(file).text, "Größe")
        try XCTUnwrap("Größe".data(using: .windowsCP1252)).write(to: file)
        XCTAssertEqual(try MarkdownFilePreview.read(file).text, "Größe")
        try Data().write(to: file)
        XCTAssertEqual(try MarkdownFilePreview.read(file).text, "")
    }

    func testAppFindsTheRenderersInsideTheExtension() throws {
        let app = folder.appendingPathComponent("Test.app")
        let resources = app.appendingPathComponent("Contents/PlugIns/PreviewQuickLook.appex/Contents/Resources/PreviewPlusPlusKit_PreviewMarkdown.bundle")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        XCTAssertNil(MarkdownResources.packaged(in: try XCTUnwrap(Bundle(url: app))))
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        XCTAssertEqual(MarkdownResources.packaged(in: try XCTUnwrap(Bundle(url: app)))?.bundleURL.lastPathComponent, resources.lastPathComponent)
        XCTAssertNotNil(MarkdownResources.script("mermaid.min"))
        XCTAssertNotNil(MarkdownResources.script("mathjax-tex-svg"))
    }
}
