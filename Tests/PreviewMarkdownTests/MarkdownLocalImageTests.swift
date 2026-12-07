import AppKit
import WebKit
@testable import PreviewMarkdown
import XCTest

final class MarkdownLocalImageTests: XCTestCase {
    @MainActor
    func testNestedNoteRendersRelativeImageWithSpacesInline() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notes = root.appendingPathComponent("Notes", isDirectory: true)
        let attachments = root.appendingPathComponent("Attachments", isDirectory: true)
        for folder in [notes, attachments] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.setColor(.red, atX: 0, y: 0)
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try image.write(to: attachments.appendingPathComponent("slide 1.png"))

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(MarkdownLocalImages(), forURLScheme: MarkdownLocalImages.scheme)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 640, height: 480), configuration: config)
        let loader = OffscreenWebViewLoadDelegate()
        view.navigationDelegate = loader
        let html = MarkdownHTMLRenderer(baseDirectoryURL: notes).renderDocument("Before ![Slide](../Attachments/slide%201.png) after")
        try await loader.load(html: html, baseURL: notes, in: view)

        let width = try await view.evaluateJavaScript("document.images[0].naturalWidth") as? Int
        let height = try await view.evaluateJavaScript("document.images[0].naturalHeight") as? Int
        let parent = try await view.evaluateJavaScript("document.images[0].closest('p')?.tagName") as? String
        let anchorClass = try await view.evaluateJavaScript("document.images[0].parentElement.className") as? String
        XCTAssertEqual(width, 2)
        XCTAssertEqual(height, 3)
        XCTAssertEqual(parent, "P")
        XCTAssertEqual(anchorClass, "image-click")
    }
}
