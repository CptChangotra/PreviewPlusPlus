import AppKit
import PDFKit
@testable import PreviewCore
import XCTest

@MainActor
final class FileHoverPreviewTests: XCTestCase {
    func testHoverNameAndCommandPreviewAreExclusive() {
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: []), .fileName)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [.command]), .preview)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [.command, .shift]), .preview)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [.shift]), .fileName)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: false, modifiers: [.command]), .none)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: false, modifiers: []), .none)
    }

    func testClickOrMenuPutsTheNameAwayAndAnOpenMenuBlocksBothPreviews() {
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [], isNameDismissed: true), .none)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [.command], isNameDismissed: true), .preview)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [], isMenuOpen: true), .none)
        XCTAssertEqual(FileRowHoverPresentation(isHovering: true, modifiers: [.command], isMenuOpen: true), .none)
    }

    /// The name's delay can run out while a menu is open, because the menu's run loop still resumes tasks.
    func testDelayThatEndsDuringMenuTrackingSeesTheOpenMenu() {
        // The app object is what lets tasks resume in this mode.
        _ = NSApplication.shared
        XCTAssertFalse(FileRowHoverPresentation.isMenuOpen)
        var seen: Bool?
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20))
            seen = FileRowHoverPresentation.isMenuOpen
        }
        let keepAlive = Timer(timeInterval: 0.01, repeats: true) { _ in }
        RunLoop.main.add(keepAlive, forMode: .eventTracking)
        defer { keepAlive.invalidate() }
        let deadline = Date(timeIntervalSinceNow: 5)
        while seen == nil, Date() < deadline {
            _ = RunLoop.main.run(mode: .eventTracking, before: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(seen, true)
    }

    func testTrackingZoneDetectsAnchorBufferPreviewAndOutsideAcrossAllDirections() {
        let anchor = CGRect(x: 100, y: 500, width: 180, height: 26)
        let rightPreview = CGRect(x: 300, y: 350, width: 420, height: 330)

        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 150, y: 512), anchorRect: anchor, previewRect: rightPreview),
            .onAnchor
        )
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 450, y: 500), anchorRect: anchor, previewRect: rightPreview),
            .onPreview
        )
        // Horizontal bridge and diagonal toward lower/upper edges of the preview stay in buffer
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 290, y: 512), anchorRect: anchor, previewRect: rightPreview),
            .inBuffer
        )
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 295, y: 400), anchorRect: anchor, previewRect: rightPreview),
            .inBuffer
        )
        // Moving down to neighboring sidebar row under the anchor is outside
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 150, y: 470), anchorRect: anchor, previewRect: rightPreview),
            .outside
        )
        // Moving above the preview is outside
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 450, y: 700), anchorRect: anchor, previewRect: rightPreview),
            .outside
        )

        // Left, above, and below popover buffers
        let leftPreview = CGRect(x: -340, y: 350, width: 420, height: 330)
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 90, y: 510), anchorRect: anchor, previewRect: leftPreview),
            .inBuffer
        )

        let abovePreview = CGRect(x: 80, y: 550, width: 420, height: 330)
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 200, y: 538), anchorRect: anchor, previewRect: abovePreview),
            .inBuffer
        )

        let belowPreview = CGRect(x: 80, y: 150, width: 420, height: 330)
        XCTAssertEqual(
            FileHoverPreview.trackingZone(for: CGPoint(x: 200, y: 490), anchorRect: anchor, previewRect: belowPreview),
            .inBuffer
        )
    }

    func testShouldKeepOpenAllowsReleasingCommandOnceOverPreview() {
        // Before entering preview: Command must remain held on anchor and across buffer
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .onAnchor, commandHeld: true, hasEnteredPreview: false))
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .inBuffer, commandHeld: true, hasEnteredPreview: false))
        XCTAssertFalse(FileHoverPreview.shouldKeepOpen(zone: .onAnchor, commandHeld: false, hasEnteredPreview: false))
        XCTAssertFalse(FileHoverPreview.shouldKeepOpen(zone: .inBuffer, commandHeld: false, hasEnteredPreview: false))
        XCTAssertFalse(FileHoverPreview.shouldKeepOpen(zone: .outside, commandHeld: true, hasEnteredPreview: false))

        // Inside preview: Command can be released so the user can scroll/view freely
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .onPreview, commandHeld: true, hasEnteredPreview: false))
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .onPreview, commandHeld: false, hasEnteredPreview: false))
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .onPreview, commandHeld: false, hasEnteredPreview: true))

        // Grazing buffer edge after entering preview does not flicker closed without Command
        XCTAssertTrue(FileHoverPreview.shouldKeepOpen(zone: .inBuffer, commandHeld: false, hasEnteredPreview: true))
        // Returning to anchor without Command or exiting completely dismisses
        XCTAssertFalse(FileHoverPreview.shouldKeepOpen(zone: .onAnchor, commandHeld: false, hasEnteredPreview: true))
        XCTAssertFalse(FileHoverPreview.shouldKeepOpen(zone: .outside, commandHeld: false, hasEnteredPreview: true))
    }

    func testMakePreviewContentViewUsesNativeEnginesForPDFImageAndMarkdown() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // PDF -> native PDFView (not QLPreviewView)
        var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 300)
        let pdfData = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: pdfData as CFMutableData))
        let ctx = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
        let pdfURL = dir.appendingPathComponent("Slide.pdf")
        try (pdfData as Data).write(to: pdfURL)

        let frame = CGRect(x: 0, y: 0, width: 420, height: 330)
        let pdfPreview = FileHoverPreview.makePreviewContentView(for: pdfURL, frame: frame)
        XCTAssertTrue(pdfPreview is PDFView)

        // Image -> native NSImageView
        let image = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let imgURL = dir.appendingPathComponent("Figure.png")
        try png.write(to: imgURL)

        let imgPreview = FileHoverPreview.makePreviewContentView(for: imgURL, frame: frame)
        XCTAssertTrue(imgPreview is NSImageView)

        // Markdown -> native scroll text view fallback when no custom renderer registered
        let mdURL = dir.appendingPathComponent("Note.md")
        try Data("# Heading\nBody".utf8).write(to: mdURL)
        let mdPreview = FileHoverPreview.makePreviewContentView(for: mdURL, frame: frame)
        XCTAssertTrue(mdPreview is NSScrollView)
    }

    func testFileNamePopoverContentFitsLastCharacterWithoutWrappingOrClipping() throws {
        let samples = [
            "README.md",
            "Document.pdf",
            "a.md",
            "b.pdf",
            "Lecture 1 - Introduction.pdf",
            "Very Long File Name That Wraps Across Multiple Lines In Popover.md",
            "A_Very_Long_File_Name_Without_Spaces_To_See_Wrapping_Behavior.pdf"
        ]

        for name in samples {
            let content = CommandFileHoverPreview.makeFileNamePopoverContent(for: name, maxWidth: 260)
            let label = try XCTUnwrap(content.subviews.first as? NSTextField)
            XCTAssertEqual(label.stringValue, name)
            let cell = try XCTUnwrap(label.cell)
            let measured = cell.cellSize(
                forBounds: CGRect(x: 0, y: 0, width: label.frame.width, height: .greatestFiniteMagnitude)
            )
            XCTAssertLessThanOrEqual(
                ceil(measured.height),
                label.frame.height,
                "Label frame \(label.frame.size) should fit '\(name)' without wrapping/clipping extra lines (measured \(measured))"
            )
            XCTAssertGreaterThanOrEqual(content.frame.width, label.frame.width + 20)
            XCTAssertGreaterThanOrEqual(content.frame.height, label.frame.height + 12)
        }
    }

    func testFileNamePopoverGrowsWithTheNameAndStaysOneLineHigh() {
        let names = ["a.md", "Lecture 1 - Introduction.pdf", String(repeating: "Long name ", count: 10) + ".pdf"]
        let sizes = names.map { CommandFileHoverPreview.makeFileNamePopoverContent(for: $0, maxWidth: 1200).frame.size }
        XCTAssertEqual(sizes.map(\.width), sizes.map(\.width).sorted())
        XCTAssertLessThan(sizes[0].width, sizes[1].width)
        XCTAssertGreaterThan(sizes[2].width, 400)
        XCTAssertEqual(sizes.map(\.height), [46, 46, 46])
    }

    func testFileNameWidthIsLimitedByTheScreen() {
        XCTAssertEqual(CommandFileHoverPreview.maxFileNameWidth(besideAnchorEndingAt: 250, screenMaxX: 1500), 1200)
        XCTAssertEqual(CommandFileHoverPreview.maxFileNameWidth(besideAnchorEndingAt: 1450, screenMaxX: 1500), 260)
        XCTAssertEqual(CommandFileHoverPreview.maxFileNameWidth(besideAnchorEndingAt: nil, screenMaxX: nil), 260)
    }
}
