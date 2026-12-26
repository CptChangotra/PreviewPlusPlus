import AppKit
import PreviewCore
@testable import PreviewApp
import XCTest

final class WorkspaceWindowHostingTests: XCTestCase {
    /// SwiftUI resizes a window whose content view is its own, and could widen it without end while an animation
    /// ran, until AppKit threw. That only happens in a SwiftUI app, not in a test, so this checks the setup.
    @MainActor
    func testSwiftUIViewIsNotTheContentViewOfTheWindow() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: NSTemporaryDirectory())
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        coordinator.presentWindow(for: workspace.id)
        let window = try XCTUnwrap(coordinator.window(forSession: coordinator.session(for: workspace.id)))
        defer { window.close() }

        let content = try XCTUnwrap(window.contentView)
        XCTAssertFalse(isSwiftUIHost(content))
        let host = try XCTUnwrap(content.subviews.first)
        XCTAssertTrue(isSwiftUIHost(host))

        // The window still sets its own limits, and SwiftUI still fills it, title bar included.
        var minimum = WindowPlacementCalculator.defaultMinimumSize
        minimum.height += window.frame.height - window.contentLayoutRect.height
        XCTAssertGreaterThan(minimum.height, WindowPlacementCalculator.defaultMinimumSize.height)
        XCTAssertEqual(window.minSize, minimum)
        // Only a little above the minimum: macOS shrinks a taller window to fit a small screen, like the one in CI.
        for size in [NSSize(width: minimum.width + 60, height: minimum.height + 40), minimum] {
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            window.layoutIfNeeded()
            XCTAssertEqual(window.frame.size, size)
            XCTAssertEqual(host.frame, NSRect(origin: .zero, size: size))
        }
    }

    private func isSwiftUIHost(_ view: NSView) -> Bool {
        String(describing: type(of: view)).hasPrefix("NSHostingView")
    }
}
