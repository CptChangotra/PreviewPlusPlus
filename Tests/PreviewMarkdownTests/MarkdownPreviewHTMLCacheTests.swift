@testable import PreviewMarkdown
import XCTest

final class MarkdownPreviewHTMLCacheTests: XCTestCase {
    func testReusesUnchangedBodyAndRendersEdits() {
        let cache = MarkdownPreviewHTMLCache()
        let context = MarkdownHTMLRenderContext()
        let source = "# Original"
        let original = cache.body(for: source, context: context) {
            MarkdownHTMLRenderer(context: $0).renderBodyHTML(source)
        }
        let reopened = cache.body(for: source, context: context) { _ in
            XCTFail("An unchanged preview should reuse its HTML")
            return ""
        }
        let edited = cache.body(for: "# Updated", context: context) {
            MarkdownHTMLRenderer(context: $0).renderBodyHTML("# Updated")
        }
        XCTAssertEqual(original, reopened)
        XCTAssertTrue(edited.contains("Updated</h1>"))
    }

    func testRemoteContentPermissionAndHTMLSettingInvalidateCachedBody() {
        let cache = MarkdownPreviewHTMLCache()
        let source = "<details><summary>Example</summary></details>\n\n![Photo](https://example.com/photo.png)"
        func body(_ context: MarkdownHTMLRenderContext) -> String {
            cache.body(for: source, context: context) {
                MarkdownHTMLRenderer(context: $0).renderBodyHTML(source)
            }
        }

        XCTAssertFalse(body(.init()).contains("<img src="))
        XCTAssertTrue(body(.init(loadRemoteImages: true)).contains("<img src="))
        XCTAssertFalse(body(.init(loadRemoteImages: true, renderHTML: false)).contains("<details"))
    }

    func testWorkspaceLinkMetadataIsResolvedAgainOnReopen() {
        let cache = MarkdownPreviewHTMLCache()
        let source = "[[Target]]"
        let unresolved = cache.body(for: source, context: .init()) {
            MarkdownHTMLRenderer(context: $0).renderBodyHTML(source)
        }
        let resolved = cache.body(for: source, context: .init(resolveLinkMeta: { _, _ in
            .init(isResolved: true, tooltipPath: "Notes/Target.md")
        })) {
            MarkdownHTMLRenderer(context: $0).renderBodyHTML(source)
        }
        XCTAssertFalse(unresolved.contains("Notes/Target.md"))
        XCTAssertTrue(resolved.contains("Notes/Target.md"))
    }

    func testMissingLocalImageIsResolvedAgainWhenFileAppears() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cache = MarkdownPreviewHTMLCache()
        let context = MarkdownHTMLRenderContext(baseDirectoryURL: directory)
        let source = "![Photo](photo.png)"
        func body() -> String {
            cache.body(for: source, context: context) {
                MarkdownHTMLRenderer(context: $0).renderBodyHTML(source)
            }
        }

        XCTAssertTrue(body().contains("Missing image: photo.png"))
        try Data().write(to: directory.appendingPathComponent("photo.png"))
        XCTAssertTrue(body().contains("<img src=\"previewpp-image://local/"))
    }
}
