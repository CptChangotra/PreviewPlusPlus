@testable import PreviewApp
import SwiftUI
import XCTest

final class CountdownWorkspaceTileTests: XCTestCase {
    @MainActor
    func testHoverUsesSidebarFillAndClearsWhenCursorLeaves() {
        XCTAssertEqual(
            CountdownWorkspaceTileBackground.hoverFill(isHovered: true),
            AppSurfaceColors.sidebarButtonFill
        )
        XCTAssertEqual(CountdownWorkspaceTileBackground.hoverFill(isHovered: false), .clear)
    }
}
