import AppKit
@testable import PreviewApp
import PreviewPDF
import XCTest

final class TextBoxPreferencesTests: XCTestCase {
    @MainActor
    func testNamedPresetsRoundTripAndCanBeRemovedIndividually() async throws {
        var style = TextBoxStyle()
        style.font = try XCTUnwrap(NSFont(name: "Georgia-Italic", size: 19))
        style.textColor = NSColor(srgbRed: 0.13, green: 0.24, blue: 0.67, alpha: 0.65)
        style.fill = NSColor(srgbRed: 0.94, green: 0.85, blue: 0.68, alpha: 0.8)
        style.borderWidth = 1.5
        style.borderDash = [2, 4]
        style.alignment = .center

        let archived = try XCTUnwrap(TextBoxPreferences.addingPreset(named: "  Annotations  ", style: style, to: Data()))
        let decoded = TextBoxPreferences.presets(from: archived)
        let first = try XCTUnwrap(decoded.first)
        XCTAssertEqual(first.name, "Annotations")
        XCTAssertEqual(first.style, style)
        XCTAssertNil(TextBoxPreferences.addingPreset(named: "annotations", style: style, to: archived))
        XCTAssertNil(TextBoxPreferences.addingPreset(named: "Heading", style: style, to: archived))

        let twoPresets = try XCTUnwrap(TextBoxPreferences.addingPreset(named: "Other", style: TextBoxStyle(), to: archived))
        XCTAssertEqual(TextBoxPreferences.presets(from: twoPresets).first?.id, first.id)
        let remaining = try XCTUnwrap(TextBoxPreferences.removingPreset(first.id, from: twoPresets))
        XCTAssertEqual(TextBoxPreferences.presets(from: remaining).map(\.name), ["Other"])
    }
}
