import AppKit
import PreviewCore
import PreviewPDF
import WebKit
@testable import PreviewApp
import XCTest

final class DocumentAppearanceTests: XCTestCase {
    /// The Settings row for PDF pages reads and writes the key that `PDFPageAppearance` owns.
    func testPDFPagesAndOtherDocumentsSaveTheSameValues() {
        XCTAssertEqual(Set(DocumentAppearance.allCases.map(\.rawValue)), Set(PDFPageAppearance.allCases.map(\.rawValue)))
    }

    func testBookThemesReadBackAsTheChoiceThatSetThem() {
        for choice in DocumentAppearance.allCases {
            XCTAssertEqual(DocumentAppearance(epubTheme: choice.epubTheme), choice)
        }
        XCTAssertEqual(DocumentAppearance(epubTheme: .paper), .alwaysLight)
        XCTAssertEqual(DocumentAppearance(epubTheme: .midnight), .alwaysDark)
    }

    @MainActor
    func testDefaultBookThemeIsSavedAndReachesEveryWindow() throws {
        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let first = coordinator.session(for: coordinator.defaultWorkspaceID)
        let second = Workspace(name: "Other", rootPath: NSTemporaryDirectory())
        try store.saveWorkspace(second)
        let other = coordinator.session(for: second.id)

        XCTAssertEqual(coordinator.epubDefaultAppearance, .followSystem)
        coordinator.epubDefaultAppearance = .alwaysDark

        XCTAssertEqual(first.epubAppearance(for: UUID()).theme, .night)
        XCTAssertEqual(other.epubAppearance(for: UUID()).theme, .night)
        XCTAssertEqual(AppCoordinator(store: store).epubGlobalAppearance.theme, .night)
    }

    /// macOS is light throughout, so anything dark got there from its own setting.
    @MainActor
    func testEachSettingChangesItsOwnKindOfDocumentAndNoOther() async throws {
        let keys = [DocumentAppearance.markdownKey, DocumentAppearance.textKey, DocumentAppearance.imageKey]
        let appAppearance = NSApplication.shared.appearance
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        keys.forEach(UserDefaults.standard.removeObject)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Appearance-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            NSApplication.shared.appearance = appAppearance
            keys.forEach(UserDefaults.standard.removeObject)
            try? FileManager.default.removeItem(at: folder)
        }

        let note = folder.appendingPathComponent("Note.md")
        let text = folder.appendingPathComponent("Plain.txt")
        let image = folder.appendingPathComponent("Dot.png")
        try "# Title\n\nSome words.".write(to: note, atomically: true, encoding: .utf8)
        try "Some words.".write(to: text, atomically: true, encoding: .utf8)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: image)

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Lab", rootPath: folder.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        coordinator.presentWindow(for: workspace.id)
        let session = coordinator.session(for: workspace.id)
        let window = try XCTUnwrap(coordinator.window(forSession: session))
        defer { window.close() }

        /// Whether the view on screen is drawn dark.
        func isShownDark(_ name: String, _ find: (NSView) -> Bool) throws -> Bool {
            let view = try XCTUnwrap(window.contentView.flatMap { Self.shownView(in: $0, where: find) }, name)
            return view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        /// Lets the views settle, then waits for the expected look: a shared CI machine can redraw late.
        func settledDark(_ name: String, _ find: (NSView) -> Bool, expecting: Bool) async throws -> Bool {
            try await Task.sleep(for: .milliseconds(300))
            for _ in 0..<100 where try isShownDark(name, find) != expecting { try await Task.sleep(for: .milliseconds(50)) }
            return try isShownDark(name, find)
        }
        /// Opens or returns to a file, and reports the same for its view.
        func isDark(_ file: URL, _ name: String, _ find: (NSView) -> Bool, expecting: Bool) async throws -> Bool {
            session.openFile(file, inNewTab: true, allowOutsideWorkspacePrompt: false)
            var found: NSView?
            for _ in 0..<100 where found == nil {
                try await Task.sleep(for: .milliseconds(50))
                found = window.contentView.flatMap { Self.shownView(in: $0, where: find) }
            }
            return try await settledDark(name, find, expecting: expecting)
        }
        let isTextView: (NSView) -> Bool = { $0 is NSTextView || $0 is WKWebView }
        let isImageView: (NSView) -> Bool = { String(describing: type(of: $0)).contains("SelectableImageView") }
        func shown(expecting: [Bool]) async throws -> [Bool] {
            [
                try await isDark(note, "Markdown", isTextView, expecting: expecting[0]),
                try await isDark(text, "text", isTextView, expecting: expecting[1]),
                try await isDark(image, "image", isImageView, expecting: expecting[2])
            ]
        }

        var dark = try await shown(expecting: [false, false, false])
        XCTAssertEqual(dark, [false, false, false], "following macOS")
        let documents = [(note, isTextView), (text, isTextView), (image, isImageView)]
        for (index, (key, (file, find))) in zip(keys, documents).enumerated() {
            _ = try await isDark(file, key, find, expecting: false)
            // Changed with the document on screen, as from the Settings window.
            UserDefaults.standard.set(DocumentAppearance.alwaysDark.rawValue, forKey: key)
            let changed = try await settledDark(key, find, expecting: true)
            XCTAssertTrue(changed, "\(key) changes the open document")
            let onlyThisOne = keys.indices.map { $0 == index }
            dark = try await shown(expecting: onlyThisOne)
            XCTAssertEqual(dark, onlyThisOne, key)
            UserDefaults.standard.removeObject(forKey: key)
        }

        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.set(DocumentAppearance.alwaysLight.rawValue, forKey: DocumentAppearance.markdownKey)
        dark = try await shown(expecting: [false, true, true])
        XCTAssertEqual(dark, [false, true, true], "light Markdown while macOS is dark")
    }

    /// The deepest visible view that matches, so a tab that is parked out of sight does not count.
    @MainActor
    private static func shownView(in view: NSView, where matches: (NSView) -> Bool) -> NSView? {
        guard !view.isHiddenOrHasHiddenAncestor else { return nil }
        for child in view.subviews {
            if let found = shownView(in: child, where: matches) { return found }
        }
        return matches(view) && !view.visibleRect.isEmpty ? view : nil
    }
}
