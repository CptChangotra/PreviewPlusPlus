import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
@testable import PreviewMarkdown
import PreviewPDF
import XCTest

/// Dropping a PDF into a note embeds it, rather than typing its path as a plain text view does.
@MainActor
final class MarkdownPDFDropTests: XCTestCase {
    private var folder: URL!
    private var root: URL!
    private var app: AppCoordinator!
    private var session: WorkspaceSessionController!
    private var editor: MarkdownEditorView.Coordinator!
    private var view: MarkdownNSTextView!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        root = folder.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        app = AppCoordinator(store: store)
        session = app.session(for: workspace.id)
    }

    override func tearDown() async throws {
        session.activeLinkIndex?.stop()
        view = nil
        editor = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func testPDFFromOutsideIsCopiedInAndShownBelowTheTextItWasDroppedOn() throws {
        let pdf = try makePDF(folder.appendingPathComponent("Slides 1.pdf"))
        try openNote("Before after")

        XCTAssertTrue(drop([pdf], at: 6))

        XCTAssertEqual(view.string, "Before\n![[Slides 1.pdf]]\n after")
        XCTAssertEqual(session.markdownTexts[try XCTUnwrap(session.activeTab?.id)], view.string)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachments/Slides 1.pdf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path), "a drop copies, never moves")
        try assertShown(["Slides 1.pdf"])

        view.isolatedUndoManager.undo()
        XCTAssertEqual(view.string, "Before after")
    }

    func testPDFsOfTheWorkspaceAreEmbeddedWhereTheyAre() throws {
        let names = ["Plain.pdf", "Sheet [2] (final) #todo.pdf", "Copy(1).pdf"]
        let pdfs = try names.map { try makePDF(root.appendingPathComponent($0)) }
        for format in MarkdownAttachmentLinkFormat.allCases {
            app.updateAppSettings { $0.markdownLinkFormat = format }
            try openNote("Top\n\nEnd", name: "\(format).md")
            XCTAssertTrue(drop(pdfs, at: 4))
            XCTAssertTrue(view.string.hasPrefix("Top\n![") && view.string.hasSuffix("\nEnd"), view.string)
            try assertShown(names)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachments").path))
    }

    func testLargePDFIsEmbeddedOnceCopied() async throws {
        let pdf = try makePDF(folder.appendingPathComponent("Book.pdf"))
        let handle = try FileHandle(forWritingTo: pdf)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 6 * 1024 * 1024))
        try handle.close()
        try openNote("")

        XCTAssertTrue(drop([pdf], at: 0))
        for _ in 0..<250 where !view.string.contains("Book.pdf") { try await Task.sleep(for: .milliseconds(20)) }

        XCTAssertEqual(view.string, "![[Book.pdf]]\n")
        XCTAssertEqual(session.markdownTexts[try XCTUnwrap(session.activeTab?.id)], view.string)
    }

    func testEveryKindOfFileCanBeDropped() throws {
        let files = ["Essay.docx", "Data.zip", "script.py", "Strange.qqzzy", "Other.md"].map { folder.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        try openNote("See ")

        XCTAssertTrue(drop(files, at: 3))

        XCTAssertEqual(view.string.trimmingCharacters(in: .whitespaces),
                       "See[[Essay.docx]]\n[[Data.zip]]\n[[script.py]]\n[[attachments/Strange.qqzzy|Strange.qqzzy]]\n[[Other]]")
        for file in files {
            XCTAssertTrue(FileManager.default.contentsEqual(
                atPath: file.path, andPath: root.appendingPathComponent("attachments/\(file.lastPathComponent)").path))
        }
    }

    func testSoundAndVideoGetTheirOwnLine() throws {
        let files = ["a.mp3", "b.mp4"].map { folder.appendingPathComponent($0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        try openNote("Before after")
        XCTAssertTrue(drop(files, at: 6))
        XCTAssertEqual(view.string, "Before\n![[a.mp3]]\n![[b.mp4]]\n after")
    }

    func testAFileWithATakenNameIsLinkedByItsPath() throws {
        let sub = root.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for (place, text) in [(root!, "one"), (sub, "two")] { try Data(text.utf8).write(to: place.appendingPathComponent("x.docx")) }
        try openNote("")
        XCTAssertTrue(drop([sub.appendingPathComponent("x.docx")], at: 0))
        XCTAssertEqual(view.string, "[[Sub/x.docx|x.docx]]")
    }

    func testFoldersAreNotCopiedIntoTheWorkspace() throws {
        let project = folder.appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try openNote("text")
        let board = NSPasteboard(name: .init("test-folder-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([project as NSURL])
        _ = view.performDragOperation(FileDrag(board: board, location: .zero))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachments").path))
    }

    private func makePDF(_ url: URL) throws -> URL {
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        XCTAssertTrue(document.write(to: url))
        return url
    }

    private func openNote(_ text: String, name: String = "Note.md") throws {
        let note = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: note)
        session.openFile(note)
        let tab = try XCTUnwrap(session.activeTab)
        let session = try XCTUnwrap(session)
        let parent = MarkdownEditorView(
            text: .constant(text), isInsideWorkspace: true, noteBaseDirectory: root, noteWorkspaceRoot: root,
            onAsyncImageInsert: { urls, data, range, textView in
                session.handleAsyncMarkdownImageInsert(urls: urls, imageData: data, insertionRange: range, in: textView, for: tab.id)
            }
        )
        editor = parent.makeCoordinator()
        view = parent.makeConfiguredTextView(coordinator: editor)
        editor.textView = view
        view.frame = NSRect(x: 0, y: 0, width: 700, height: 1600)
        editor.applyHighlighting(to: view, cursor: 0)
    }

    private func drop(_ files: [URL], at character: Int) -> Bool {
        let board = NSPasteboard(name: .init("test-drop-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects(files as [NSURL])
        var point = view.textContainerOrigin
        if let layout = view.layoutManager, let container = view.textContainer, layout.numberOfGlyphs > 0 {
            let rect = layout.boundingRect(forGlyphRange: NSRange(location: character, length: 1), in: container)
            point.x += rect.minX + 0.5
            point.y += rect.midY
        }
        let drag = FileDrag(board: board, location: view.convert(point, to: nil))
        XCTAssertEqual(view.draggingEntered(drag), .copy)
        return view.prepareForDragOperation(drag) && view.performDragOperation(drag)
    }

    /// The PDFs show right after the drop, not only once the cursor leaves their paragraph.
    private func assertShown(_ names: [String], line: UInt = #line) throws {
        editor.applyHighlighting(to: view, cursor: view.selectedRange().location)
        editor.layoutVisibleImageCards()
        let resolver = MarkdownPDFResolver()
        resolver.configure(base: root, workspace: root, revision: 0)
        let embeds = MarkdownPDFEmbed.parse(view.string)
        XCTAssertEqual(embeds.map { resolver.resolve($0)?.lastPathComponent }, names, view.string, line: line)
        XCTAssertEqual(view.subviews.filter { $0 is EmbeddedPDFBlockView }.count, names.count, line: line)
    }
}

/// AppKit tells every view a drag passed over that it ended. Raising there cuts the drag's cleanup
/// short, and later drags from Finder stop arriving.
final class PDFDragEndTests: XCTestCase {
    @MainActor
    func testADragEndingOverAPDFDoesNotRaise() {
        InteractivePDFView().draggingEnded(FileDrag(board: .withUniqueName(), location: .zero))
    }
}

@MainActor
private final class FileDrag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint
    init(board: NSPasteboard, location: NSPoint) {
        draggingPasteboard = board
        draggingLocation = location
        super.init()
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
