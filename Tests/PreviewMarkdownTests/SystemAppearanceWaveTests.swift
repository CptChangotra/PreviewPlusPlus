import AppKit
@testable import PreviewMarkdown
import XCTest

@MainActor
final class SystemAppearanceWaveTests: XCTestCase {
    private var window: NSWindow!
    private var view: NSScrollView!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .aqua)
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 300, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        view.drawsBackground = true
        window.contentView = view
        window.orderFrontRegardless()
    }

    override func tearDown() async throws {
        window.contentView = nil
        window.close()
        NSApp.appearance = nil
    }

    private func makeWave(reducesMotion: Bool = false) -> SystemAppearanceWave {
        let wave = SystemAppearanceWave(over: view)
        wave.reducesMotion = { reducesMotion }
        return wave
    }

    func testTheOldLookIsHeldThenWipedAway() async throws {
        let wave = makeWave()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let cover = try XCTUnwrap(wave.cover)
        XCTAssertTrue(cover.superview === view)
        XCTAssertNil(cover.hitTest(NSPoint(x: 10, y: 10)))
        for _ in 0..<150 where wave.cover != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(wave.cover)
        XCTAssertNil(cover.superview)
    }

    /// In Focus Mode the page runs under the title bar. AppKit then adds an edge effect to the scroll view,
    /// and a picture of the whole scroll view came out blank, so nothing seemed to be wiped.
    func testThePictureShowsThePageUnderATitleBar() async throws {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.setFrame(NSRect(x: 60, y: 60, width: 300, height: 300), display: true)
        let text = NSTextView(frame: view.bounds)
        text.string = Array(repeating: "A line of the note.", count: 80).joined(separator: "\n")
        view.hasVerticalScroller = true
        view.documentView = text
        try await Task.sleep(for: .milliseconds(300))
        let wave = makeWave()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let cover = try XCTUnwrap(wave.cover as? NSImageView)
        let picture = try XCTUnwrap(cover.image?.representations.first as? NSBitmapImageRep)
        let middle = try XCTUnwrap(picture.colorAt(x: picture.pixelsWide - 20, y: picture.pixelsHigh / 2))
        XCTAssertEqual(middle.alphaComponent, 1, "the old page, not a hole")
    }

    func testAChangeThatStaysLightShowsAtOnce() {
        let wave = makeWave()
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastAqua)
        XCTAssertNil(wave.cover)
    }

    func testReduceMotionAndAViewOffScreenSkipTheWipe() {
        let still = makeWave(reducesMotion: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        XCTAssertNil(still.cover)
        window.contentView = nil
        let away = makeWave()
        NSApp.appearance = NSAppearance(named: .aqua)
        XCTAssertNil(away.cover)
    }
}
