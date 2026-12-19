import Foundation
import PreviewCore
import XCTest

final class WorkspaceLinkingAndGraphTests: XCTestCase {
    @MainActor
    func testIndexAndSearchExcludeEscapingSymlinksButAllowExplicitFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Workspace")
        let outside = dir.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let note = root.appendingPathComponent("Note.md")
        let external = outside.appendingPathComponent("Secret.md")
        try Data("Inside".utf8).write(to: note)
        try Data("Outside".utf8).write(to: external)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Escape.md"), withDestinationURL: external)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: outside)
        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: dir)
        defer { index.stop() }
        index.rebuildSynchronously()
        XCTAssertEqual(index.entriesByPath.values.map(\.fileName), ["Note.md"])
        if case .resolved = index.resolveLink(rawTarget: "Secret", isWikilink: true, from: note) {
            XCTFail("A symlink outside the root must not create a workspace target")
        }
        let service = FileSystemService()
        XCTAssertEqual(service.searchWorkspaceFiles(query: "", in: root).map(\.fileName), ["Note.md"])
        XCTAssertEqual(service.searchWorkspaceFiles(query: "Secret", in: root, additionalURLs: [external]).map(\.url), [external])
    }

    func testWorkspaceScopeGateEnforcesRootAndResolvesSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = dir.appendingPathComponent("Workspace", isDirectory: true)
        let outside = dir.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        let insideNote = root.appendingPathComponent("Note.md")
        let outsideNote = outside.appendingPathComponent("External.md")
        let escapeSymlink = root.appendingPathComponent("Escape.md")
        let validSymlink = root.appendingPathComponent("Alias.md")
        try Data("# Inside".utf8).write(to: insideNote)
        try Data("# Outside".utf8).write(to: outsideNote)
        try FileManager.default.createSymbolicLink(at: escapeSymlink, withDestinationURL: outsideNote)
        try FileManager.default.createSymbolicLink(at: validSymlink, withDestinationURL: insideNote)

        XCTAssertTrue(WorkspaceScopeGate.isInsideWorkspace(fileURL: insideNote, workspaceRootURL: root))
        XCTAssertTrue(WorkspaceScopeGate.isInsideWorkspace(fileURL: validSymlink, workspaceRootURL: root))
        XCTAssertFalse(WorkspaceScopeGate.isInsideWorkspace(fileURL: outsideNote, workspaceRootURL: root))
        XCTAssertFalse(WorkspaceScopeGate.isInsideWorkspace(fileURL: escapeSymlink, workspaceRootURL: root))
        XCTAssertFalse(WorkspaceScopeGate.isInsideWorkspace(fileURL: insideNote, workspaceRootURL: nil))
    }

    func testAttachmentHelpersSanitizeCollideAndDeduplicate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fs = FileSystemService()
        XCTAssertEqual(fs.sanitizeAttachmentStem("a:b/c"), "a-b-c")
        XCTAssertEqual(fs.sanitizeAttachmentStem("   "), "Image")

        let data1 = Data("image-one".utf8)
        let data2 = Data("image-two".utf8)
        let data3 = Data("image-three".utf8)

        let first = try fs.writeAttachmentAtomically(data: data1, preferredStem: "Screen:Shot/1", extension: "png", to: dir)
        XCTAssertEqual(first.lastPathComponent, "Screen-Shot-1.png")

        // Identical SHA-256 content reuses the existing file instead of creating a duplicate.
        let reused = try fs.writeAttachmentAtomically(data: data1, preferredStem: "Screen:Shot/1", extension: "png", to: dir)
        XCTAssertEqual(reused.lastPathComponent, "Screen-Shot-1.png")

        // Different content collides with ` 1` and ` 2` case-insensitively.
        let second = try fs.writeAttachmentAtomically(data: data2, preferredStem: "screen-shot-1", extension: "png", to: dir)
        XCTAssertEqual(second.lastPathComponent, "screen-shot-1 1.png")

        let third = try fs.writeAttachmentAtomically(data: data3, preferredStem: "Screen-Shot-1", extension: "png", to: dir)
        XCTAssertEqual(third.lastPathComponent, "Screen-Shot-1 2.png")

        let note = dir.deletingLastPathComponent().appendingPathComponent("Notes/Sub/Note.md")
        XCTAssertEqual(fs.formatAttachmentLink(to: second, from: note, format: .wikilink), "![[screen-shot-1 1.png]]")
        XCTAssertEqual(
            fs.formatAttachmentLink(to: second, from: note, format: .markdown),
            "![screen-shot-1 1](<../../\(dir.lastPathComponent)/screen-shot-1 1.png>)"
        )
    }

    func testWorkspaceLinkParserIgnoresCodeAndParsesImagesLinksHeadings() {
        let md = """
        # Intro Heading

        See [[Target Note#Deep Section|Alias Text]] and [Rel](sub/other.md#tip).
        Image 1: ![[chart.png|320]]
        Image 2: ![Caption|240](<assets/my image.png>)
        Remote: ![Alt](https://example.com/pic.png)

        ```markdown
        [[CodeBlockLink]]
        ![[CodeImage.png]]
        ```

        Inline code `[[InlineCodeLink]]` and indented:

            [[IndentedLink]]
        """

        let parsed = WorkspaceLinkParser.parse(markdown: md)
        XCTAssertEqual(parsed.headings.map(\.slug), ["intro-heading"])
        XCTAssertEqual(parsed.links.map(\.rawTarget), ["Target Note#Deep Section", "sub/other.md#tip"])
        XCTAssertEqual(parsed.images.map(\.destination), ["chart.png", "assets/my image.png", "https://example.com/pic.png"])
        XCTAssertEqual(parsed.images[0].requestedWidthPt, 320)
        XCTAssertEqual(parsed.images[1].requestedWidthPt, 240)
        XCTAssertTrue(parsed.images[2].isRemote)
    }

    @MainActor
    func testWorkspaceLinkIndexResolutionBacklinksAndIncrementalUpdates() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let root = dir.appendingPathComponent("Vault", isDirectory: true)
        let sub = root.appendingPathComponent("Projects", isDirectory: true)
        let archive = root.appendingPathComponent("Archive/Deep", isDirectory: true)
        let cacheDir = dir.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)

        let alpha = root.appendingPathComponent("Alpha.md")
        let subBeta = sub.appendingPathComponent("Beta.md")
        let sameFolderShared = sub.appendingPathComponent("Shared.md")
        let deepShared = archive.appendingPathComponent("Shared.md")
        let photo = root.appendingPathComponent("attachments/Cafe\u{0301}.png") // NFD
        try FileManager.default.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)

        try Data("# Alpha\nLinks to [[Beta]] and [[Shared]] and ![[Caf\u{00E9}.png]]\n".utf8).write(to: alpha) // NFC
        try Data("# Beta\n## Target Section\nLink back to [[Alpha]] and [[Shared]].\n".utf8).write(to: subBeta)
        try Data("# Sub Shared".utf8).write(to: sameFolderShared)
        try Data("# Deep Shared".utf8).write(to: deepShared)
        try Data("png".utf8).write(to: photo)

        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: cacheDir)
        index.rebuildSynchronously()

        // Unique basename resolution
        if case .resolved(let url, _, let isAmbiguous, _) = index.resolveLink(rawTarget: "Beta", isWikilink: true, from: alpha) {
            XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(url), WorkspaceScopeGate.resolveCanonicalURL(subBeta))
            XCTAssertFalse(isAmbiguous)
        } else {
            XCTFail("Expected unique match for Beta")
        }

        // Step 1 exact relative match in same folder (`subBeta` -> `Projects/Shared.md`) wins cleanly
        if case .resolved(let chosen, _, let isAmbiguous, _) = index.resolveLink(rawTarget: "Shared", isWikilink: true, from: subBeta) {
            XCTAssertFalse(isAmbiguous)
            XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(chosen), WorkspaceScopeGate.resolveCanonicalURL(sameFolderShared))
        } else {
            XCTFail("Expected exact same-folder match for Shared from Projects/Beta.md")
        }

        // From root (`Alpha.md`), `Shared` matches multiple subfolders ambiguously with shortest-path deterministic ordering
        if case .resolved(let chosen, _, let isAmbiguous, let candidates) = index.resolveLink(rawTarget: "Shared", isWikilink: true, from: alpha) {
            XCTAssertTrue(isAmbiguous)
            XCTAssertEqual(candidates.count, 2)
            XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(chosen), WorkspaceScopeGate.resolveCanonicalURL(sameFolderShared))
        } else {
            XCTFail("Expected ambiguous resolution with deterministic first choice from root")
        }

        // Heading match
        XCTAssertEqual(index.headingMatch(anchor: "target-section", in: subBeta)?.title, "Target Section")

        // Backlinks for Alpha
        let alphaBacklinks = index.backlinks(for: alpha)
        XCTAssertEqual(alphaBacklinks.map(\.sourceTitle), ["Beta"])

        // Image NFD/NFC normalization match
        XCTAssertNotNil(index.resolveImageURL(destination: "Caf\u{00E9}.png", isWikilink: true, from: alpha))

        // Incremental rename & remove
        let renamedAlpha = root.appendingPathComponent("Alpha Renamed.md")
        try FileManager.default.moveItem(at: alpha, to: renamedAlpha)
        index.renameFile(from: alpha, to: renamedAlpha)
        if case .resolved(let url, _, _, _) = index.resolveLink(rawTarget: "Alpha Renamed", isWikilink: true, from: subBeta) {
            XCTAssertEqual(WorkspaceScopeGate.resolveCanonicalURL(url), WorkspaceScopeGate.resolveCanonicalURL(renamedAlpha))
        } else {
            XCTFail("Expected renamed note to be indexed")
        }

        let olderResolver = index.resolverSnapshot()
        index.removeFile(at: subBeta)
        if case .resolved(let url, _, _, _) = olderResolver.resolveLink(rawTarget: "Beta", isWikilink: true, from: renamedAlpha) {
            XCTAssertEqual(url.path, WorkspaceScopeGate.resolveCanonicalURL(subBeta).path)
        } else {
            XCTFail("An existing snapshot must retain its lookup entries")
        }
        if case .unresolved = index.resolveLink(rawTarget: "Beta", isWikilink: true, from: renamedAlpha) {
        } else {
            XCTFail("Expected removed file to become unresolved")
        }
    }

    @MainActor
    func testGraphLayoutEngineFilteringLocalModeAndSettlesQuickly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("GraphVault", isDirectory: true)
        let cacheDir = dir.appendingPathComponent("Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let a = root.appendingPathComponent("A.md")
        let b = root.appendingPathComponent("B.md")
        let c = root.appendingPathComponent("C.md")
        let orphan = root.appendingPathComponent("Orphan.md")
        try Data("[[B]] [[GhostNote]]".utf8).write(to: a)
        try Data("[[C]]".utf8).write(to: b)
        try Data("# C".utf8).write(to: c)
        try Data("# Lonely".utf8).write(to: orphan)

        let index = WorkspaceLinkIndex(workspaceID: UUID(), rootURL: root, cacheDirectoryURL: cacheDir)
        index.rebuildSynchronously()

        var filters = GraphFilterOptions()
        filters.showOrphans = false
        filters.showUnresolved = true
        let snapshotNoOrphans = GraphLayoutEngine.buildSnapshot(index: index, filters: filters, localCenterURL: a, savedPositions: [:])
        XCTAssertFalse(snapshotNoOrphans.nodes.contains { $0.label == "Orphan" })
        XCTAssertTrue(snapshotNoOrphans.nodes.contains { $0.label == "GhostNote" && $0.isUnresolved })

        filters.isLocalMode = true
        filters.localDepth = 1
        filters.showUnresolved = false
        let localDepth1 = GraphLayoutEngine.buildSnapshot(index: index, filters: filters, localCenterURL: a, savedPositions: [:])
        let labels = Set(localDepth1.nodes.map(\.label))
        XCTAssertEqual(labels, ["A", "B"])

        let settled = GraphLayoutEngine.simulate(nodes: snapshotNoOrphans.nodes, edges: snapshotNoOrphans.edges, maxIterations: 220)
        XCTAssertTrue(settled.isSettled)
    }

    @MainActor
    func testDetectCacheClearedAndReindexDropsDeletedFilesAndRecreatesCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Vault", isDirectory: true)
        let cacheDir = dir.appendingPathComponent("LinkIndex", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let keepNote = root.appendingPathComponent("Keep.md")
        let staleNote = root.appendingPathComponent("Stale.md")
        try Data("# Keep\n[[Stale]]".utf8).write(to: keepNote)
        try Data("# Stale".utf8).write(to: staleNote)

        let workspaceID = UUID()
        let cacheFile = cacheDir.appendingPathComponent("\(workspaceID.uuidString).json")
        let index = WorkspaceLinkIndex(workspaceID: workspaceID, rootURL: root, cacheDirectoryURL: cacheDir)
        index.rebuildSynchronously()
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertEqual(index.entriesByPath.count, 2)

        let restoredIndex = WorkspaceLinkIndex(workspaceID: workspaceID, rootURL: root, cacheDirectoryURL: cacheDir)
        XCTAssertTrue(restoredIndex.entriesByPath.isEmpty)
        restoredIndex.scheduleRebuild()
        for _ in 0..<100 {
            if !restoredIndex.isIndexing { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(restoredIndex.isIndexing)
        XCTAssertEqual(restoredIndex.entriesByPath.count, 2)
        restoredIndex.stop()

        // Delete the stale note on disk AND simulate user clearing the cache directory
        try FileManager.default.removeItem(at: staleNote)
        try FileManager.default.removeItem(at: cacheFile)

        let clearedRebuild = index.detectCacheClearedAndReindexIfNeeded()
        XCTAssertTrue(clearedRebuild)
        XCTAssertTrue(index.didClearCacheRebuild)
        XCTAssertTrue(index.entriesByPath.isEmpty)

        // Wait for async rebuild to finish
        for _ in 0..<50 {
            if !index.isIndexing && FileManager.default.fileExists(atPath: cacheFile.path) {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        XCTAssertFalse(index.didClearCacheRebuild)
        XCTAssertEqual(index.indexedFileCount, 1)
        XCTAssertEqual(index.totalFileCount, 1)
        XCTAssertEqual(index.indexingProgress, 1.0, accuracy: 0.001)
        XCTAssertEqual(index.entriesByPath.count, 1)
        XCTAssertNotNil(index.entriesByPath[WorkspaceScopeGate.resolveCanonicalURL(keepNote).path])
        XCTAssertNil(index.entriesByPath[WorkspaceScopeGate.resolveCanonicalURL(staleNote).path])

        let incrementalRebuild = index.detectCacheClearedAndReindexIfNeeded()
        XCTAssertFalse(incrementalRebuild)
        index.stop()
    }
}

extension WorkspaceLinkingAndGraphTests {
    @MainActor
    func testUnchangedScanPreservesRevisionAndCacheButDetectsNewFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = dir.appendingPathComponent("Root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let note = root.appendingPathComponent("Lecture.md")
        try Data("# Class".utf8).write(to: note)
        let index = WorkspaceLinkIndex(workspaceID: id, rootURL: root, cacheDirectoryURL: dir)
        defer { index.stop() }
        index.rebuildSynchronously()
        let revision = index.indexRevision
        let cache = dir.appendingPathComponent(id.uuidString + ".json")
        let date = Date(timeIntervalSince1970: 123456)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: cache.path)
        index.updateFile(at: note, overrideMarkdownText: "# Class")
        index.rebuildSynchronously()
        XCTAssertEqual(index.indexRevision, revision)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date, date)
        try Data().write(to: root.appendingPathComponent("New.md"))
        index.rebuildSynchronously()
        XCTAssertEqual(index.indexRevision, revision + 1)
        XCTAssertEqual(index.entriesByPath.count, 2)
        XCTAssertNotEqual(try FileManager.default.attributesOfItem(atPath: cache.path)[.modificationDate] as? Date, date)

        // Cached names must not bypass the scope gate when a file becomes a symlink.
        let external = dir.appendingPathComponent("Outside.md")
        try FileManager.default.moveItem(at: note, to: external)
        try FileManager.default.createSymbolicLink(at: note, withDestinationURL: external)
        index.rebuildSynchronously()
        XCTAssertEqual(index.entriesByPath.values.map(\.fileName), ["New.md"])
    }
}
