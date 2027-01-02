import AppKit
import PreviewCore
import SwiftUI
@testable import PreviewApp
import XCTest

final class WorkspaceFileDropTests: XCTestCase {
    @MainActor
    func testWindowDropOnTrailingEdgeOfMountedFolderTileMovesIntoThatFolder() async throws {
        try await withAsyncWorkspace { session, coordinator, _ in
            session.selectSidebarSpace(.directory)
            let root = try XCTUnwrap(session.workspace.rootURL)
            let sourceFolder = root.appendingPathComponent("Source", isDirectory: true)
            let targetFolder = root.appendingPathComponent("Destination", isDirectory: true)
            for folder in [sourceFolder, targetFolder] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
            let source = sourceFolder.appendingPathComponent("Note.md")
            let destination = targetFolder.appendingPathComponent(source.lastPathComponent)
            let bytes = Data("# Move me".utf8)
            try bytes.write(to: source)
            session.refreshFileTree()

            let frames = DropTargetFramesBox()
            let window = mountSidebar(session, coordinator: coordinator, frames: frames)
            defer { window.contentView = nil; window.close() }
            let tile = try XCTUnwrap(frames.sidebarRegions.allObjects.first {
                $0.kind == .folder(targetFolder, inScrollView: true)
            })
            XCTAssertGreaterThan(tile.bounds.width, 200)
            let edgeInWindow = tile.convert(CGPoint(x: tile.bounds.maxX - 2, y: tile.bounds.midY), to: nil)
            let overlappingRoot = SidebarDropRegionView(frame: tile.convert(tile.bounds, to: window.contentView))
            overlappingRoot.kind = .folder(root, inScrollView: false)
            window.contentView?.addSubview(overlappingRoot)
            frames.sidebarRegions.add(overlappingRoot)
            XCTAssertTrue(overlappingRoot.contains(edgeInWindow, in: window))
            let target = frames.directoryTarget(atScreenPoint: window.convertPoint(toScreen: edgeInWindow))
            XCTAssertEqual(target, .folder(targetFolder))

            let delegate = WorkspaceWindowFileDropDelegate(session: session, dropTargetFrames: frames)
            frames.enterDirectoryDrag(on: .window, target: target)
            frames.enterDirectoryDrag(on: .sidebar, target: target)
            XCTAssertEqual(frames.highlightedDirectoryTarget, .folder(targetFolder))
            frames.exitDirectoryDrag(on: .window)
            frames.exitDirectoryDrag(on: .sidebar)
            XCTAssertNil(frames.highlightedDirectoryTarget)
            frames.enterDirectoryDrag(on: .sidebar, target: target)
            // The window and sidebar may deliver different local coordinates for the same drop.
            XCTAssertTrue(delegate.accept([NSItemProvider(object: source as NSURL)], at: .zero, directoryTarget: target))
            frames.updateDirectoryDrag(on: .sidebar, target: target)
            XCTAssertNil(frames.highlightedDirectoryTarget)
            try await waitForFile(destination, in: session)

            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(source.lastPathComponent).path))
            XCTAssertTrue(session.isFolderExpanded(targetFolder))
        }
    }

    @MainActor
    func testSidebarDropRejectsMissingNativeTargetAndCopiesFinderFileIntoMountedTile() async throws {
        try await withAsyncWorkspace { session, coordinator, directory in
            session.selectSidebarSpace(.directory)
            let root = try XCTUnwrap(session.workspace.rootURL)
            let target = root.appendingPathComponent("Destination", isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let source = directory.appendingPathComponent("Outside.md")
            let bytes = Data("# Copy me".utf8)
            try bytes.write(to: source)
            session.refreshFileTree()

            let frames = DropTargetFramesBox()
            let window = mountSidebar(session, coordinator: coordinator, frames: frames)
            defer { window.contentView = nil; window.close() }
            let tile = try XCTUnwrap(frames.sidebarRegions.allObjects.first {
                $0.kind == .folder(target, inScrollView: true)
            })
            let delegate = WorkspaceWindowFileDropDelegate(
                session: session, dropTargetFrames: frames, surface: .sidebar
            )
            let providers = [NSItemProvider(object: source as NSURL)]
            XCTAssertFalse(delegate.accept(providers, at: CGPoint(x: 40, y: 40)))
            let windowPoint = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
            let directoryTarget = frames.directoryTarget(atScreenPoint: window.convertPoint(toScreen: windowPoint))
            XCTAssertEqual(directoryTarget, .folder(target))
            XCTAssertTrue(delegate.accept(providers, at: .zero, directoryTarget: directoryTarget))
            let destination = target.appendingPathComponent(source.lastPathComponent)
            try await waitForFile(destination, in: session)

            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
        }
    }

    @MainActor
    func testZIPDropCopiesIntoFolderWithoutOpeningOrIndexingAndCanMoveWithinWorkspace() async throws {
        try await withAsyncWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let folder = root.appendingPathComponent("Archives", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let source = directory.appendingPathComponent("Lecture.ZIP")
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            let bytes = Data([0x50, 0x4b, 0x05, 0x06] + Array(repeating: 0, count: 18))
            try bytes.write(to: source)
            let note = root.appendingPathComponent("Notes.md")
            try Data().write(to: note)
            session.openFile(note)
            let tabID = try XCTUnwrap(session.activeTab?.id)

            await session.receiveDirectoryDrop(source, into: folder)

            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            let row = try XCTUnwrap(session.fileTree.first { $0.url == folder }?.children.first)
            XCTAssertEqual(row.url, destination)
            XCTAssertEqual(row.kind, .unsupported)
            XCTAssertFalse(row.isDirectory)
            XCTAssertFalse(row.canOpen)
            XCTAssertTrue(try XCTUnwrap(session.fileTree.first { $0.url == note }).canOpen)
            XCTAssertTrue(session.isFolderExpanded(folder))
            XCTAssertEqual(session.workspaceFileNames, ["Notes.md"])
            XCTAssertEqual(session.tabs.map(\.id), [tabID])

            try Data("replacement".utf8).write(to: source)
            await session.receiveDirectoryDrop(source, into: folder)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            session.setFolderExpanded(false, at: folder)
            session.receiveDroppedFile(destination, openInTab: true)
            XCTAssertTrue(session.isFolderExpanded(folder))
            XCTAssertEqual(session.tabs.map(\.id), [tabID])
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            await session.receiveDirectoryDrop(destination, into: nil)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(source.lastPathComponent)), bytes)
        }
    }

    @MainActor
    func testWindowDropCopiesExtensionlessFileWithoutOpeningTab() async throws {
        try await withAsyncWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let source = directory.appendingPathComponent("LICENSE")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: source)
            let destination = root.appendingPathComponent(source.lastPathComponent)
            XCTAssertTrue(WorkspaceFileDrop.accept([NSItemProvider(object: source as NSURL)], in: session, openInTab: true))
            try await waitForFile(destination, in: session)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertEqual(try Data(contentsOf: destination), bytes)
            XCTAssertTrue(session.tabs.isEmpty)
            session.refreshFileTree()
            XCTAssertEqual(session.fileTree.map(\.kind), [.unsupported])
            XCTAssertTrue(session.workspaceFileNames.isEmpty)
        }
    }

    @MainActor
    func testUnsupportedDropsInGroupsAndFolderlessWorkspacesKeepReferencesOnly() async throws {
        try await withAsyncWorkspace { session, coordinator, directory in
            let file = directory.appendingPathComponent("Data.zip")
            try Data().write(to: file)
            let group = coordinator.createGroup(name: "Files", workspaceID: session.workspace.id, color: .slate)
            session.switchToGroup(group)
            await session.receiveDirectoryDrop(file, into: nil)
            XCTAssertEqual(session.fileTree.map(\.url), [file])
            XCTAssertEqual(try coordinator.store.fetchGroups().first { $0.id == group.id }?.filePaths, [file.path])
            XCTAssertTrue(session.tabs.isEmpty)

            let workspace = coordinator.createWorkspace(name: "References", color: .slate, rootURL: nil)
            session.switchWorkspace(to: workspace)
            await session.receiveDirectoryDrop(file, into: nil)
            await session.receiveDirectoryDrop(directory, into: nil)
            XCTAssertEqual(session.fileTree.map(\.url), [file])
            XCTAssertEqual(try coordinator.store.fetchExternalFilePaths(for: workspace.id), [file.path])
            XCTAssertTrue(session.tabs.isEmpty)

            let independent = WorkspaceSessionController(
                workspace: Workspace(name: "Independent"), coordinator: coordinator, isTemporaryWindow: true
            )
            await independent.receiveDirectoryDrop(file, into: nil)
            XCTAssertEqual(independent.fileTree.map(\.url), [file])
            XCTAssertTrue(independent.tabs.isEmpty)
            XCTAssertTrue(try coordinator.store.fetchExternalFilePaths(for: independent.workspace.id).isEmpty)
        }
    }

    @MainActor
    func testEveryRowOfAnOpenFolderTargetsItAndTheRestTargetsTheRoot() throws {
        try withWorkspace { session, coordinator, _ in
            session.selectSidebarSpace(.directory)
            let root = try XCTUnwrap(session.workspace.rootURL)
            let (archive, lectures, week) = try makeTree(in: root, session: session)

            let frames = DropTargetFramesBox()
            let window = mountSidebar(session, coordinator: coordinator, frames: frames)
            defer { window.contentView = nil; window.close() }

            // Top to bottom: collapsed Archive, Lectures, Week 1 and its file, Lectures' file, then the
            // root's file and the empty space. The gaps between rows add no entry of their own.
            let expected: [DropTargetFramesBox.DirectoryTarget] = [
                .workspace, .folder(archive), .folder(lectures), .folder(week), .folder(lectures), .workspace
            ]
            // The second pass probes the indentation left of the nested rows.
            for x in [nil, 14.0] as [CGFloat?] {
                XCTAssertEqual(try targets(downThe: frames, in: window, x: x), expected)
            }
            XCTAssertFalse(frames.sidebarRegions.allObjects.contains {
                $0.kind == .folder(archive.appendingPathComponent("Old"), inScrollView: true)
            }, "A collapsed folder's children have no area")
        }
    }

    @MainActor
    func testDropsOnRowsInsideAFolderCopyIntoItAndLeaveItsOwnFilesAlone() async throws {
        try await withAsyncWorkspace { session, coordinator, directory in
            session.selectSidebarSpace(.directory)
            let root = try XCTUnwrap(session.workspace.rootURL)
            let (_, lectures, _) = try makeTree(in: root, session: session)
            let sibling = lectures.appendingPathComponent("slides.md")
            try Data("slides".utf8).write(to: sibling)
            session.refreshFileTree()
            let source = directory.appendingPathComponent("Outside.md")
            try Data("outside".utf8).write(to: source)

            let frames = DropTargetFramesBox()
            let window = mountSidebar(session, coordinator: coordinator, frames: frames)
            defer { window.contentView = nil; window.close() }
            // The lowest area of a folder belongs to its last file row, not to the folder's own row.
            let row = try XCTUnwrap(regions(frames, of: lectures).last)
            let point = row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            let target = frames.directoryTarget(at: point, in: window)
            XCTAssertEqual(target, .folder(lectures))
            let delegate = WorkspaceWindowFileDropDelegate(session: session, dropTargetFrames: frames, surface: .sidebar)
            XCTAssertTrue(delegate.accept([NSItemProvider(object: source as NSURL)], at: .zero, directoryTarget: target))
            try await waitForFile(lectures.appendingPathComponent("Outside.md"), in: session)

            session.statusMessage = nil
            await session.receiveDirectoryDrop(sibling, into: lectures)
            XCTAssertEqual(try Data(contentsOf: sibling), Data("slides".utf8))
            XCTAssertNil(session.statusMessage)
        }
    }

    @MainActor
    func testARowInsideAPodRefusesDrops() async throws {
        try await withAsyncWorkspace { session, coordinator, directory in
            session.selectSidebarSpace(.directory)
            let books = directory.appendingPathComponent("Books")
            try FileManager.default.createDirectory(at: books, withIntermediateDirectories: false)
            try Data().write(to: books.appendingPathComponent("Book.md"))
            session.setPodFolder(books)
            let pod = try XCTUnwrap(session.pods.first)
            // Adding a Pod reveals it from a task, which must finish before this test's coordinator goes.
            let deadline = ContinuousClock.now + .seconds(3)
            while !session.selectedSidebarPaths.contains(pod.folderURL.path), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(session.selectedSidebarPaths.contains(pod.folderURL.path))
            let source = directory.appendingPathComponent("Outside.md")
            try Data().write(to: source)

            let frames = DropTargetFramesBox()
            let window = mountSidebar(session, coordinator: coordinator, frames: frames)
            defer { window.contentView = nil; window.close() }
            let rows = regions(frames, of: pod.folderURL)
            XCTAssertEqual(rows.count, 2)
            let row = try XCTUnwrap(rows.last)
            let point = row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            XCTAssertEqual(frames.directoryTarget(at: point, in: window), .folder(pod.folderURL))
            let destination = await session.receiveDirectoryDrop(source, into: pod.folderURL)
            XCTAssertNil(destination)
            XCTAssertFalse(FileManager.default.fileExists(atPath: books.appendingPathComponent("Outside.md").path))
            XCTAssertTrue(session.statusMessage?.contains("into Pods") == true)
        }
    }

    /// Archive (collapsed, with a file), Lectures (open) holding Week 1 (open) and a file each, and a root file.
    @MainActor
    private func makeTree(in root: URL, session: WorkspaceSessionController) throws -> (URL, URL, URL) {
        let archive = root.appendingPathComponent("Archive", isDirectory: true)
        let lectures = root.appendingPathComponent("Lectures", isDirectory: true)
        let week = lectures.appendingPathComponent("Week 1", isDirectory: true)
        for folder in [archive, week] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for file in [archive.appendingPathComponent("Old.md"), week.appendingPathComponent("a.md"),
                     lectures.appendingPathComponent("notes.md"), root.appendingPathComponent("readme.md")] {
            try Data().write(to: file)
        }
        session.refreshFileTree()
        // The tree's own URLs, which is what the rows hand to their drop areas.
        let lecturesNode = try XCTUnwrap(session.fileTree.first { $0.name == "Lectures" })
        let weekNode = try XCTUnwrap(lecturesNode.children.first { $0.isDirectory })
        let archiveNode = try XCTUnwrap(session.fileTree.first { $0.name == "Archive" })
        session.setFolderExpanded(true, at: lecturesNode.url)
        session.setFolderExpanded(true, at: weekNode.url)
        return (archiveNode.url, lecturesNode.url, weekNode.url)
    }

    /// A folder's drop areas, top to bottom.
    @MainActor
    private func regions(_ frames: DropTargetFramesBox, of folder: URL) -> [SidebarDropRegionView] {
        frames.sidebarRegions.allObjects
            .filter { $0.kind == .folder(folder, inScrollView: true) }
            .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
    }

    /// Every target met going down the file list a point at a time, without repeats.
    @MainActor
    private func targets(downThe frames: DropTargetFramesBox, in window: NSWindow,
                         x: CGFloat?) throws -> [DropTargetFramesBox.DirectoryTarget] {
        let viewport = try XCTUnwrap(frames.sidebarRegions.allObjects.first { $0.kind == .viewport })
        let area = viewport.convert(viewport.bounds, to: nil)
        var found: [DropTargetFramesBox.DirectoryTarget] = []
        for y in stride(from: area.maxY - 0.5, to: area.minY, by: -1) {
            let point = CGPoint(x: x.map { area.minX + $0 } ?? area.midX, y: y)
            guard let target = frames.directoryTarget(at: point, in: window) else { continue }
            if found.last != target { found.append(target) }
        }
        return found
    }

    @MainActor
    private func mountSidebar(_ session: WorkspaceSessionController, coordinator: AppCoordinator,
                              frames: DropTargetFramesBox) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 80, y: 100, width: 350, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: HStack(spacing: 0) {
            Color.clear.frame(width: 100)
            LeftSidebarView(session: session, dropTargetFrames: frames)
                .modifier(LeftSidebarFileDropTarget(session: session, frames: frames))
        }
        .coordinateSpace(name: "workspaceWindow")
        .environment(coordinator))
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 350, height: 500))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        container.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return window
    }

    @MainActor
    private func waitForFile(_ url: URL, in session: WorkspaceSessionController) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !FileManager.default.fileExists(atPath: url.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), session.statusMessage ?? "Drop did not finish")
    }

    @MainActor
    func testFinderDropCopiesFileIntoTheSelectedFolderAndLeavesTheOriginalAlone() async throws {
        try await withAsyncWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let folder = root.appendingPathComponent("Lecture Notes")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = directory.appendingPathComponent("Outside.md")
            let destination = folder.appendingPathComponent("Outside.md")
            try Data("outside".utf8).write(to: file)
            session.openFile(file, allowOutsideWorkspacePrompt: false)
            let tab = try XCTUnwrap(session.activeTab)
            session.updateMarkdownText("outside, edited", for: tab.id)

            session.receiveDroppedFile(file, into: folder)
            for _ in 0..<300 where !session.isFolderExpanded(folder) { try await Task.sleep(for: .milliseconds(10)) }

            XCTAssertEqual(try Data(contentsOf: file), Data("outside, edited".utf8))
            XCTAssertEqual(try Data(contentsOf: destination), Data("outside, edited".utf8), "the copy has what was just typed")
            XCTAssertTrue(session.fileTree.first { $0.url.path == folder.path }?.children.contains {
                $0.url.path == destination.path
            } == true)
            XCTAssertEqual(session.activeTab?.id, tab.id)
            XCTAssertEqual(session.activeTab?.filePath, file.path)
        }
    }

    @MainActor
    func testDocumentSurfaceDropCopiesIntoRootAndOpensTheCopy() async throws {
        try await withAsyncWorkspace { session, coordinator, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            for name in ["Outside.md", "Picture.png"] {
                let file = directory.appendingPathComponent(name)
                try Data("outside".utf8).write(to: file)
                session.receiveDroppedFile(file, openInTab: true)
                let destination = root.appendingPathComponent(name)
                for _ in 0..<300 where session.activeTab?.filePath != destination.path { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertEqual(session.activeTab?.filePath, destination.path)
                XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the original stays")
            }
            XCTAssertTrue(try coordinator.store.fetchExternalFilePaths(for: session.workspace.id).isEmpty)
        }
    }

    @MainActor
    func testADropNeverReplacesAFileWithTheSameName() async throws {
        try await withAsyncWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let file = directory.appendingPathComponent("Same.md"), own = root.appendingPathComponent("Same.md")
            try Data("outside".utf8).write(to: file)
            try Data("mine".utf8).write(to: own)
            session.receiveDroppedFile(file)
            for _ in 0..<300 where session.statusMessage?.hasPrefix("Could not copy") != true { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(try Data(contentsOf: own), Data("mine".utf8))
            XCTAssertEqual(try Data(contentsOf: file), Data("outside".utf8))
        }
    }

    @MainActor
    func testSidebarMoveRetargetsDirtyTabAndDoesNotOverwriteCollisions() throws {
        try withWorkspace { session, coordinator, _ in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let nested = root.appendingPathComponent("Nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            let source = root.appendingPathComponent("Note.md")
            let destination = nested.appendingPathComponent("Note.md")
            try Data("original".utf8).write(to: source)
            try Data("existing".utf8).write(to: destination)
            XCTAssertThrowsError(try coordinator.moveWorkspaceFile(source, into: nested, root: root))
            XCTAssertEqual(try Data(contentsOf: destination), Data("existing".utf8))
            try FileManager.default.removeItem(at: destination)

            session.openFile(source)
            let tab = try XCTUnwrap(session.activeTab)
            session.setTag(.todo, for: source)
            let taggedSource = try XCTUnwrap(session.activeTab?.fileURL)
            let taggedDestination = nested.appendingPathComponent("Note #todo.md")
            XCTAssertEqual(taggedSource.lastPathComponent, "Note #todo.md")
            session.updateMarkdownText("unsaved", for: tab.id)
            try coordinator.moveWorkspaceFile(taggedSource, into: nested, root: root)

            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertEqual(session.activeTab?.id, tab.id)
            XCTAssertEqual(session.activeTab?.filePath, taggedDestination.path)
            XCTAssertEqual(session.markdownTexts[tab.id], "unsaved")
            XCTAssertEqual(try coordinator.store.fetchTabs(for: session.workspace.id).first?.filePath, taggedDestination.path)
            XCTAssertEqual(try coordinator.store.fetchTags(for: session.workspace.id)[taggedDestination.path], .todo)
            session.saveActiveDocument()
            XCTAssertEqual(try Data(contentsOf: taggedDestination), Data("unsaved".utf8))
        }
    }

    @MainActor
    func testAttachmentDropCopiesIntoWorkspaceAndLinksFromNestedNote() throws {
        try withWorkspace { session, _, directory in
            let root = try XCTUnwrap(session.workspace.rootURL)
            let notes = root.appendingPathComponent("Notes")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false)
            let note = notes.appendingPathComponent("Note.md")
            try Data().write(to: note)
            let image = directory.appendingPathComponent("slide 1.png")
            let data = Data("image fixture data".utf8)
            try data.write(to: image)
            session.openFile(note)
            let tabID = try XCTUnwrap(session.activeTab?.id)

            let link = session.insertMarkdownAttachments(urls: [image], imageData: nil, into: tabID)

            XCTAssertEqual(link, "![[slide 1.png]]")
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("attachments/slide 1.png")), data)
            XCTAssertEqual(try Data(contentsOf: image), data)
        }
    }

    @MainActor
    private func withWorkspace(_ test: (WorkspaceSessionController, AppCoordinator, URL) throws -> Void) throws {
        let (session, coordinator, directory) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(session, coordinator, directory)
    }

    @MainActor
    private func withAsyncWorkspace(_ test: (WorkspaceSessionController, AppCoordinator, URL) async throws -> Void) async throws {
        let (session, coordinator, directory) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await test(session, coordinator, directory)
    }

    @MainActor
    private func makeWorkspace() throws -> (WorkspaceSessionController, AppCoordinator, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = directory.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Test", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        return (coordinator.session(for: workspace.id), coordinator, directory)
    }
}
