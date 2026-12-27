import AppKit
import IOSurface
import PDFKit
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class PDFPageAppearanceWaveTests: XCTestCase {
    private let coverName = "PreviewPlusPlusPageAppearanceCover"

    @MainActor
    private final class Stage {
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 300, height: 360),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let document: PDFDocument
        let coordinator: PDFCanvasView.Coordinator
        let view: InteractivePDFView
        var dark: Bool
        var revision: Int
        let mode: PDFDisplayMode

        init(
            document: PDFDocument, dark: Bool = false, revision: Int = 0, inWindow: Bool = true,
            mode: PDFDisplayMode = .singlePageContinuous
        ) {
            self.mode = mode
            _ = NSApplication.shared
            self.document = document
            self.dark = dark
            self.revision = revision
            window.isReleasedWhenClosed = false
            let first = Stage.canvas(document, dark: dark, revision: revision, mode: mode)
            coordinator = PDFCanvasView.Coordinator(parent: first)
            view = coordinator.makePDFView()
            view.reducesMotion = { false }
            view.frame = NSRect(x: 0, y: 0, width: 300, height: 360)
            if inWindow {
                window.contentView = view
                window.orderFrontRegardless()
            }
            coordinator.update(view, from: first)
            view.layoutDocumentView()
            settle(0.25)
            if inWindow, document.isLocked == false { waitForTiles() }
        }

        static func canvas(
            _ document: PDFDocument, dark: Bool, revision: Int, documentRevision: Int = 0, page: Int = 0,
            mode: PDFDisplayMode = .singlePageContinuous
        ) -> PDFCanvasView {
            PDFCanvasView(
                document: document, currentPageIndex: .constant(page), zoomScale: .constant(1),
                zoomMode: .constant(.custom), displayMode: mode, usesDarkPages: dark,
                darkPagesRevision: revision, documentRevision: documentRevision
            )
        }

        /// A switch the reader asked for.
        func toggle() {
            dark.toggle()
            revision += 1
            update()
        }

        func update(documentRevision: Int = 0, page: Int = 0) {
            coordinator.update(view, from: Stage.canvas(
                document, dark: dark, revision: revision, documentRevision: documentRevision, page: page, mode: mode
            ))
        }

        func settle(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }

        /// Slow machines take seconds to draw the first tiles, and without any there is no old look to hold.
        func waitForTiles() {
            settle(until: { view.pageAppearancePicture() != nil })
        }

        func settle(until condition: () -> Bool, within seconds: TimeInterval = 8) {
            let limit = Date().addingTimeInterval(seconds)
            while !condition(), Date() < limit { settle(0.02) }
        }

        /// Stops tile draws from counting, so only the test or the time limit can end the wait.
        func ignoreTiles() { view.pageAppearanceTilesAreReady = { _, _ in false } }

        func reveal() {
            guard let generation = view.pageAppearanceWave?.generation else { return }
            view.revealPageAppearance(generation: generation)
        }

        func close() {
            coordinator.tearDown(view)
            window.contentView = nil
            window.close()
        }
    }

    // MARK: - When it plays

    func testAChosenSwitchStartsAWaveBothWays() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        for _ in 0..<2 {
            stage.toggle()
            XCTAssertEqual(stage.view.pageAppearanceWavePhase, .waiting)
            XCTAssertEqual(covers(in: stage.view).count, 1)
            stage.view.finishPageAppearanceWave()
            stage.settle(1)   // The first dark draw of a debug build builds the palette.
            stage.waitForTiles()
        }
    }

    func testNoWaveWithoutBothARequestAndARealChange() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.dark = true          // System or Settings change: the look flips, nobody asked.
        stage.update()
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        stage.revision += 1        // A request that changes nothing.
        stage.update()
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        stage.dark = false         // A reloaded document switches as before.
        stage.revision += 1
        stage.update(documentRevision: 1)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
    }

    func testRebuiltCanvasDoesNotReplayAndNoWaveWithoutAWindowOrWhenLocked() throws {
        let rebuilt = Stage(document: try makeDocument(), dark: true, revision: 3)
        defer { rebuilt.close() }
        XCTAssertEqual(rebuilt.view.pageAppearanceWavePhase, .idle)

        let detached = Stage(document: try makeDocument(), inWindow: false)
        defer { detached.close() }
        detached.toggle()
        XCTAssertEqual(detached.view.pageAppearanceWavePhase, .idle)

        let data = try XCTUnwrap(makeDocument().dataRepresentation(options: [
            PDFDocumentWriteOption.ownerPasswordOption: "owner",
            PDFDocumentWriteOption.userPasswordOption: "reader"
        ]))
        let locked = Stage(document: try XCTUnwrap(PDFDocument(data: data)))
        defer { locked.close() }
        locked.toggle()
        XCTAssertEqual(locked.view.pageAppearanceWavePhase, .idle)
    }

    func testNoWaveDuringAnEditStrokeOrDrag() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.view.activeInkPage = stage.document.page(at: 0)
        stage.toggle()
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        stage.view.activeInkPage = nil

        let text = TextBoxController()
        XCTAssertTrue(text.begin(
            tabID: UUID(), document: stage.document, pageIndex: 0, displayBox: .cropBox,
            bounds: CGRect(x: 40, y: 40, width: 100, height: 30)
        ))
        stage.dark.toggle()
        stage.revision += 1
        var editing = Stage.canvas(stage.document, dark: stage.dark, revision: stage.revision)
        editing.textBoxEditing = text.editing
        stage.coordinator.update(stage.view, from: editing)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
    }

    // MARK: - The picture and the sweep

    func testPictureHoldsTheOldPaperAndText() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.ignoreTiles()
        stage.toggle()
        // The pixels of the copied tiles, which are BGRA.
        var light = 0, ink = 0, surfaces = 0
        func read(_ layer: CALayer) {
            if let surface = layer.contents.flatMap({ $0 as AnyObject as? IOSurface }) {
                surfaces += 1
                surface.lock(options: .readOnly, seed: nil)
                defer { surface.unlock(options: .readOnly, seed: nil) }
                let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
                for y in stride(from: 0, to: surface.height, by: 3) {
                    for x in stride(from: 0, to: surface.width, by: 3) {
                        let at = y * surface.bytesPerRow + x * surface.bytesPerElement
                        guard bytes[at + 3] > 250 else { continue }
                        if bytes[at + 2] > 247 { light += 1 }
                        if bytes[at + 2] < 64 { ink += 1 }
                    }
                }
            }
            layer.sublayers?.forEach(read)
        }
        read(try XCTUnwrap(covers(in: stage.view).first))
        XCTAssertGreaterThan(surfaces, 0)
        XCTAssertGreaterThan(light, 500, "old paper")
        XCTAssertGreaterThan(ink, 50, "page text")
    }

    func testCoverWaitsForTilesButNotForever() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.ignoreTiles()
        stage.toggle()
        stage.settle(0.2)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .waiting)
        XCTAssertEqual(covers(in: stage.view).count, 1)
        stage.settle(until: { stage.view.pageAppearanceWavePhase != .waiting })   // The 0.4 s limit.
        XCTAssertNotEqual(stage.view.pageAppearanceWavePhase, .waiting)
    }

    func testDrawnTilesStartTheSweepAndLeaveNothingBehind() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.toggle()
        stage.settle(until: { stage.view.pageAppearanceWavePhase != .waiting }, within: 0.35)
        // Before the limit: the tile draws alone got it going.
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .sweeping)
        let cover = try XCTUnwrap(covers(in: stage.view).first)
        XCTAssertNotNil(cover.mask?.animation(forKey: "wave"))
        stage.settle(0.6)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        XCTAssertTrue(covers(in: stage.view).isEmpty)
        XCTAssertNil(cover.mask)
        XCTAssertTrue(cover.sublayers?.isEmpty ?? true)
    }

    func testReduceMotionSwitchesAtOnceWhenReady() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.view.reducesMotion = { true }
        stage.toggle()
        let cover = try XCTUnwrap(covers(in: stage.view).first)
        stage.reveal()
        XCTAssertNil(cover.mask)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        XCTAssertTrue(covers(in: stage.view).isEmpty)
    }

    // MARK: - Interruptions

    func testAnyViewChangeEndsTheWaveAtOnce() throws {
        let changes: [(String, (Stage) -> Void)] = [
            ("scroll", { stage in
                let clip = stage.view.documentView!.enclosingScrollView!.contentView
                clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y - 40))
            }),
            ("zoom", { $0.view.scaleFactor = 1.7 }),
            ("resize", { stage in
                stage.view.setFrameSize(NSSize(width: 260, height: 330))
                stage.view.layoutSubtreeIfNeeded()
                stage.view.layout()
            }),
            ("page", { $0.view.go(to: $0.document.page(at: 3)!) }),
            ("layout", { stage in
                stage.view.displayMode = .singlePage
                stage.view.layout()
            }),
            ("document", { $0.update(documentRevision: 2) }),
            ("press", { stage in
                func mouse(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: 2, y: 2), modifierFlags: [], timestamp: 0,
                        windowNumber: stage.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                    )!
                }
                // PDFKit tracks a drag until the button comes up, so queue that first.
                NSApp.postEvent(mouse(.leftMouseUp), atStart: false)
                stage.view.mouseDown(with: mouse(.leftMouseDown))
            }),
            ("hidden", { $0.view.isHidden = true }),
            ("tear-down", { $0.coordinator.tearDown($0.view) })
        ]
        for (name, change) in changes {
            let stage = Stage(document: try makeDocument())
            defer { stage.close() }
            stage.ignoreTiles()
            stage.toggle()
            XCTAssertEqual(stage.view.pageAppearanceWavePhase, .waiting, name)
            change(stage)
            XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle, name)
            XCTAssertTrue(covers(in: stage.view).isEmpty, name)
        }
    }

    func testToggleBackWhileWaitingEndsOnTheOldLookWithoutASweep() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.ignoreTiles()
        stage.toggle()
        let cover = try XCTUnwrap(covers(in: stage.view).first)
        stage.toggle()
        XCTAssertTrue(covers(in: stage.view).first === cover, "the same old look stays up")
        stage.reveal()
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .idle)
        XCTAssertNil(cover.mask)
    }

    func testToggleWhileSweepingLeavesOneCoverAndTheLastChoiceWins() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        stage.toggle()
        let old = try XCTUnwrap(stage.view.pageAppearanceWave?.generation)
        stage.settle(0.15)   // The new tiles arrive and the sweep begins.
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .sweeping)
        stage.ignoreTiles()
        stage.toggle()
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .waiting)
        XCTAssertEqual(covers(in: stage.view).count, 1)
        XCTAssertFalse(stage.view.usesDarkPages.withLock { $0 })

        stage.view.revealPageAppearance(generation: old)   // A late callback from the old wave.
        stage.settle(0.05)
        XCTAssertEqual(stage.view.pageAppearanceWavePhase, .waiting)
        XCTAssertEqual(covers(in: stage.view).count, 1)
    }

    func testCoverTakesNoClicks() throws {
        let stage = Stage(document: try makeDocument())
        defer { stage.close() }
        let point = NSPoint(x: 150, y: 180)
        let before = stage.view.hitTest(point)
        stage.toggle()
        XCTAssertNotNil(before)
        // PDFKit rebuilds its page views on a switch, so compare by kind.
        XCTAssertEqual(stage.view.hitTest(point).map { String(describing: type(of: $0)) },
                       before.map { String(describing: type(of: $0)) })
    }

    // MARK: - Tile readiness

    func testTileCoverage() {
        let page = CGRect(x: 0, y: 0, width: 200, height: 100)
        let left = CGRect(x: 0, y: 0, width: 100, height: 100)
        let right = CGRect(x: 100, y: 0, width: 100, height: 100)
        XCTAssertFalse(PageAppearanceTiles.covers([1: page], with: [:]))
        XCTAssertFalse(PageAppearanceTiles.covers([1: page], with: [1: [left]]))
        XCTAssertTrue(PageAppearanceTiles.covers([1: page], with: [1: [left, right]]))
        XCTAssertFalse(PageAppearanceTiles.covers([1: page, 2: page], with: [1: [page]]))
        XCTAssertTrue(PageAppearanceTiles.covers([1: page, 2: left], with: [1: [page], 2: [page]]))
    }

    func testTilesFromAnOlderWaveOrTheOldLookAreIgnored() {
        var tiles = PageAppearanceTiles(generation: 2, isDark: true)
        let key = ObjectIdentifier(self)
        let box = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertFalse(tiles.record(key, box: box, generation: 1, isDark: true))
        XCTAssertFalse(tiles.record(key, box: box, generation: 2, isDark: false))
        XCTAssertTrue(tiles.boxes.isEmpty)
        XCTAssertTrue(tiles.record(key, box: box, generation: 2, isDark: true))
        XCTAssertEqual(tiles.boxes[key], [box])
    }

    func testRealDrawsCoverTheVisibleAreaOfRotatedCroppedAndSideBySidePages() throws {
        for (name, mode) in [("rotated", PDFDisplayMode.singlePageContinuous), ("cropped", .singlePageContinuous), ("two-up", .twoUp)] {
            let document = try makeDocument()
            for index in 0..<document.pageCount {
                let page = try XCTUnwrap(document.page(at: index))
                if name == "rotated" { page.rotation = 90 }
                if name == "cropped" { page.setBounds(CGRect(x: 30, y: 40, width: 120, height: 150), for: .cropBox) }
            }
            let stage = Stage(document: document, mode: mode)
            defer { stage.close() }
            stage.settle(0.2)
            stage.ignoreTiles()
            stage.toggle()
            let areas = stage.view.visiblePageAppearanceAreas()
            XCTAssertFalse(areas.isEmpty, name)
            stage.settle(0.2)
            let boxes = stage.view.pageAppearanceTiles.withLock { $0.boxes }
            XCTAssertTrue(PageAppearanceTiles.covers(areas, with: boxes), name)
        }
    }

    // MARK: - Helpers

    private func covers(in view: NSView) -> [CALayer] {
        (view.layer?.sublayers ?? []).filter { $0.name == coverName }
    }

    private func makeDocument(pageCount: Int = 5) throws -> PDFDocument {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 200, height: 260)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            for row in 0..<8 {
                context.fill(CGRect(x: 20, y: 40 + row * 24, width: 140, height: 10))
            }
            context.endPDFPage()
        }
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }
}
