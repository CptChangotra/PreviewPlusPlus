import AppKit
@testable import PreviewEPUB
import WebKit
import XCTest

@MainActor
final class EPUBPageWaveTests: XCTestCase {
    private var window: NSWindow!
    private var webView: WKWebView!

    override func setUp() async throws {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 400, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        window.contentView = webView
        window.orderFrontRegardless()
    }

    override func tearDown() async throws {
        window.contentView = nil
        window.close()
    }

    private func wait(for condition: () -> Bool) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    }

    func testTheCoverTakesNoClicksAndLeavesAfterTheWipe() async throws {
        let wave = EPUBPageWave(over: webView, picture: NSImage(size: NSSize(width: 4, height: 4)), background: .white)
        XCTAssertTrue(wave.cover.superview === webView)
        XCTAssertNil(wave.cover.hitTest(NSPoint(x: 10, y: 10)))
        wave.reveal()
        XCTAssertNotNil(wave.cover.layer?.mask)
        try await wait { wave.cover.superview == nil }
        XCTAssertNil(wave.cover.superview)
    }

    func testTheCoverNeverStaysWhenThePageDoesNotAnswer() async throws {
        let wave = EPUBPageWave(over: webView, picture: nil, background: .black)
        try await wait { wave.cover.superview == nil }
        XCTAssertNil(wave.cover.superview)
    }

    func testANewStyleIsAppliedBehindThePictureAndUncovered() async throws {
        let coordinator = EPUBWebView.Coordinator()
        webView.loadHTMLString("<html><body><p>Page</p></body></html>", baseURL: nil)
        try await Task.sleep(for: .milliseconds(600))
        coordinator.appearance.theme = .night
        coordinator.waveTypographyCSS(to: webView, from: coordinator.appearance.theme.palette())
        try await wait { coordinator.pageWave != nil }
        let cover = try XCTUnwrap(coordinator.pageWave?.cover)
        try await wait { cover.superview == nil }
        XCTAssertNil(cover.superview)
        coordinator.endPageWave()
        XCTAssertNil(coordinator.pageWave)
    }
}
