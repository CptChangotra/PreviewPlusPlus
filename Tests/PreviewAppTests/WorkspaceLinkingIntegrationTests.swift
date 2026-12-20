import AppKit
import Foundation
import PreviewCore
@testable import PreviewApp
@testable import PreviewMarkdown
import XCTest

@MainActor
final class WorkspaceLinkingIntegrationTests: XCTestCase {
    private func makeSessionWithWorkspace() throws -> (WorkspaceSessionController, AppCoordinator, URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = dir.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let ws = Workspace(name: "TestWS", rootPath: root.path)
        try store.saveWorkspace(ws)
        let coordinator = AppCoordinator(store: store)
        return (coordinator.session(for: ws.id), coordinator, dir, root)
    }

    func testIndependentFileBlocksAttachmentsGraphAndWikilinkOncePerSession() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let note = dir.appendingPathComponent("Independent.md")
        try Data("# Independent\n\n[[Missing Note]]\n".utf8).write(to: note)

        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let tempWS = Workspace(name: "Independent")
        let session = WorkspaceSessionController(workspace: tempWS, coordinator: coordinator, isTemporaryWindow: true)
        session.openFile(note, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tab = try XCTUnwrap(session.activeTab)

        XCTAssertFalse(session.isTabInsideWorkspace(tab))
        XCTAssertFalse(session.isWorkspaceGraphEnabled)

        // Graph tab blocked outside workspace
        session.openGraphTab()
        XCTAssertFalse(session.tabs.contains { $0.kind == .graph })

        // Image drop blocked and presents one-time notice
        let droppedLink = session.insertMarkdownAttachments(urls: [], imageData: Data("img".utf8), into: tab.id)
        XCTAssertNil(droppedLink)
        XCTAssertEqual(session.independentFileNotice?.noteURL.standardizedFileURL, note.standardizedFileURL)

        // Dismiss and trigger wikilink click -> shows notice once per session for that file
        session.independentFileNotice = nil
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "Missing Note", isWikilink: true, openInNewTab: false), from: tab)
        XCTAssertNotNil(session.independentFileNotice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Missing Note.md").path))

        // Second wikilink click in same file does not re-open alert sheet
        session.independentFileNotice = nil
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "Missing Note", isWikilink: true, openInNewTab: false), from: tab)
        XCTAssertNil(session.independentFileNotice)
    }

    func testCommandHoverOverALinkPreviewsItsFile() async throws {
        let (session, app, dir, root) = try makeSessionWithWorkspace()
        defer { withExtendedLifetime(app) {}; try? FileManager.default.removeItem(at: dir) }
        let target = root.appendingPathComponent("Target.md")
        try Data("# Target".utf8).write(to: target)
        let source = "Intro\n\nSee [[Target#Part|the note]] and [[Missing]] or [plain](Target.md).\n\n```\n[[Target]]\n```\n"
        let note = root.appendingPathComponent("Note.md")
        try Data(source.utf8).write(to: note)
        session.openFile(note, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let tab = try XCTUnwrap(session.activeTab)
        let index = try XCTUnwrap(session.activeLinkIndex)
        for _ in 0..<100 where index.isIndexing || session.resolveMarkdownLinkMeta(target: "Target", isWikilink: true, for: tab.id).isResolved == false {
            try await Task.sleep(for: .milliseconds(20))
        }

        for readOnly in [false, true] {
            let editor = MarkdownEditorView(
                text: .constant(source), readOnly: readOnly, resolveLinkMeta: session.makeMarkdownLinkMetaResolver(for: tab.id)
            )
            let coordinator = editor.makeCoordinator()
            let view = editor.makeConfiguredTextView(coordinator: coordinator)
            coordinator.textView = view
            view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
            coordinator.applyHighlighting(to: view, cursor: 0)
            func middle(of text: String, from start: Int = 0) throws -> CGPoint {
                let all = source as NSString
                let range = all.range(of: text, range: NSRange(location: start, length: all.length - start))
                let layout = try XCTUnwrap(view.layoutManager), container = try XCTUnwrap(view.textContainer)
                let rect = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
                return CGPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
            }
            let hit = try XCTUnwrap(coordinator.linkedFile(at: try middle(of: "the note")))
            XCTAssertEqual(hit.url.resolvingSymlinksInPath(), target.resolvingSymlinksInPath())
            XCTAssertTrue(hit.rect.contains(try middle(of: "the note")))
            XCTAssertNotNil(coordinator.linkedFile(at: try middle(of: "plain")))
            XCTAssertNil(coordinator.linkedFile(at: try middle(of: "Missing")), "there is no file to show")
            XCTAssertNil(coordinator.linkedFile(at: try middle(of: "Intro")))
            XCTAssertNil(coordinator.linkedFile(at: CGPoint(x: 690, y: try middle(of: "the note").y)), "beside the text")
            let code = (source as NSString).range(of: "```").location
            XCTAssertNil(coordinator.linkedFile(at: try middle(of: "[[Target]]", from: code)), "code is not a link")
        }
    }

    func testMissingWikilinkCannotCreateNoteThroughOutsideFolderAlias() throws {
        let (session, coordinator, dir, root) = try makeSessionWithWorkspace()
        defer {
            _ = coordinator
            session.activeLinkIndex?.stop()
            try? FileManager.default.removeItem(at: dir)
        }
        let other = dir.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: other)
        let note = root.appendingPathComponent("Source.md")
        try Data("[[Alias/Missing]]".utf8).write(to: note)
        session.openFile(note, inNewTab: true)
        let source = try XCTUnwrap(session.activeTab)
        session.openMarkdownLink(.init(target: "Alias/Missing", isWikilink: true, openInNewTab: false), from: source)
        XCTAssertEqual(session.activeTab?.id, source.id)
        XCTAssertEqual(session.activeTab?.filePath, source.filePath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.appendingPathComponent("Missing.md").path))
    }

    func testWorkspaceWikilinkCreateNavigateHistoryAndCmdClickExistingTab() throws {
        let (session, coordinator, dir, root) = try makeSessionWithWorkspace()
        defer {
            session.activeLinkIndex?.stop()
            try? FileManager.default.removeItem(at: dir)
        }

        let source = root.appendingPathComponent("Source.md")
        try Data("# Source\nLink to [[Created Note]] and [[Existing]]\n".utf8).write(to: source)
        let existing = root.appendingPathComponent("Existing.md")
        try Data("# Existing Note\nBack to [[Source]]\n".utf8).write(to: existing)

        session.activeLinkIndex?.rebuildSynchronously()
        session.openFile(source, inNewTab: true)
        let sourceTab = try XCTUnwrap(session.activeTab)

        // 1. Clicking unresolved wikilink creates missing `.md` note and navigates in same clean tab
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "Created Note", isWikilink: true, openInNewTab: false), from: sourceTab)
        let createdURL = root.appendingPathComponent("Created Note.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: createdURL.path))
        XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(try XCTUnwrap(session.activeTab?.fileURL)), WorkspaceScopeGate.resolveCanonicalURL(createdURL))

        // 2. Back/Forward history works across files in same tab
        XCTAssertTrue(session.canGoBack)
        XCTAssertTrue(session.navigateBack())
        XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(try XCTUnwrap(session.activeTab?.fileURL)), WorkspaceScopeGate.resolveCanonicalURL(source))
        XCTAssertTrue(session.navigateForward())
        XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(try XCTUnwrap(session.activeTab?.fileURL)), WorkspaceScopeGate.resolveCanonicalURL(createdURL))

        // 3. Open Existing in second tab, then Cmd+Click from Created Note focuses existing tab
        session.openFile(existing, inNewTab: true)
        let existingTabID = try XCTUnwrap(session.activeTab?.id)
        session.selectTab(sourceTab.id)
        let currentSourceTab = try XCTUnwrap(session.activeTab)
        session.openMarkdownLink(MarkdownRenderedLinkClick(target: "Existing", isWikilink: true, openInNewTab: true), from: currentSourceTab)
        XCTAssertEqual(session.activeTab?.id, existingTabID)

        // 4. Backlinks include Source
        XCTAssertEqual(session.activeBacklinks().map(\.sourceTitle), ["Source"])

        // 5. Same-workspace image drop links directly without duplicating
        let insideImg = root.appendingPathComponent("media/pic.png")
        try FileManager.default.createDirectory(at: insideImg.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: insideImg)
        let inserted = session.insertMarkdownAttachments(urls: [insideImg], imageData: nil, into: existingTabID)
        XCTAssertEqual(inserted, "![[pic.png]]")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachments/pic.png").path))

        // 6. Settings persistence for Markdown v1.1 fields
        coordinator.updateAppSettings { settings in
            settings.attachmentFolderMode = .customFolder
            settings.customAttachmentFolderName = "Assets"
            settings.markdownLinkFormat = .markdown
            settings.loadRemoteMarkdownImages = true
            settings.livePreviewImagesInEditMode = false
        }
        let fetched = try coordinator.store.fetchSettings()
        XCTAssertEqual(fetched.attachmentFolderMode, .customFolder)
        XCTAssertEqual(fetched.customAttachmentFolderName, "Assets")
        XCTAssertEqual(fetched.markdownLinkFormat, .markdown)
        XCTAssertTrue(fetched.loadRemoteMarkdownImages)
        XCTAssertFalse(fetched.livePreviewImagesInEditMode)
    }

    func testGraphTabReuseAndBackgroundNodeOpening() throws {
        let (session, coordinator, dir, root) = try makeSessionWithWorkspace()
        defer {
            _ = coordinator
            session.activeLinkIndex?.stop()
            try? FileManager.default.removeItem(at: dir)
        }

        let note = root.appendingPathComponent("Alpha.md")
        try Data("# Alpha".utf8).write(to: note)
        session.activeLinkIndex?.rebuildSynchronously()

        XCTAssertTrue(session.isWorkspaceGraphEnabled)
        session.openGraphTab()
        let graphTabID = try XCTUnwrap(session.activeTab?.id)
        XCTAssertEqual(session.activeTab?.kind, .graph)

        // Calling openGraphTab again reuses the existing tab
        session.openGraphTab()
        XCTAssertEqual(session.tabs.filter { $0.kind == .graph }.count, 1)

        // Background open (Cmd+Click) opens tab without switching focus away from Graph View
        let node = GraphNode(
            id: WorkspaceScopeGate.resolveCanonicalURL(note).path,
            label: "Alpha",
            relativePath: "Alpha.md",
            fileURL: note,
            kind: .markdown,
            isUnresolved: false,
            degree: 0,
            position: .zero
        )
        session.openGraphNode(node, inBackground: true)
        XCTAssertEqual(session.activeTab?.id, graphTabID)
        XCTAssertTrue(session.tabs.contains { $0.filePath == WorkspaceScopeGate.resolveCanonicalURL(note).path })
    }
}

extension WorkspaceLinkingIntegrationTests {
    func testCompletionSnapshotFollowsRefreshAndIgnoresSidebarFilter() throws {
        let (session, coordinator, dir, root) = try makeSessionWithWorkspace()
        defer {
            withExtendedLifetime(coordinator) {}
            try? FileManager.default.removeItem(at: dir)
        }
        let nested = root.appendingPathComponent("Course")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let note = root.appendingPathComponent("Todo.md")
        let lecture = nested.appendingPathComponent("Lecture.pdf")
        try Data().write(to: note)
        try Data().write(to: lecture)
        session.tagsByPath[note.path] = .todo
        session.uiState.activeTagFilter = .todo
        session.refreshFileTree()
        XCTAssertEqual(session.fileTree.map(\.name), ["Todo.md"])
        XCTAssertEqual(session.workspaceFileNames, ["Lecture.pdf", "Todo.md"])
        try FileManager.default.removeItem(at: lecture)
        XCTAssertEqual(session.workspaceFileNames, ["Lecture.pdf", "Todo.md"])
        session.refreshFileTree()
        XCTAssertEqual(session.workspaceFileNames, ["Todo.md"])
    }

    func testWorkspaceSwitchReleasesOldIndexAndEditorAfterSaving() throws {
        let (session, coordinator, dir, root) = try makeSessionWithWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let note = root.appendingPathComponent("Class.md")
        try Data("Original".utf8).write(to: note)
        session.openFile(note, inNewTab: true)
        let tab = try XCTUnwrap(session.activeTab)
        _ = session.markdownController(for: tab.id)
        session.activeLinkIndex?.rebuildSynchronously()
        weak var oldIndex: WorkspaceLinkIndex?
        autoreleasepool {
            oldIndex = session.activeLinkIndex
            XCTAssertNotNil(oldIndex)
            XCTAssertTrue(coordinator.linkIndex(for: session.workspace) === oldIndex)
        }
        session.updateMarkdownText("My edit", for: tab.id)
        let next = Workspace(name: "Next")
        try coordinator.store.saveWorkspace(next)
        session.switchWorkspace(to: next)
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "My edit")
        XCTAssertTrue(session.markdownControllers.isEmpty)
        XCTAssertTrue(session.workspaceFileNames.isEmpty)
        XCTAssertNil(session.retainedLinkIndex)
        XCTAssertNil(oldIndex)
    }
}
