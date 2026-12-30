import AppKit
import PDFKit
@testable import PreviewApp
import PreviewCore
import XCTest

final class WorkspaceContentSearchTests: XCTestCase {
    func testProgressiveMatchesUseLiveTextAndRespectFileType() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = root.appendingPathComponent("Needle.md")
        let pdf = root.appendingPathComponent("Needle.pdf")
        try Data("needle on disk".utf8).write(to: note)
        let text = "😀\r\nMy needle\nNeedle again"
        var batches: [[WorkspaceContentMatch]] = []
        let matches = try WorkspaceContentSearch.search(
            "needle", options: .init(), root: root, additionalFiles: [note, pdf],
            openMarkdown: [note: text], kind: .markdown
        ) { batches.append($0) }
        XCTAssertEqual(batches.flatMap { $0 }.map(\.id), matches.map(\.id))
        XCTAssertGreaterThanOrEqual(batches.count, 2)
        XCTAssertEqual(matches.map(\.line), [nil, 2, 3])
        XCTAssertTrue(matches.allSatisfy { $0.file.url == note })
        let match = try XCTUnwrap(matches.first { $0.line == 2 })
        guard case .markdown(let range) = match.location else { return XCTFail("Missing text range") }
        XCTAssertEqual((text as NSString).substring(with: range), "needle")
        XCTAssertTrue(match.markdown(root: root).contains("#line=2"))
    }

    @MainActor
    func testUntitledMatchSelectsExistingTabWithoutCreatingFile() throws {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = WorkspaceSessionController(workspace: Workspace(name: "Read"), coordinator: coordinator, isTemporaryWindow: true)
        let note = session.openUntitledMarkdownTab(title: "Draft.md", initialText: "unique phrase")
        _ = session.openUntitledMarkdownTab()
        let (root, files, buffers) = session.workspaceContentSearchScope()
        let matches = try WorkspaceContentSearch.search(
            "unique phrase", options: .init(), root: root, additionalFiles: files, openMarkdown: buffers,
            untitledTitles: [note.fileURL: note.title]
        )
        let match = try XCTUnwrap(matches.first)
        XCTAssertEqual(match.file.relativePath, "Draft.md")
        XCTAssertFalse(match.canCopy)
        session.openWorkspaceContentMatch(match, query: "unique phrase")
        XCTAssertEqual(session.activeTab?.id, note.id)
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertTrue(session.tabs.allSatisfy(\.isUntitled))
    }

    func testMacSearchReadsTextFilesAndFindsOthersByName() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        let folder = home.appendingPathComponent("Projects/App")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("first\nthe needle here".utf8).write(to: folder.appendingPathComponent("Notes.md"))
        try Data("nothing".utf8).write(to: folder.appendingPathComponent("Other.md"))
        for name in ["Needle.pdf", "Report.pdf"] { try Data("%PDF".utf8).write(to: folder.appendingPathComponent(name)) }

        let roots = MacSpotlightSearchRunner.accessibleRoots(home: home)
        XCTAssertEqual(roots.map(\.lastPathComponent), ["Projects"])
        let kinds = Set(DocumentKind.searchableKinds)
        let files = try MacContentSearch.localFiles(for: "needle", options: .init(), kinds: kinds, in: roots, home: home)
        XCTAssertEqual(Set(files.map(\.relativePath)), ["Projects/App/Notes.md", "Projects/App/Other.md", "Projects/App/Needle.pdf"])
        let indexed = ["Projects/App/Notes.md", "Study/Thesis.pdf", "Study/Thesis.pdf", "Library/Hidden.pdf", "Study/photo.png"]
        let merged = MacContentSearch.merge(indexed.map { home.path + "/" + $0 }, into: files, kinds: [.markdown, .pdf], home: home)
        XCTAssertEqual(merged.dropFirst(files.count).map(\.relativePath), ["Study/Thesis.pdf"], "each file once, none from Library")

        let matches = try WorkspaceContentSearch.search(
            "needle", options: .init(), root: nil, additionalFiles: [], foundFiles: files, openMarkdown: [:], readsScans: false
        )
        XCTAssertEqual(matches.map(\.file.relativePath), ["Projects/App/Needle.pdf", "Projects/App/Notes.md"])
        XCTAssertEqual(matches.last?.line, 2)
    }

    func testSpotlightQueryKeepsTypedMarksAsText() {
        XCTAssertEqual(
            MacContentSearch.spotlightQuery(for: #" a "b*" "#),
            #"kMDItemTextContent == "a \"b\*\"*"cdw || kMDItemFSName == "*a \"b\*\"*"cd"#
        )
        XCTAssertNotNil(NSPredicate(fromMetadataQueryString: MacContentSearch.spotlightQuery(for: #"it's "50%" \ (x)"#)))
    }

    func testMatchBudgetAndInvalidPattern() throws {
        let note = URL(fileURLWithPath: "/sample.md")
        let hits = try WorkspaceContentSearch.search(
            "hit", options: .init(), root: nil, additionalFiles: [note],
            openMarkdown: [note: String(repeating: "hit\n", count: 10_000)]
        )
        XCTAssertEqual(hits.count, WorkspaceContentSearch.limit)
        var options = DocumentFindOptions()
        options.regularExpression = true
        XCTAssertThrowsError(try WorkspaceContentSearch.search(
            "[", options: options, root: nil, additionalFiles: [], openMarkdown: [:]
        ))
    }

    func testCancellingAfterFirstBatchStopsSearch() async throws {
        let task = Task.detached {
            let note = URL(fileURLWithPath: "/match.md")
            return try WorkspaceContentSearch.search(
                "match", options: .init(), root: nil, additionalFiles: [note], openMarkdown: [note: "match"]
            ) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled search should not return stale matches")
        } catch is CancellationError {}
    }

    @MainActor
    func testScannedPagesWaitForEveryOtherFileAndKeepTheirMatchNumbers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        func draw(_ text: String, in context: CGContext) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            (text as NSString).draw(at: CGPoint(x: 40, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 48)])
            NSGraphicsContext.restoreGraphicsState()
        }
        let picture = try XCTUnwrap(CGContext(
            data: nil, width: 900, height: 220, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        picture.setFillColor(.white)
        picture.fill(CGRect(x: 0, y: 0, width: 900, height: 220))
        draw("Local invoice 42", in: picture)
        let scan = try XCTUnwrap(picture.makeImage())
        func writePDF(_ name: String, scanned: [Bool]) throws {
            var box = CGRect(x: 0, y: 0, width: 900, height: 220)
            let context = try XCTUnwrap(CGContext(root.appendingPathComponent(name) as CFURL, mediaBox: &box, nil))
            for isScan in scanned {
                context.beginPDFPage(nil)
                if isScan { context.draw(scan, in: box) } else { draw("Local invoice 42", in: context) }
                context.endPDFPage()
            }
            context.closePDF()
        }
        try writePDF("A.pdf", scanned: [true, true])
        try writePDF("B.pdf", scanned: [false, true, false])
        try writePDF("C.pdf", scanned: [false])
        try XCTUnwrap(NSBitmapImageRep(cgImage: scan).representation(using: .png, properties: [:]))
            .write(to: root.appendingPathComponent("D.png"))

        func search() throws -> [String] {
            var batches: [WorkspaceContentMatch] = []
            let matches = try WorkspaceContentSearch.search(
                "invoice", options: .init(), root: root, additionalFiles: [], openMarkdown: [:]
            ) { batches += $0 }
            XCTAssertEqual(batches.map(\.id), matches.map(\.id))
            return matches.map { match in
                switch match.location {
                case .pdf(let page, let index, _): "\(match.file.fileName) page \(page) match \(index)"
                case .image(let index): "\(match.file.fileName) match \(index)"
                default: "unexpected"
                }
            }
        }
        DocumentTextRecognition.clearScanCache()
        XCTAssertEqual(try search(), [
            "B.pdf page 0 match 0", "C.pdf page 0 match 0", "B.pdf page 1 match 1", "B.pdf page 2 match 2",
            "D.png match 0", "A.pdf page 0 match 0", "A.pdf page 1 match 1"
        ])
        // Everything is known now, so the files come in their usual order.
        XCTAssertEqual(try search(), [
            "A.pdf page 0 match 0", "A.pdf page 1 match 1", "B.pdf page 0 match 0", "B.pdf page 1 match 1",
            "B.pdf page 2 match 2", "C.pdf page 0 match 0", "D.png match 0"
        ])
    }
}
