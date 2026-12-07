import AppKit
import Foundation
@testable import PreviewMarkdown
import XCTest

final class MarkdownInlineImageTests: XCTestCase {
    func testHTMLRendererGatesIndependentFilesAndSizesRequestedWidths() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fakeImg = dir.appendingPathComponent("diagram.png")
        try? Data("png".utf8).write(to: fakeImg)

        let md = """
        Local: ![[diagram.png|360]]
        Remote: ![Alt](https://example.com/a.png)
        Link: [[Missing Note]]
        """

        // 1. Independent file leaves inline images as plain text and blocks remote CSP
        let independentContext = MarkdownHTMLRenderContext(
            baseDirectoryURL: dir,
            workspaceRootURL: nil,
            isInsideWorkspace: false,
            loadRemoteImages: false
        )
        let indHTML = MarkdownHTMLRenderer(context: independentContext).renderDocument(md, title: "Test")
        XCTAssertTrue(indHTML.contains("![[diagram.png|360]]"))
        XCTAssertFalse(indHTML.contains("<img "))
        XCTAssertTrue(indHTML.contains("img-src previewpp-image:"))

        // 2. Inside workspace renders local <img> with width style, blocks remote if toggle is off, marks unresolved link
        let wsContext = MarkdownHTMLRenderContext(
            baseDirectoryURL: dir,
            workspaceRootURL: dir,
            isInsideWorkspace: true,
            loadRemoteImages: false,
            resolveImageURL: { dest, _ in
                dest == "diagram.png" ? fakeImg : nil
            },
            resolveLinkMeta: { target, _ in
                MarkdownResolvedLinkMeta(isResolved: target != "Missing Note", tooltipPath: target)
            }
        )
        let wsHTML = MarkdownHTMLRenderer(context: wsContext).renderDocument(md, title: "WS")
        XCTAssertTrue(wsHTML.contains("width: min(100%, 360px)"))
        XCTAssertTrue(wsHTML.contains("previewpp-image://"))
        XCTAssertTrue(wsHTML.contains("Remote images are disabled in Markdown preferences"))
        XCTAssertTrue(wsHTML.contains("class=\"wikilink unresolved\""))

        // 3. Enabling remote images adds https: to CSP
        let remoteContext = MarkdownHTMLRenderContext(
            baseDirectoryURL: dir,
            workspaceRootURL: dir,
            isInsideWorkspace: true,
            loadRemoteImages: true
        )
        let remoteHTML = MarkdownHTMLRenderer(context: remoteContext).renderDocument("![Alt](https://example.com/a.png)", title: "Remote")
        XCTAssertTrue(remoteHTML.contains("file: http: https: previewpp-image:"))
        XCTAssertTrue(remoteHTML.contains("https://example.com/a.png"))
    }

    @MainActor
    func testImageCacheReadsMetadataAndDownsamplesLargeImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Generate a 200x100 PNG via CGContext
        let imgURL = dir.appendingPathComponent("wide.png")
        guard let ctx = CGContext(
            data: nil,
            width: 200,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage() else {
            XCTFail("Failed to create CGImage")
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: imgURL)

        let cache = MarkdownImageCache()
        let meta = try XCTUnwrap(cache.metadata(at: imgURL))
        XCTAssertEqual(meta.naturalSizePt.width, 200, accuracy: 0.5)
        XCTAssertEqual(meta.naturalSizePt.height, 100, accuracy: 0.5)
        XCTAssertFalse(meta.isAnimatedGIF)

        let fitted = meta.fittedSize(maxColumnWidth: 500, requestedWidth: 100)
        XCTAssertEqual(fitted.width, 100, accuracy: 0.5)
        XCTAssertEqual(fitted.height, 50, accuracy: 0.5)
    }
}
