import AppKit
import PreviewCore
import PreviewMarkdown
import SwiftUI
@testable import PreviewApp
import XCTest

@MainActor
final class RTFDocumentTests: XCTestCase {
    func testNewDocumentSheetOnlyOffersMarkdownAndPDF() {
        XCTAssertEqual(NewDocumentType.allCases, [.markdown, .pdf])
    }

    private let fixture = Data(#"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}{\colortbl;\red255\green0\blue0;}\f0\fs32\qc\b Hello\b0  \cf1 world}"#.utf8)

    private func makeWorkspace() throws -> (AppCoordinator, WorkspaceSessionController, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let workspace = coordinator.createWorkspace(name: "Rich Text", color: .sage, rootURL: root)
        return (coordinator, coordinator.session(for: workspace.id), root)
    }

    private func assertStyled(_ text: NSAttributedString) throws {
        XCTAssertTrue(text.string.hasPrefix("Hello world"))
        let font = try XCTUnwrap(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        XCTAssertEqual(font.pointSize, 16, accuracy: 0.1)
        let color = try XCTUnwrap(text.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor)
        // The RTF reader assigns a color profile. Compare in the same space as the original.
        let original = try NSAttributedString(data: fixture, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        let expected = try XCTUnwrap(original.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor)
        let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
        let reference = try XCTUnwrap(expected.usingColorSpace(.sRGB))
        XCTAssertEqual(rgb.redComponent, reference.redComponent, accuracy: 0.01)
        XCTAssertEqual(rgb.greenComponent, reference.greenComponent, accuracy: 0.01)
        XCTAssertEqual(rgb.blueComponent, reference.blueComponent, accuracy: 0.01)
        let style = try XCTUnwrap(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .center)
    }

    func testOpenEditSaveAsAndRestorePreserveAttributedRuns() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Lecture.RTF")
        try fixture.write(to: url)
        session.openFile(url)
        let tab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(tab.kind, .rtf)
        XCTAssertTrue(tab.kind.isEditableText)
        await session.rtfLoadTasks[tab.id]?.value
        let doc = try XCTUnwrap(session.rtfDocuments[tab.id])
        try assertStyled(doc.storage)
        XCTAssertEqual(doc.text, "Hello world")
        XCTAssertFalse(session.isDocumentDirty(tab.id))
        doc.storage.append(NSAttributedString(string: " – über 👋"))
        session.didEditRTF(doc, for: tab.id)
        let copy = root.appendingPathComponent("Copy.rtf")
        session.onRequestSaveAsURL = { _ in copy }
        session.saveActiveDocumentAs()
        XCTAssertEqual(try Data(contentsOf: url), fixture)
        XCTAssertEqual(session.activeTab?.fileURL, copy)
        XCTAssertFalse(session.isDocumentDirty(tab.id))
        XCTAssertEqual(try coordinator.store.fetchTabs(for: session.workspace.id).first?.kind, .rtf)
        session.closeTab(tab.id)
        XCTAssertNil(session.rtfDocuments[tab.id])
        session.openFile(copy)
        let reopenedID = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[reopenedID]?.value
        let reopened = try XCTUnwrap(session.rtfDocuments[reopenedID])
        try assertStyled(reopened.storage)
        XCTAssertEqual(reopened.storage.string, "Hello world – über 👋")
    }

    func testNativeEditorFormattingOnlyUndoRedoAndAutosave() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("Formatted.rtf")
        try fixture.write(to: url)
        session.openFile(url)
        let tab = try XCTUnwrap(session.activeTab)
        await session.rtfLoadTasks[tab.id]?.value
        let doc = try XCTUnwrap(session.rtfDocuments[tab.id])
        let controller = session.markdownController(for: tab.id)
        let host = NSHostingView(rootView: PlainTextEditorView(
            richDocument: doc, controller: controller, onChange: { session.didEditRTF(doc, for: tab.id) }
        ))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(controller.textView)
        XCTAssertTrue(editor.isRichText)
        XCTAssertTrue(editor.textStorage === doc.storage)
        window.makeFirstResponder(editor)
        let range = NSRange(location: 6, length: 5)
        editor.setSelectedRange(range)
        session.formatRTF(.underline)
        XCTAssertTrue(session.isDocumentDirty(tab.id))
        XCTAssertEqual(doc.storage.string, "Hello world")
        XCTAssertEqual(doc.storage.attribute(.underlineStyle, at: 6, effectiveRange: nil) as? Int, 1)
        XCTAssertTrue(controller.canUndo)
        controller.undo()
        XCTAssertEqual(doc.storage.attribute(.underlineStyle, at: 6, effectiveRange: nil) as? Int ?? 0, 0)
        controller.redo()
        for (action, trait) in [(WorkspaceSessionController.RTFAction.bold, NSFontTraitMask.boldFontMask),
                                (.italic, .italicFontMask)] {
            editor.setSelectedRange(range)
            session.formatRTF(action)
            let changed = try XCTUnwrap(doc.storage.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
            XCTAssertTrue(NSFontManager.shared.traits(of: changed).contains(trait))
            session.formatRTF(action)
            let restored = try XCTUnwrap(doc.storage.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
            XCTAssertFalse(NSFontManager.shared.traits(of: restored).contains(trait))
        }
        try await Task.sleep(for: .milliseconds(1300))
        XCTAssertFalse(session.isDocumentDirty(tab.id))
        let saved = try RTFDocument(contentsOf: url)
        try assertStyled(saved.storage)
        XCTAssertEqual(saved.storage.attribute(.underlineStyle, at: 6, effectiveRange: nil) as? Int, 1)
    }

    func testEditableRTFReloadKeepsNativeUndoAcrossRemount() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("Undo.rtf")
        try fixture.write(to: url)
        session.openFile(url)
        let id = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[id]?.value
        let original = try XCTUnwrap(session.rtfDocuments[id])
        let controller = session.markdownController(for: id)
        let host = NSHostingView(rootView: AnyView(PlainTextEditorView(
            richDocument: original, controller: controller, onChange: { session.didEditRTF(original, for: id) }
        )))
        host.frame = NSRect(x: 0, y: 0, width: 540, height: 320)
        host.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(controller.textView)
        editor.insertText("!", replacementRange: NSRange(location: original.storage.length, length: 0))
        XCTAssertTrue(session.saveDocument(id))
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(controller.textView)
        try Data(#"{\rtf1\ansi External}"#.utf8).write(to: url, options: .atomic)
        session.checkForExternalDocumentChange(id)
        await session.rtfLoadTasks[id]?.value
        let current = try XCTUnwrap(session.rtfDocuments[id])
        XCTAssertEqual(current.text, "External")
        controller.undo()
        XCTAssertEqual(current.text, "Hello world!")
        controller.undo()
        XCTAssertEqual(current.text, "Hello world")
        try assertStyled(current.storage)
        XCTAssertTrue(session.isDocumentDirty(id))
        session.closeTab(id)
    }

    func testReloadConflictAndCorruptFileSafety() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("Draft.rtf")
        try fixture.write(to: url)
        session.openFile(url)
        let id = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[id]?.value
        let original = try XCTUnwrap(session.rtfDocuments[id])
        let changed = Data(#"{\rtf1\ansi External}"#.utf8)
        try changed.write(to: url, options: .atomic)
        session.checkForExternalDocumentChange(id)
        await session.rtfLoadTasks[id]?.value
        let doc = try XCTUnwrap(session.rtfDocuments[id])
        XCTAssertEqual(doc.storage.string, "External")
        session.didEditRTF(original, for: id)
        XCTAssertFalse(session.isDocumentDirty(id))
        doc.storage.mutableString.append(" local")
        session.didEditRTF(doc, for: id)
        try fixture.write(to: url, options: .atomic)
        XCTAssertFalse(session.saveDocument(id))
        XCTAssertTrue(session.documentConflicts.contains(id))
        XCTAssertEqual(try Data(contentsOf: url), fixture)
        XCTAssertTrue(session.forceSaveDocument(id))
        XCTAssertEqual(try RTFDocument(contentsOf: url).storage.string, "External local")
        let invalid = root.appendingPathComponent("Corrupt.rtf")
        let bytes = Data("not rich text".utf8)
        try bytes.write(to: invalid)
        session.openFile(invalid, inNewTab: true)
        let badID = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[badID]?.value
        XCTAssertNotNil(session.documentLoadErrors[badID])
        XCTAssertNil(session.rtfDocuments[badID])
        XCTAssertFalse(session.saveDocument(badID))
        XCTAssertEqual(try Data(contentsOf: invalid), bytes)
    }

    func testSidebarCreationSearchAndLiveText() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: root)
        }
        let url = try session.createSidebarFile(named: "New.rtf", in: root).get()
        XCTAssertEqual(try RTFDocument(contentsOf: url).storage.string, "")
        XCTAssertThrowsError(try session.createSidebarFile(named: "New.rtf", in: root).get())
        XCTAssertEqual(DocumentKind.detect(for: root.appendingPathComponent("Rich.rtfd")), .unsupported)
        let id = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[id]?.value
        try fixture.write(to: url, options: .atomic)
        session.reloadDocument(id)
        await session.rtfLoadTasks[id]?.value
        let doc = try XCTUnwrap(session.rtfDocuments[id])
        let hits = try WorkspaceContentSearch.search("world", options: .init(), root: root, additionalFiles: [], openMarkdown: [:], kind: .rtf)
        guard case .markdown(let range) = hits.first?.location else { return XCTFail("Missing RTF match") }
        XCTAssertEqual(range, NSRange(location: 6, length: 5))
        XCTAssertTrue(try WorkspaceContentSearch.search("fonttbl", options: .init(), root: root, additionalFiles: [], openMarkdown: [:]).isEmpty)
        doc.storage.mutableString.append(" unsaved")
        session.didEditRTF(doc, for: id)
        let (_, _, buffers) = session.workspaceContentSearchScope()
        XCTAssertEqual(buffers[url], "Hello world unsaved")
        session.openFind()
        session.findQuery = "unsaved"
        XCTAssertEqual(session.markdownFindMatches(in: doc.storage.string), [NSRange(location: 12, length: 7)])
    }

    func testFinderDropCopiesRTFAndKeepsSplitBuffersIndependent() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".rtf")
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: outside)
            try? FileManager.default.removeItem(at: root)
        }
        try fixture.write(to: outside)
        let copy = root.appendingPathComponent(outside.lastPathComponent)
        XCTAssertTrue(WorkspaceFileDrop.accept([NSItemProvider(object: outside as NSURL)], in: session, openInTab: true))
        let deadline = ContinuousClock.now + .seconds(3)
        while session.activeTab == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let first = try XCTUnwrap(session.activeTab)
        await session.rtfLoadTasks[first.id]?.value
        XCTAssertEqual(first.fileURL, copy)
        let doc = try XCTUnwrap(session.rtfDocuments[first.id])
        let other = try FileSystemService().createRTFDocument(named: "Second.rtf", in: root)
        session.openFileInSplitPane(other)
        let second = try XCTUnwrap(session.activeTab)
        await session.rtfLoadTasks[second.id]?.value
        XCTAssertEqual(session.panes.count, 2)
        XCTAssertEqual(session.rtfDocuments[second.id]?.text, "")
        doc.storage.mutableString.append(" edited")
        session.didEditRTF(doc, for: first.id)
        XCTAssertTrue(session.saveDocument(first.id))
        XCTAssertEqual(try RTFDocument(contentsOf: copy).text, "Hello world edited")
        XCTAssertEqual(try RTFDocument(contentsOf: other).text, "")
        XCTAssertEqual(try Data(contentsOf: outside), fixture)
    }

    func testIndependentWindowDropsPendingReadWhenTabCloses() async throws {
        let (coordinator, _, root) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = WorkspaceSessionController(
            workspace: Workspace(name: "Independent"), coordinator: coordinator, isTemporaryWindow: true
        )
        let url = root.appendingPathComponent("Independent.rtf")
        try fixture.write(to: url)
        session.openFile(url)
        let id = try XCTUnwrap(session.activeTab?.id)
        let load = try XCTUnwrap(session.rtfLoadTasks[id])
        session.closeTab(id)
        await load.value
        XCTAssertNil(session.rtfDocuments[id])
        XCTAssertNil(session.rtfLoadTasks[id])
        XCTAssertNil(session.documentLoadErrors[id])
    }

    func testEmbeddedPicturesCannotBeSilentlyStrippedByAutosave() async throws {
        let (coordinator, session, root) = try makeWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("Picture.rtf")
        let bytes = Data(#"{\rtf1\ansi Before{\pict\pngblip 89504E47}After}"#.utf8)
        try bytes.write(to: url)
        session.openFile(url)
        let id = try XCTUnwrap(session.activeTab?.id)
        await session.rtfLoadTasks[id]?.value
        let doc = try XCTUnwrap(session.rtfDocuments[id])
        XCTAssertNotNil(doc.readOnlyReason)
        XCTAssertFalse(session.canEditActiveRTF)
        session.didEditRTF(doc, for: id)
        XCTAssertFalse(session.isDocumentDirty(id))
        XCTAssertThrowsError(try doc.data())
        XCTAssertFalse(session.forceSaveDocument(id))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        try Data(#"{\rtf1\ansi A literal \\pict command}"#.utf8).write(to: url, options: .atomic)
        XCTAssertNil(try RTFDocument(contentsOf: url).readOnlyReason)
    }
}
