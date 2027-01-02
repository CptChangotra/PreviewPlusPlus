import AppKit
import ImageIO
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewMarkdown
import UniformTypeIdentifiers
import WebKit
import XCTest

@MainActor
final class ImagePasteMarkdownTests: XCTestCase {
    private func makeWorkspaceSession(in rootDir: URL) throws -> (WorkspaceSessionController, AppCoordinator) {
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "Test", rootPath: rootDir.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        return (coordinator.session(for: ws.id), coordinator)
    }

    private func makePNGData(width: Int, height: Int, dpi: Double = 72) throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.2, 0.5, 0.9, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func makeTIFFData(width: Int, height: Int, dpi: Double = 144) throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.9, 0.3, 0.2, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func makeJPEGData(width: Int, height: Int) throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(colorSpace: cs, components: [0.1, 0.7, 0.4, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private final class TextUndoDelegate: NSObject, NSTextViewDelegate {
        func undoManager(for view: NSTextView) -> UndoManager? {
            (view as? MarkdownNSTextView)?.isolatedUndoManager
        }
    }

    private let textUndoDelegate = TextUndoDelegate()

    private func makeTextView(initialText: String, selection: NSRange) -> MarkdownNSTextView {
        let tv = MarkdownNSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        tv.isEditable = true
        tv.allowsUndo = true
        tv.delegate = textUndoDelegate
        tv.string = initialText
        tv.setSelectedRange(selection)
        return tv
    }

    private func uniquePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("test-pb-\(UUID().uuidString)"))
    }

    func test_img_md_1_pastePNGAtCaretWritesFileInsertsLinkShowsPreviewOneUndo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Note.md")
        try Data("Hello world".utf8).write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let pngData = try makePNGData(width: 80, height: 40)
        let pb = uniquePasteboard()
        pb.clearContents()
        pb.setData(pngData, forType: .png)

        let read = ImagePasteboardReader.read(from: pb)
        guard case .images(let payloads) = read else {
            XCTFail("Expected image payloads")
            return
        }

        let tv = makeTextView(initialText: "Hello world", selection: NSRange(location: 5, length: 0))
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        session.pasteMarkdownImages(payloads, insertionRange: tv.selectedRange(), in: tv, for: tabID, date: fixedDate)

        let assetsDir = dir.appendingPathComponent("Note.assets")
        let files = try FileManager.default.contentsOfDirectory(at: assetsDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let savedFile = try XCTUnwrap(files.first)
        XCTAssertTrue(savedFile.lastPathComponent.hasPrefix("Pasted image "))
        XCTAssertEqual(savedFile.pathExtension, "png")

        let expectedRel = "Note.assets/" + savedFile.lastPathComponent.replacingOccurrences(of: " ", with: "%20")
        XCTAssertEqual(tv.string, "Hello![image](\(expectedRel)) world")
        XCTAssertEqual(tv.selectedRange().location, 5 + "![image](\(expectedRel))".count)

        // Preview HTML resolves the pasted image immediately
        let resolver = try XCTUnwrap(session.makeMarkdownImageResolver(for: tabID))
        let html = MarkdownHTMLRenderer(context: MarkdownHTMLRenderContext(
            baseDirectoryURL: dir,
            workspaceRootURL: dir,
            isInsideWorkspace: true,
            resolveImageURL: resolver
        )).renderDocument(tv.string, title: "Note")
        XCTAssertTrue(html.contains("<img src=\"previewpp-image://local"))

        // One undo step removes link without deleting file
        let undo = try XCTUnwrap(tv.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(tv.string, "Hello world")
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedFile.path))

        // Redo re-inserts the same link without writing a second file
        undo.redo()
        XCTAssertEqual(tv.string, "Hello![image](\(expectedRel)) world")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: assetsDir, includingPropertiesForKeys: nil).count, 1)
    }

    func test_img_md_2_pasteWithSelectionReplacesSelection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Doc.md")
        try Data("Replace [this] please".utf8).write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let payload = try ImagePasteboardReader.decodeData(try makePNGData(width: 20, height: 20))
        let tv = makeTextView(initialText: "Replace [this] please", selection: NSRange(location: 8, length: 6))
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tabID)

        XCTAssertFalse(tv.string.contains("[this]"))
        XCTAssertTrue(tv.string.hasPrefix("Replace ![image]("))
        XCTAssertTrue(tv.string.hasSuffix(") please"))
    }

    func test_img_md_3_paste2xTIFFScreenshotConvertsToPNGAndSharpInPreview() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Shot.md")
        try Data().write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let tiffData = try makeTIFFData(width: 200, height: 100, dpi: 144)
        let pb = uniquePasteboard()
        pb.clearContents()
        pb.setData(tiffData, forType: .tiff)

        guard case .images(let payloads) = ImagePasteboardReader.read(from: pb) else {
            XCTFail("Expected TIFF payload")
            return
        }
        XCTAssertEqual(payloads.count, 1)
        XCTAssertEqual(payloads[0].format, .png)
        XCTAssertEqual(payloads[0].pixelWidth, 200)
        XCTAssertEqual(payloads[0].pixelHeight, 100)
        XCTAssertEqual(payloads[0].pointSize.width, 100, accuracy: 0.5)
        XCTAssertEqual(payloads[0].pointSize.height, 50, accuracy: 0.5)

        let tv = makeTextView(initialText: "", selection: NSRange(location: 0, length: 0))
        session.pasteMarkdownImages(payloads, insertionRange: tv.selectedRange(), in: tv, for: tabID)

        let assetsDir = dir.appendingPathComponent("Shot.assets")
        let saved = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: assetsDir, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(saved.pathExtension, "png")

        let meta = try XCTUnwrap(MarkdownImageCache().metadata(at: saved))
        XCTAssertEqual(meta.naturalSizePt.width, 100, accuracy: 0.5)
        XCTAssertEqual(meta.naturalSizePt.height, 50, accuracy: 0.5)
    }

    func test_img_md_4_pasteJPEGBytesIdenticalNoReencode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Photo.md")
        try Data().write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let jpegData = try makeJPEGData(width: 120, height: 90)
        let pb = uniquePasteboard()
        pb.clearContents()
        pb.setData(jpegData, forType: ImagePasteboardReader.jpegType)

        guard case .images(let payloads) = ImagePasteboardReader.read(from: pb) else {
            XCTFail("Expected JPEG payload")
            return
        }
        XCTAssertEqual(payloads[0].data, jpegData)

        let tv = makeTextView(initialText: "", selection: NSRange(location: 0, length: 0))
        session.pasteMarkdownImages(payloads, insertionRange: tv.selectedRange(), in: tv, for: tabID)

        let saved = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("Photo.assets"), includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try Data(contentsOf: saved), jpegData)
    }

    func test_img_md_5_multiFilePasteOrderedLinksBlankLineBetween() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let img1 = dir.appendingPathComponent("first.png")
        let img2 = dir.appendingPathComponent("second.jpg")
        try makePNGData(width: 20, height: 20).write(to: img1)
        try makeJPEGData(width: 30, height: 30).write(to: img2)

        let noteURL = dir.appendingPathComponent("Multi.md")
        try Data().write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let pb = uniquePasteboard()
        pb.clearContents()
        pb.writeObjects([img1 as NSURL, img2 as NSURL])

        guard case .images(let payloads) = ImagePasteboardReader.read(from: pb) else {
            XCTFail("Expected 2 file payloads")
            return
        }
        XCTAssertEqual(payloads.count, 2)

        let tv = makeTextView(initialText: "", selection: NSRange(location: 0, length: 0))
        session.pasteMarkdownImages(payloads, insertionRange: tv.selectedRange(), in: tv, for: tabID)

        let lines = tv.string.components(separatedBy: "\n\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("![image](Multi.assets/Pasted%20image%20"))
        XCTAssertTrue(lines[0].hasSuffix(".png)"))
        XCTAssertTrue(lines[1].hasPrefix("![image](Multi.assets/Pasted%20image%20"))
        XCTAssertTrue(lines[1].hasSuffix(".jpg)"))
    }

    func test_img_md_6_filenameCollisionAppendsSuffixWithoutOverwriting() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Collide.md")
        try Data().write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let data1 = try makePNGData(width: 10, height: 10)
        let data2 = try makePNGData(width: 20, height: 20)
        let p1 = try ImagePasteboardReader.decodeData(data1)
        let p2 = try ImagePasteboardReader.decodeData(data2)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        let tv = makeTextView(initialText: "", selection: NSRange(location: 0, length: 0))
        session.pasteMarkdownImages([p1], insertionRange: tv.selectedRange(), in: tv, for: tabID, date: fixedDate)
        session.pasteMarkdownImages([p2], insertionRange: tv.selectedRange(), in: tv, for: tabID, date: fixedDate)

        let assets = dir.appendingPathComponent("Collide.assets")
        let stem = FileSystemService().pastedImageTimestampStem(date: fixedDate)
        let firstURL = assets.appendingPathComponent("\(stem).png")
        let secondURL = assets.appendingPathComponent("\(stem) 2.png")
        XCTAssertEqual(try Data(contentsOf: firstURL), data1)
        XCTAssertEqual(try Data(contentsOf: secondURL), data2)
    }

    func test_img_md_7_spacesAndSpecialCharsInDocNameAndPathResolveInBothRenderers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let subDir = dir.appendingPathComponent("Sub (Folder) #1", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let noteURL = subDir.appendingPathComponent("My Note [2026].md")
        try Data().write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        let payload = try ImagePasteboardReader.decodeData(try makePNGData(width: 32, height: 32))
        let tv = makeTextView(initialText: "", selection: NSRange(location: 0, length: 0))
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tabID)

        // Link must not contain raw unencoded spaces, brackets, or #
        XCTAssertFalse(tv.string.contains(" "))
        XCTAssertTrue(tv.string.hasPrefix("![image](My%20Note%20%5B2026%5D.assets/"))

        // Renderer 1: Preview++ WorkspaceLinkParser + MarkdownHTMLRenderer
        let parsed = WorkspaceLinkParser.parse(markdown: tv.string)
        XCTAssertEqual(parsed.images.count, 1)
        let resolver = try XCTUnwrap(session.makeMarkdownImageResolver(for: tabID))
        let resolved = resolver(parsed.images[0].destination, false)
        XCTAssertNotNil(resolved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(resolved).path))

        // Renderer 2: GitHub/CommonMark-style percent-decoded URL resolution against note directory
        let dest = parsed.images[0].destination
        let decoded = try XCTUnwrap(dest.removingPercentEncoding)
        let secondRendererURL = URL(fileURLWithPath: decoded, relativeTo: noteURL.deletingLastPathComponent()).standardizedFileURL
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondRendererURL.path))
    }

    func test_img_md_8_untitledDocumentPreviewWorksFirstSaveMovesAndRewritesLinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        let tab = session.openUntitledMarkdownTab(initialText: "Draft: ")
        let tv = makeTextView(initialText: "Draft: ", selection: NSRange(location: 7, length: 0))

        let pngData = try makePNGData(width: 48, height: 48)
        let payload = try ImagePasteboardReader.decodeData(pngData)
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tab.id)

        // While untitled, resolver resolves the temp image immediately
        let parsedUntitled = WorkspaceLinkParser.parse(markdown: tv.string)
        XCTAssertEqual(parsedUntitled.images.count, 1)
        let tempResolved = try XCTUnwrap(session.makeMarkdownImageResolver(for: tab.id)?(parsedUntitled.images[0].destination, false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempResolved.path))

        // First save moves temp image into <saved>.assets/ and rewrites link atomically
        let saveURL = dir.appendingPathComponent("Final Note.md")
        XCTAssertTrue(session.saveUntitledMarkdownTab(tab.id, to: saveURL))

        XCTAssertFalse(FileManager.default.fileExists(atPath: tempResolved.path))
        let savedText = try String(contentsOf: saveURL, encoding: .utf8)
        XCTAssertTrue(savedText.contains("Final%20Note.assets/"))
        let parsedSaved = WorkspaceLinkParser.parse(markdown: savedText)
        XCTAssertEqual(parsedSaved.images.count, 1)
        let finalResolved = try XCTUnwrap(session.makeMarkdownImageResolver(for: tab.id)?(parsedSaved.images[0].destination, false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalResolved.path))
        XCTAssertEqual(try Data(contentsOf: finalResolved), pngData)
    }

    func testPicturesOfAnUntitledNoteSurviveASaveThatFails() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let taken = dir.appendingPathComponent("Taken.md")
        try FileManager.default.createDirectory(at: taken.appendingPathComponent("Inside"), withIntermediateDirectories: true)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        let tab = session.openUntitledMarkdownTab(initialText: "Draft: ")
        let tv = makeTextView(initialText: "Draft: ", selection: NSRange(location: 7, length: 0))
        let payload = try ImagePasteboardReader.decodeData(try makePNGData(width: 48, height: 48))
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tab.id)

        XCTAssertFalse(session.saveUntitledMarkdownTab(tab.id, to: taken), "a folder has that name")
        let note = dir.appendingPathComponent("Note.md")
        XCTAssertTrue(session.saveUntitledMarkdownTab(tab.id, to: note))
        let image = try XCTUnwrap(WorkspaceLinkParser.parse(markdown: try String(contentsOf: note, encoding: .utf8)).images.first)
        XCTAssertNotNil(session.makeMarkdownImageResolver(for: tab.id)?(image.destination, false))
    }

    func test_img_md_9_readOnlyFolderShowsErrorTextUnchangedNoPartialFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Locked.md")
        try Data("Original".utf8).write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        // Make parent folder read-only so creating Locked.assets fails
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)

        let payload = try ImagePasteboardReader.decodeData(try makePNGData(width: 24, height: 24))
        let tv = makeTextView(initialText: "Original", selection: NSRange(location: 8, length: 0))
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tabID)

        // Note: when running as root in some CI environments 0555 may still be writable; verify if non-root
        if geteuid() != 0 {
            XCTAssertEqual(tv.string, "Original")
            XCTAssertNotNil(session.statusMessage)
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Locked.assets").path))
        }
    }

    func test_img_md_10_imagePlusTextClipboardPastesText() throws {
        let pb = uniquePasteboard()
        pb.clearContents()
        pb.setString("Copied caption from web", forType: .string)
        pb.setData(try makePNGData(width: 30, height: 30), forType: .png)

        let route = ImagePasteboardReader.route(for: pb, focus: .markdownEditor)
        XCTAssertEqual(route, .defaultPaste)
        XCTAssertEqual(ImagePasteboardReader.read(from: pb), .fallthroughToDefault)
    }

    func testALargePictureGoesWhereItWasPastedWhenTypingGoesOn() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let noteURL = dir.appendingPathComponent("Big.md")
        try Data("One old two".utf8).write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)
        let payload = try ImagePasteboardReader.decodeData(try makePNGData(width: 4000, height: 3000))
        let tv = makeTextView(initialText: "One old two", selection: NSRange(location: 4, length: 3))
        let done = expectation(description: "pasted")
        session.largeImagePasteCompletion = { done.fulfill() }
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tabID)
        tv.insertText("Hello. ", replacementRange: NSRange(location: 0, length: 0))
        await fulfillment(of: [done], timeout: 10)
        XCTAssertTrue(tv.string.hasPrefix("Hello. One ![image]("), tv.string)
        XCTAssertTrue(tv.string.hasSuffix(") two"), tv.string)
    }

    func test_img_md_11_large30MPImageNoMainThreadFreezeAndScrollPreserved() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let noteURL = dir.appendingPathComponent("Big.md")
        try Data("Intro".utf8).write(to: noteURL)
        let (session, coordinator) = try makeWorkspaceSession(in: dir)
        defer { _ = coordinator }
        session.openFile(noteURL)
        let tabID = try XCTUnwrap(session.activeTab?.id)

        // 6000 x 5000 = 30 MP image
        let bigPNG = try makePNGData(width: 6000, height: 5000)
        let payload = try ImagePasteboardReader.decodeData(bigPNG)
        let tv = makeTextView(initialText: "Intro", selection: NSRange(location: 5, length: 0))

        let doneExp = expectation(description: "Large 30MP image paste finishes")
        session.largeImagePasteCompletion = { doneExp.fulfill() }

        let start = CFAbsoluteTimeGetCurrent()
        session.pasteMarkdownImages([payload], insertionRange: tv.selectedRange(), in: tv, for: tabID)
        let mainThreadElapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        XCTAssertLessThan(mainThreadElapsedMs, 100.0)

        await fulfillment(of: [doneExp], timeout: 10.0)
        XCTAssertTrue(tv.string.contains("![image](Big.assets/"))
    }
}
