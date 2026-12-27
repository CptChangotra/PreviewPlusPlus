import AppKit
import PDFKit
import PreviewCore
@testable import PreviewApp
import XCTest

final class IslandSlideTests: XCTestCase {
    /// Fitting the pages to every width an island passed through redrew them about ten times, which flickered.
    @MainActor
    func testFittedPagesAreNotRefittedAtEveryStepOfAnIslandSlide() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Islands-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = folder.appendingPathComponent("Page.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let drawing = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &box, nil))
        drawing.beginPDFPage(nil)
        drawing.endPDFPage()
        drawing.closePDF()

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        coordinator.presentWindow(for: workspace.id)
        let session = coordinator.session(for: workspace.id)
        let window = try XCTUnwrap(coordinator.window(forSession: session))
        defer { window.close() }
        session.openFile(pdf, inNewTab: true, allowOutsideWorkspacePrompt: false)

        var shown: PDFView?
        for _ in 0..<100 where shown == nil {
            try await Task.sleep(for: .milliseconds(50))
            shown = session.activeTab.flatMap { session.registeredPDFView(for: $0.id) }
        }
        let pdfView = try XCTUnwrap(shown)
        try await Task.sleep(for: .milliseconds(500))
        session.zoomToFitWidth()
        try await Task.sleep(for: .milliseconds(500))

        let changes = ScaleChanges(of: pdfView)
        defer { changes.stop() }
        let toggles: [(String, () -> Void)] = [
            ("open the right island", { session.toggleRightInspector() }),
            ("close the right island", { session.toggleRightInspector() }),
            ("close the left island", { session.toggleLeftSidebar() }),
            ("open the left island", { session.toggleLeftSidebar() })
        ]
        for (name, toggle) in toggles {
            let width = pdfView.bounds.width, scale = pdfView.scaleFactor
            changes.count = 0
            let ended = XCTNSNotificationExpectation(name: .previewPlusPlusDividerLiveResizeDidEnd, object: window)
            toggle()
            await fulfillment(of: [ended], timeout: 10)
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertNotEqual(pdfView.bounds.width, width, name)
            XCTAssertNotEqual(pdfView.scaleFactor, scale, name)
            // One fit when the slide ends. A slow machine can report the end a frame early and fit once more.
            XCTAssertTrue((1...2).contains(changes.count), "\(name): \(changes.count) zoom changes")
            XCTAssertEqual(pdfView.documentView?.enclosingScrollView?.horizontalScroller?.alphaValue ?? 1, 1, name)
        }
    }
}

@MainActor
private final class ScaleChanges {
    var count = 0
    private var token: NSObjectProtocol?

    init(of view: PDFView) {
        token = NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: view, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    func stop() {
        token.map(NotificationCenter.default.removeObserver)
        token = nil
    }
}
