import AppKit
import Foundation
import PreviewCore
import PreviewPDF
import PDFKit
@testable import PreviewApp
import XCTest

final class DocumentPersistenceTests: XCTestCase {
    func testHomebrewUpdateCheckerRecognizesOutdatedCask() throws {
        let outdated = Data(#"{"formulae":[],"casks":[{"name":"previewplusplus","installed_versions":["1.2.0"],"current_version":"1.3.1","pinned":false}]}"#.utf8)
        let current = Data(#"{"formulae":[],"casks":[]}"#.utf8)

        XCTAssertTrue(try HomebrewUpdateService.hasOutdatedCask(in: outdated))
        XCTAssertFalse(try HomebrewUpdateService.hasOutdatedCask(in: current))
    }

    func testHomebrewUpdateCheckerRejectsMalformedResponse() {
        XCTAssertThrowsError(try HomebrewUpdateService.hasOutdatedCask(in: Data(#"{"formulae":[]}"#.utf8)))
    }

    /// Stands in for `brew`. The real one refreshes our tap first and says so, and ends with 1 when there is an update.
    private func findUpdate(list: String = "echo 'previewplusplus 1.4.0,3'", outdated: String) throws -> Bool {
        let brew = FileManager.default.temporaryDirectory.appendingPathComponent("brew-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: brew) }
        let script = "#!/bin/sh\nif [ \"$1\" = list ]; then\n\(list)\nelse\n\(outdated)\nfi\n"
        try Data(script.utf8).write(to: brew)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        return try HomebrewUpdateService.findUpdate(with: brew)
    }

    func testHomebrewUpdateIsFoundTheWayHomebrewReportsIt() throws {
        let messages = "echo '==> Auto-updating Homebrew...' >&2; echo 'You have 1 outdated cask installed.' >&2;"
        let update = #"echo '{"formulae":[],"casks":[{"name":"previewplusplus","installed_versions":["1.4.0,3"],"current_version":"2.0.0,2"}]}'"#
        let none = #"echo '{"formulae":[],"casks":[]}'"#
        XCTAssertTrue(try findUpdate(outdated: "\(update); exit 1"))
        XCTAssertTrue(try findUpdate(outdated: "\(messages) \(update); exit 1"))
        XCTAssertTrue(try findUpdate(outdated: "\(messages) \(update)"))
        XCTAssertFalse(try findUpdate(outdated: "\(messages) \(none)"))
        XCTAssertFalse(try findUpdate(list: "echo 'Error: Cask previewplusplus is not installed.' >&2; exit 1", outdated: "exit 1"))
    }

    func testFailedHomebrewCheckIsNotTakenForAnAnswer() {
        XCTAssertThrowsError(try findUpdate(outdated: "echo 'Error: no network' >&2; exit 1"))
        XCTAssertThrowsError(try findUpdate(outdated: #"echo '{"formulae":[],"casks":[]}'; exit 1"#))
        XCTAssertThrowsError(try findUpdate(list: "echo 'Error: broken' >&2; exit 1", outdated: "exit 0"))
    }

    @MainActor
    func testColdStartupKeepsCountdownAndRestoresOnlyItsSelectedWorkspace() throws {
        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let noteURL = folder.appendingPathComponent("Restored.md")
        try Data("# Restored\n".utf8).write(to: noteURL)
        let tab = TabState(workspaceID: workspace.id, filePath: noteURL.path, kind: .markdown)
        try store.saveTabs(
            [tab],
            for: workspace.id,
            uiState: WorkspaceUIState(workspaceID: workspace.id, activeTabID: tab.id)
        )
        try store.saveOpenWorkspaceWindowIDs([workspace.id])

        let startupID = coordinator.startupDefaultWindowID()
        let startupSession = coordinator.session(for: startupID)
        XCTAssertNotEqual(startupSession.workspace.id, workspace.id)
        XCTAssertTrue(startupSession.tabs.isEmpty)
        XCTAssertTrue(startupSession.markdownTexts.isEmpty)
        XCTAssertTrue(startupSession.isWorkspaceAutoOpenActive)

        for _ in 0..<5 {
            startupSession.stepWorkspaceAutoOpenCountdownTick()
        }
        XCTAssertFalse(startupSession.isWorkspaceAutoOpenActive)
        XCTAssertEqual(startupSession.workspace.id, workspace.id)
        XCTAssertEqual(startupSession.tabs.map(\.id), [tab.id])
        XCTAssertEqual(startupSession.markdownTexts[tab.id], "# Restored\n")
    }

    @MainActor
    func testChoosingWorkspaceRestoresSplitOrderAndLeavesUnrelatedSettingsAlone() throws {
        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = coordinator.session(for: coordinator.createStartupWindowID())
        let group = coordinator.createGroup(name: "Read later", workspaceID: workspace.id, color: .sage)
        session.chooseStartupGroup(group)
        XCTAssertEqual(try store.fetchSettings().lastActiveGroupID, group.id)

        // Simulate another settings writer while this window is still open.
        var settings = try store.fetchSettings()
        settings.defaultShowRightInspector.toggle()
        try store.saveSettings(settings)
        let split = UUID()
        let tabs = (0..<4).map { i in
            TabState(workspaceID: workspace.id, filePath: "/Notes/Slide-\(i).png", kind: .image,
                     orderIndex: i, splitGroupID: i < 2 ? split : (i == 2 ? UUID() : nil))
        }
        let state = WorkspaceUIState(workspaceID: workspace.id, activeTabID: tabs[1].id)
        try store.saveTabs(tabs, for: workspace.id, uiState: state)
        session.recentTabIDs = [UUID(), tabs[3].id, tabs[0].id]
        session.switchWorkspace(to: workspace)

        XCTAssertEqual(session.activeTab?.id, tabs[1].id)
        XCTAssertEqual(session.tabs.compactMap(\.splitGroupID), [split, split])
        XCTAssertEqual(session.recentTabIDs, [tabs[1].id, tabs[3].id, tabs[0].id, tabs[2].id])
        let persisted = try store.fetchSettings()
        XCTAssertEqual(persisted.lastActiveWorkspaceID, workspace.id)
        XCTAssertNil(persisted.lastActiveGroupID)
        XCTAssertEqual(persisted.defaultShowRightInspector, settings.defaultShowRightInspector)
    }

    func testTitleBarDragSpaceExcludesTabsControlsAndTabGaps() {
        let regions: [TitleBarHitRegion] = [
            .init(kind: .bar, frame: CGRect(x: 0, y: 0, width: 400, height: 42)),
            .init(kind: .control, frame: CGRect(x: 80, y: 8, width: 50, height: 24)),
            .init(kind: .tabViewport, frame: CGRect(x: 136, y: 0, width: 220, height: 42)),
            .init(kind: .tabItem, frame: CGRect(x: 136, y: 8, width: 88, height: 34)),
            .init(kind: .tabItem, frame: CGRect(x: 227, y: 8, width: 110, height: 34))
        ]
        XCTAssertFalse(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 175, y: 20), regions: regions))
        XCTAssertFalse(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 100, y: 20), regions: regions))
        XCTAssertFalse(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 175, y: 46), regions: regions))
        XCTAssertTrue(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 175, y: 4), regions: regions))
        XCTAssertFalse(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 225, y: 20), regions: regions))
        XCTAssertTrue(TitleBarHitRegion.isEmptySpace(at: CGPoint(x: 345, y: 20), regions: regions))
    }

    @MainActor
    func testCreatingWorkspaceFolderRefreshesAlphabeticalOrder() throws {
        try withSession { session, folder in
            session.workspace.rootPath = folder.path
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Zebra"), withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Alpha"), withIntermediateDirectories: false)
            try Data("# Note".utf8).write(to: folder.appendingPathComponent("Note.md"))
            session.setTagFilter(.todo)

            let created = try session.createWorkspaceFolder(named: "  Middle  ")
            XCTAssertEqual(created.lastPathComponent, "Middle")
            XCTAssertNil(session.uiState.activeTagFilter)
            XCTAssertEqual(session.fileTree.map(\.name), ["Alpha", "Middle", "Zebra", "Note.md"])
            XCTAssertThrowsError(try session.createWorkspaceFolder(named: "Middle"))
            XCTAssertThrowsError(try session.createWorkspaceFolder(named: "../Outside"))
        }
    }

    @MainActor
    func testFailedSaveAndCloseRetainsBothFormats() throws {
        for kind in [DocumentKind.markdown, .pdf] {
            try withSession { session, folder in
                let url = folder.appendingPathComponent(kind == .markdown ? "test.md" : "test.pdf")
                if kind == .markdown {
                    try Data("original".utf8).write(to: url)
                } else {
                    try makePDF(at: url, with: session.coordinator.pdfEngine)
                }
                session.openFile(url)
                let tab = try XCTUnwrap(session.activeTab)
                if kind == .markdown {
                    session.updateMarkdownText("unsaved", for: tab.id)
                } else {
                    session.addStickyNote(text: "unsaved", at: CGPoint(x: 70, y: 120), onPageAt: 0)
                }
                try FileManager.default.removeItem(at: url)

                session.requestCloseTab(tab.id)

                XCTAssertEqual(session.activeTab?.id, tab.id)
                XCTAssertTrue(session.hasDirtyDocuments)
                XCTAssertTrue(session.documentConflicts.contains(tab.id), session.statusMessage ?? "missing status")
                XCTAssertNotNil(session.documentSaveErrors[tab.id])
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @MainActor
    func testMarkdownRejectsExternalOverwriteAndKeepsExactBytesAfterReopen() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("note ä.md")
            try Data("original\r\n".utf8).write(to: url)
            session.openFile(url)
            let first = try XCTUnwrap(session.activeTab)
            let edited = "edited 📝\r\n"
            session.updateMarkdownText(edited, for: first.id)
            session.saveActiveDocument()
            XCTAssertFalse(session.hasDirtyDocuments, session.statusMessage ?? "missing status")
            XCTAssertEqual(try Data(contentsOf: url), Data(edited.utf8))
            session.closeTab(first.id)
            session.openFile(url)
            let reopened = try XCTUnwrap(session.activeTab)
            XCTAssertEqual(session.markdownTexts[reopened.id], edited)

            let external = Data("external editor".utf8)
            try external.write(to: url, options: .atomic)
            session.updateMarkdownText("second edit", for: reopened.id)
            session.saveActiveDocument()
            XCTAssertEqual(try Data(contentsOf: url), external)
            XCTAssertEqual(session.markdownTexts[reopened.id], "second edit")
            XCTAssertTrue(session.hasDirtyDocuments)
            XCTAssertTrue(session.documentConflicts.contains(reopened.id))
        }
    }

    @MainActor
    func testConcurrentPDFSessionsCannotOverwriteSavedAnnotations() throws {
        try withSession { first, folder in
            let url = folder.appendingPathComponent("shared.pdf")
            try makePDF(at: url, with: first.coordinator.pdfEngine)
            let second = WorkspaceSessionController(workspace: first.workspace, coordinator: first.coordinator, isTemporaryWindow: true)
            first.openFile(url)
            second.openFile(url)
            second.addStickyNote(text: "other window", at: CGPoint(x: 85, y: 130), onPageAt: 0)
            second.saveActiveDocument()
            XCTAssertFalse(second.hasDirtyDocuments, second.statusMessage ?? "missing status")
            let saved = try Data(contentsOf: url)

            let tab = try XCTUnwrap(first.activeTab)
            first.addStickyNote(text: "first window", at: CGPoint(x: 120, y: 130), onPageAt: 0)
            first.saveActiveDocument()
            XCTAssertTrue(first.hasDirtyDocuments)
            XCTAssertTrue(first.documentConflicts.contains(tab.id))
            XCTAssertEqual(try Data(contentsOf: url), saved)
            let reopened = try first.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(reopened.page(at: 0)?.annotations.filter { $0.type == "Text" }.compactMap(\.contents), ["other window"])
        }
    }

    @MainActor
    func testIdenticalContentDoesNotFalseConflictAndForceSaveOverwritesExternalChanges() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("note.md")
            try Data("hello".utf8).write(to: url)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)

            // Rewrite identical bytes (new inode/mtime) -> should NOT trigger conflict
            try Data("hello".utf8).write(to: url, options: .atomic)
            session.checkForExternalDocumentChange(tab.id)
            XCTAssertFalse(session.documentConflicts.contains(tab.id))

            // Real disk edit while clean -> automatically reloads disk content
            try Data("updated externally".utf8).write(to: url, options: .atomic)
            session.checkForExternalDocumentChange(tab.id)
            XCTAssertFalse(session.documentConflicts.contains(tab.id))
            XCTAssertEqual(session.markdownTexts[tab.id], "updated externally")

            // Real disk edit while dirty -> conflict detected, forceSaveDocument overwrites disk cleanly
            session.updateMarkdownText("local force edit", for: tab.id)
            try Data("competing disk edit".utf8).write(to: url, options: .atomic)
            session.saveActiveDocument()
            XCTAssertTrue(session.documentConflicts.contains(tab.id))

            XCTAssertTrue(session.forceSaveDocument(tab.id))
            XCTAssertFalse(session.documentConflicts.contains(tab.id))
            XCTAssertFalse(session.hasDirtyDocuments)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "local force edit")
        }
    }

    @MainActor
    func testUnreadableFilesCannotBecomeEditableEmptyBuffers() throws {
        try withSession { session, folder in
            let fixtures: [(String, [UInt8])] = [
                ("binary.md", [0x00, 0x41]), ("latin1.md", [0x63, 0x61, 0x66, 0xe9]),
                ("invalid.pdf", Array("plain text".utf8)), ("damaged.pdf", Array("%PDF-1.7\n".utf8))
            ]
            for (name, bytes) in fixtures {
                let url = folder.appendingPathComponent(name)
                try Data(bytes).write(to: url)
                session.openFile(url)
                let tab = try XCTUnwrap(session.activeTab)
                XCTAssertNotNil(session.documentLoadErrors[tab.id])
                XCTAssertNil(session.markdownTexts[tab.id])
                XCTAssertNil(session.pdfDocuments[tab.id])
                session.updateMarkdownText("unsafe replacement", for: tab.id)
                session.saveActiveDocument()
                XCTAssertFalse(session.hasDirtyDocuments, session.statusMessage ?? "missing status")
                XCTAssertEqual(try Data(contentsOf: url), Data(bytes))
            }
        }
    }

    @MainActor
    func testReadOnlySourceRetainsBufferAndOriginalFile() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("read-only.md")
            let protected = Data("original".utf8)
            try protected.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            session.updateMarkdownText("unsaved", for: tab.id)
            session.saveActiveDocument()

            XCTAssertEqual(try Data(contentsOf: url), protected)
            XCTAssertEqual(session.markdownTexts[tab.id], "unsaved")
            XCTAssertTrue(session.hasDirtyDocuments)
            XCTAssertNotNil(session.documentSaveErrors[tab.id])
        }
    }

    @MainActor
    func testMarkdownAutosavesAfterEditsSettle() async throws {
        try await withAsyncSession { session, folder in
            let url = folder.appendingPathComponent("Debounce.md")
            try Data("original".utf8).write(to: url)
            session.openFile(url)
            let tabID = try XCTUnwrap(session.activeTab?.id)
            session.updateMarkdownText("first", for: tabID)
            try await Task.sleep(for: .milliseconds(200))
            session.updateMarkdownText("second", for: tabID)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original")
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(3)
            while session.hasDirtyDocuments && clock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "second")
            XCTAssertFalse(session.hasDirtyDocuments)
        }
    }

    @MainActor
    private func withAsyncSession(_ run: (WorkspaceSessionController, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        try await run(session, folder)
    }

    @MainActor
    func testUntitledMarkdownStartsEmptyAndSavesOnClose() throws {
        try withSession { session, folder in
            session.pendingNewDocumentDirectory = folder
            session.createUntitledMarkdownNote()
            let tab = try XCTUnwrap(session.activeTab)
            XCTAssertEqual(tab.title, "Untitled.md")
            XCTAssertEqual(try Data(contentsOf: tab.fileURL), Data())
            session.updateMarkdownText("draft", for: tab.id)
            session.requestCloseTab(tab.id)
            XCTAssertFalse(session.tabs.contains { $0.id == tab.id })
            XCTAssertEqual(try String(contentsOf: tab.fileURL, encoding: .utf8), "draft")
        }
    }

    @MainActor
    func testFinishingAnEmptyPDFTextBoxRemovesIt() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("TextBoxes.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            let page = try XCTUnwrap(session.pdfDocuments[tab.id]?.page(at: 0))

            session.startFreeTextBox(at: CGPoint(x: 70, y: 120), onPageAt: 0)
            XCTAssertEqual(session.activeFreeTextSession?.draft.text, "")
            session.updateActiveFreeText(text: "  \n")
            session.saveActiveDocument()
            XCTAssertNil(session.activeFreeTextSession)
            let saved = try session.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(saved.page(at: 0)?.annotations.isEmpty, true)
            session.finishFreeTextEditing()
            XCTAssertTrue(page.annotations.isEmpty)
        }
    }

    @MainActor
    func testDismissingFreeTextCommitsEditsAndClearsSelection() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("DeselectTextBox.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tabID = try XCTUnwrap(session.activeTab?.id)
            let page = try XCTUnwrap(session.pdfDocuments[tabID]?.page(at: 0))

            session.armPDFInteractionMode(.freeText)
            session.startFreeTextBox(at: CGPoint(x: 70, y: 120), onPageAt: 0)
            session.updateActiveFreeText(text: "New box")
            session.dismissTextBoxSelection()
            let annotation = try XCTUnwrap(page.annotations.first)
            XCTAssertEqual(annotation.contents, "New box")
            XCTAssertNil(session.textBoxController.selection)

            session.editExistingFreeText(annotation, onPageAt: 0)
            XCTAssertEqual(session.selectedTextBoxes(in: tabID).count, 1)
            session.updateActiveFreeText(text: "Updated box")
            session.dismissTextBoxSelection()
            XCTAssertEqual(annotation.contents, "Updated box")
            XCTAssertNil(session.activeFreeTextSession)
            XCTAssertNil(session.inspectorTextBoxStyle)
            XCTAssertTrue(session.selectedTextBoxes(in: tabID).isEmpty)
            XCTAssertEqual(session.textBoxController.phase, .armed)
            XCTAssertEqual(session.pdfInteractionMode, .freeText)
        }
    }

    @MainActor
    func testFreeTextEditAndResizeCommitTogetherAndUndo() throws {
        _ = NSApplication.shared
        try withSession { session, folder in
            let url = folder.appendingPathComponent("TextBoxUndo.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tabID = try XCTUnwrap(session.activeTab?.id)
            let page = try XCTUnwrap(session.pdfDocuments[tabID]?.page(at: 0))

            session.startFreeTextBox(at: CGPoint(x: 70, y: 200), onPageAt: 0)
            var style = TextBoxStyle()
            style.fill = .purple
            style.borderWidth = 1
            session.updateActiveFreeText(style: style)
            session.updateActiveFreeText(text: "Initial")
            XCTAssertTrue(page.annotations.isEmpty)
            XCTAssertFalse(session.isDocumentDirty(tabID))
            session.finishFreeTextEditing()
            let annotation = try XCTUnwrap(page.annotations.first { $0.type == "FreeText" })
            let originalBounds = annotation.bounds

            session.editExistingFreeText(annotation, onPageAt: 0)
            session.updateActiveFreeText(text: "Edited")
            let resizedBounds = originalBounds.insetBy(dx: -10, dy: -10)
            session.resizeActiveFreeText(to: resizedBounds)
            XCTAssertEqual(annotation.contents, "Initial")
            XCTAssertEqual(annotation.bounds, originalBounds)
            session.finishFreeTextEditing()
            XCTAssertEqual(annotation.contents, "Edited")
            XCTAssertEqual(annotation.bounds, resizedBounds)
            XCTAssertEqual(annotation.interiorColor, style.fill)

            session.undoActiveDocument()
            XCTAssertEqual(annotation.contents, "Initial")
            XCTAssertEqual(annotation.bounds, originalBounds)
            session.redoActiveDocument()
            XCTAssertEqual(annotation.contents, "Edited")
            XCTAssertEqual(annotation.bounds, resizedBounds)

            session.changePDFTextBox(annotation, bounds: nil, on: page, displayBox: .cropBox, tabID: tabID)
            XCTAssertFalse(page.annotations.contains { $0 === annotation })
            session.undoActiveDocument()
            XCTAssertTrue(page.annotations.contains { $0 === annotation })
            XCTAssertEqual(annotation.interiorColor, style.fill)
        }
    }

    @MainActor
    func testClosingTabKeepsTextStillBeingTyped() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("TextBoxDraft.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            session.startFreeTextBox(at: CGPoint(x: 60, y: 120), onPageAt: 0)
            session.updateActiveFreeText(text: "Draft")
            session.closeTab(tab.id)
            XCTAssertNil(session.activeFreeTextSession)
            let document = try session.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(document.page(at: 0)?.annotations.map(\.contents), ["Draft"])
        }
    }

    @MainActor
    func testFreeTextEditingFinishesOnNavigationToolSwitchAndSave() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("TextBoxLifecycle.pdf")
            let document = PDFDocument()
            try session.coordinator.pdfEngine.addPage(style: .blank, in: document)
            try session.coordinator.pdfEngine.addPage(style: .blank, in: document)
            try session.coordinator.pdfEngine.save(document, to: url)
            session.openFile(url)
            let tabID = try XCTUnwrap(session.activeTab?.id)

            session.startFreeTextBox(at: CGPoint(x: 70, y: 200), onPageAt: 0)
            session.updateActiveFreeText(text: "Navigation commit")
            session.updateTabPDFPosition(tabID: tabID, pageIndex: 1, zoomScale: 1)
            XCTAssertNil(session.activeFreeTextSession)
            XCTAssertEqual(session.pdfDocuments[tabID]?.page(at: 0)?.annotations.first?.contents, "Navigation commit")

            session.startFreeTextBox(at: CGPoint(x: 70, y: 200), onPageAt: 1)
            session.updateActiveFreeText(text: "Tool-switch commit")
            session.armPDFInteractionMode(.ink)
            XCTAssertNil(session.activeFreeTextSession)
            XCTAssertEqual(session.pdfInteractionMode, .ink)

            session.armPDFInteractionMode(.freeText)
            session.startFreeTextBox(at: CGPoint(x: 70, y: 160), onPageAt: 1)
            session.updateActiveFreeText(text: "Save commit")
            session.saveActiveDocument()
            XCTAssertNil(session.activeFreeTextSession)
            let saved = try session.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertEqual(saved.page(at: 0)?.annotations.first?.contents, "Navigation commit")
            XCTAssertTrue(saved.page(at: 1)?.annotations.contains { $0.contents == "Tool-switch commit" } == true)
            XCTAssertTrue(saved.page(at: 1)?.annotations.contains { $0.contents == "Save commit" } == true)
        }
    }

    @MainActor
    func testPendingRedactionMarksStaySeparateFromNormalPDFSave() throws {
        try withSession { session, folder in
            let url = folder.appendingPathComponent("source.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url)
            let tab = try XCTUnwrap(session.activeTab)
            let page = try XCTUnwrap(session.pdfDocuments[tab.id]?.page(at: 0))
            session.markPDFRedaction(PDFRedaction(page: page, bounds: CGRect(x: 25, y: 25, width: 60, height: 40)))
            XCTAssertEqual(session.pdfRedactions[tab.id]?.count, 1)
            XCTAssertFalse(session.hasDirtyDocuments)

            session.saveActiveDocument()

            let reopened = try session.coordinator.pdfEngine.openDocument(at: url)
            XCTAssertTrue(reopened.page(at: 0)?.annotations.isEmpty == true)
            XCTAssertEqual(session.pdfRedactions[tab.id]?.count, 1)
            session.removeLastPDFRedaction(for: tab.id)
            XCTAssertTrue(session.pdfRedactions[tab.id]?.isEmpty == true)
        }
    }

    @MainActor
    func testPDFLayoutStaysWithItsTabAcrossRestoration() throws {
        try withSession(persistent: true) { session, folder in
            for name in ["First.pdf", "Second.pdf"] {
                let url = folder.appendingPathComponent(name)
                try makePDF(at: url, with: session.coordinator.pdfEngine)
                session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
            }
            let first = session.tabs[0]
            let second = session.tabs[1]
            let initialLayout = session.pdfDisplayMode(for: second)
            session.updateTabZoomMode(.fitHeight, for: second.id)
            session.selectTab(first.id)
            session.setPDFDisplayMode(.twoUp)
            XCTAssertEqual(session.pdfDisplayMode, .twoUp)
            XCTAssertEqual(session.pdfDisplayMode(for: second), initialLayout)

            let restored = WorkspaceSessionController(workspace: session.workspace, coordinator: session.coordinator)
            let firstReloaded = try XCTUnwrap(restored.tabs.first(where: { $0.id == first.id }))
            let secondReloaded = try XCTUnwrap(restored.tabs.first(where: { $0.id == second.id }))
            XCTAssertEqual(restored.pdfDisplayMode(for: firstReloaded), .twoUp)
            XCTAssertEqual(restored.pdfDisplayMode(for: secondReloaded), initialLayout)
            XCTAssertEqual(secondReloaded.zoomMode, .fitHeight)
        }
    }

    @MainActor
    func testOpeningPDFInAnExistingWindowUsesTheLatestDefault() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        coordinator.updateAppSettings { $0.defaultPDFDisplayMode = .singlePage }
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        func openPDF(_ name: String) throws -> UUID {
            let url = folder.appendingPathComponent("\(name).pdf")
            try makePDF(at: url, with: coordinator.pdfEngine)
            session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
            return try XCTUnwrap(session.activeTab?.id)
        }
        let existing = try openPDF("Existing")
        let manual = try openPDF("Manual")
        session.setPDFDisplayMode(.twoUp)
        coordinator.updateAppSettings { $0.defaultPDFDisplayMode = .twoUpContinuous }
        _ = try openPDF("New")

        XCTAssertEqual(session.tabs.map { session.pdfDisplayMode(for: $0) }, [.singlePage, .twoUp, .twoUpContinuous])
        session.selectTab(existing)
        session.zoomToFitHeight()
        session.splitFocusedPane(withTabID: manual)
        coordinator.applyViewDefaultsToOpenWindows()
        XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [existing, manual])
        XCTAssertEqual(session.tabs.map { session.pdfDisplayMode(for: $0) }, [.twoUpContinuous, .twoUpContinuous, .twoUpContinuous])
        XCTAssertEqual(session.tabs.first(where: { $0.id == existing })?.zoomMode, .fitHeight)
    }

    /// Settings has a button under Panels and another under Views. Neither may undo what the other is about.
    @MainActor
    func testApplyingPanelDefaultsAndViewDefaultsEachLeaveTheOtherAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        coordinator.updateAppSettings {
            $0.defaultMarkdownViewMode = .edit
            $0.defaultShowRightInspector = true
        }
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        let note = try openMarkdownTabs(["Note"], in: session, folder: folder)[0]
        session.setMarkdownViewMode(.readOnly, for: note)
        session.uiState.isRightInspectorVisible = false

        coordinator.applyPanelDefaultsToOpenWindows()
        XCTAssertTrue(session.uiState.isRightInspectorVisible)
        XCTAssertEqual(session.markdownViewMode(for: note), .readOnly, "the tab keeps the view it was given")

        session.uiState.isRightInspectorVisible = false
        coordinator.applyViewDefaultsToOpenWindows()
        XCTAssertEqual(session.markdownViewMode(for: note), .edit)
        XCTAssertFalse(session.uiState.isRightInspectorVisible, "panels stay as they are")
    }

    @MainActor
    func testOpeningMarkdownInAnExistingWindowUsesTheLatestDefault() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        coordinator.updateAppSettings { $0.defaultMarkdownViewMode = .edit }
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        let existing = try openMarkdownTabs(["Existing", "Manual"], in: session, folder: folder)
        session.setMarkdownViewMode(.readOnly, for: existing[1])

        coordinator.updateAppSettings { $0.defaultMarkdownViewMode = .readOnly }
        let opened = try openMarkdownTabs(["New"], in: session, folder: folder)[0]
        XCTAssertEqual(session.markdownViewMode(for: opened), .readOnly)
        XCTAssertEqual(session.markdownViewMode(for: existing[0]), .edit)
        XCTAssertEqual(session.markdownViewMode(for: existing[1]), .readOnly)

        let replacement = folder.appendingPathComponent("Replacement.md")
        try Data("# Replacement".utf8).write(to: replacement)
        session.openFile(replacement)
        let replacementTab = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(replacementTab.fileURL, replacement)
        XCTAssertEqual(session.tabs.count, 3)
        XCTAssertEqual(session.markdownViewMode(for: replacementTab.id), .readOnly)

        coordinator.applyViewDefaultsToOpenWindows()
        XCTAssertEqual(session.markdownViewMode(for: existing[0]), .readOnly)
        XCTAssertEqual(session.markdownViewMode(for: existing[1]), .readOnly)
    }

    @MainActor
    func testMarkdownViewModeAndFindTargetTheFocusedSplitPane() throws {
        try withSession { session, folder in
            let ids = try openMarkdownTabs(["A", "B"], in: session, folder: folder)
            let (a, b) = (ids[0], ids[1])
            session.selectTab(a)
            session.splitFocusedPane(withTabID: b)
            XCTAssertEqual(session.markdownViewMode(for: a), .edit)
            XCTAssertEqual(session.markdownViewMode(for: b), .edit)
            XCTAssertFalse(session.markdownController(for: a) === session.markdownController(for: b))

            session.cycleMarkdownViewMode()
            XCTAssertEqual(session.markdownViewMode(for: a), .edit)
            XCTAssertEqual(session.markdownViewMode(for: b), .readOnly)

            session.focusPane(a)
            session.cycleMarkdownViewMode()
            XCTAssertEqual(session.markdownViewMode(for: a), .readOnly)
            XCTAssertEqual(session.markdownViewMode(for: b), .readOnly)
            XCTAssertTrue(session.activeMarkdownController === session.markdownController(for: a))

            session.focusPane(b)
            session.openFind()
            XCTAssertTrue(session.isFindPresented)
            XCTAssertEqual(session.markdownViewMode(for: a), .readOnly)
            XCTAssertEqual(session.markdownViewMode(for: b), .readOnly)
        }
    }

    @MainActor
    func testSplitTabSelectionRestoresPairAndWeights() throws {
        try withSession { session, folder in
            let ids = try openMarkdownTabs(["A", "B", "C", "D"], in: session, folder: folder)
            let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3])
            session.selectTab(a)
            session.splitFocusedPane(withTabID: b)
            let groupID = try XCTUnwrap(session.activeTab?.splitGroupID)
            session.updatePaneWeightsAfterDrag(leftIndex: 0, deltaX: 90)
            let weights = session.panes.map(\.weight)
            XCTAssertGreaterThan(weights[0], weights[1])

            session.selectTab(c)
            XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [c])
            XCTAssertEqual(session.splitTabs(in: groupID).map(\.id), [a, b])
            session.splitFocusedPane(withTabID: d)
            XCTAssertEqual(session.panes.map(\.id), [c, d])
            XCTAssertNotEqual(session.activeTab?.splitGroupID, groupID)

            for id in [a, b] {
                session.selectTab(id)
                XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [a, b])
                XCTAssertEqual(session.panes.map(\.weight), weights)
                XCTAssertEqual(session.uiState.focusedPaneID, id)
            }

            let newFile = folder.appendingPathComponent("New.md")
            try Data("# New".utf8).write(to: newFile)
            session.openFile(newFile, inNewTab: true)
            let newTab = try XCTUnwrap(session.activeTab)
            XCTAssertEqual(newTab.fileURL, newFile)
            XCTAssertEqual(session.panes.map(\.id), [newTab.id])
            XCTAssertEqual(session.splitTabs(in: groupID).map(\.id), [a, b])
        }
    }

    @MainActor
    func testSwapFromStandaloneAndSeparateSplitPanes() throws {
        try withSession { session, folder in
            let ids = try openMarkdownTabs(["A", "B", "C", "D"], in: session, folder: folder)
            let (a, b, c, d) = (ids[0], ids[1], ids[2], ids[3])
            session.selectTab(a)
            session.splitFocusedPane(withTabID: b)
            session.updatePaneWeightsAfterDrag(leftIndex: 0, deltaX: 80)
            let groupID = try XCTUnwrap(session.activeTab?.splitGroupID)
            let weights = session.panes.map(\.weight)

            session.selectTab(c)
            session.swapSplitPaneTab(atPaneIndex: 0, withTabID: c)
            XCTAssertEqual(session.panes.map(\.id), [c, b])
            XCTAssertEqual(session.panes.map(\.weight), weights)
            XCTAssertEqual(session.uiState.activeTabID, c)
            XCTAssertNil(session.tabs.first(where: { $0.id == a })?.splitGroupID)

            session.addTabToSplitGroup(d, groupID: groupID)
            XCTAssertEqual(session.panes.map(\.id), [c, b])
            session.availableCanvasWidth = 1400
            session.addTabToSplitGroup(d, groupID: groupID)
            XCTAssertEqual(session.panes.map(\.id), [c, b, d])

            session.swapOuterSplitPanes(in: groupID)
            XCTAssertEqual(session.panes.map(\.id), [d, b, c])
            session.availableCanvasWidth = 700
            XCTAssertEqual(session.resolvedSplitLayout.hiddenPanes.count, 1)
            session.selectTab(d)
            XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [d, b])
            session.focusPane(b)
            XCTAssertEqual(session.uiState.focusedPaneID, b)
            XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [d, b])
            session.availableCanvasWidth = 500
            XCTAssertEqual(session.resolvedSplitLayout.visiblePanes.map(\.id), [b])
            session.availableCanvasWidth = 700

            session.closeSplitPane(b)
            XCTAssertEqual(session.panes.map(\.id), [d, c])
            XCTAssertTrue(session.tabs.contains(where: { $0.id == b && $0.splitGroupID == nil }))
            session.breakSplitGroup(groupID)
            XCTAssertEqual(session.panes.map(\.id), [c])
            XCTAssertTrue(session.tabs.allSatisfy { $0.splitGroupID == nil && $0.splitWeight == nil })
        }
    }

    @MainActor
    func testReorderingTabsPreservesSplitGroupsFocusAndSavedOrder() throws {
        try withSession(persistent: true) { session, folder in
            let ids = try openMarkdownTabs(["A", "B", "C", "D", "E", "F"], in: session, folder: folder)
            let (a, b, c, d, e, f) = (ids[0], ids[1], ids[2], ids[3], ids[4], ids[5])
            session.selectTab(a)
            session.splitFocusedPane(withTabID: b)
            session.updatePaneWeightsAfterDrag(leftIndex: 0, deltaX: 85)
            let firstGroup = try XCTUnwrap(session.activeTab?.splitGroupID)
            let widths = session.panes.map(\.weight)
            XCTAssertGreaterThan(widths[0], widths[1])

            session.selectTab(d)
            session.splitFocusedPane(withTabID: e)
            let secondGroup = try XCTUnwrap(session.activeTab?.splitGroupID)

            session.reorderTab(c, relativeTo: b, after: false)
            XCTAssertEqual(session.tabs.map(\.id), [c, a, b, d, e, f])

            session.reorderTab(b, relativeTo: e, after: true)
            XCTAssertEqual(session.tabs.map(\.id), [c, d, e, a, b, f])
            XCTAssertEqual(session.uiState.focusedPaneID, e)
            XCTAssertEqual(session.panes.map(\.id), [d, e])

            session.reorderTab(e, relativeTo: f, after: true)
            XCTAssertEqual(session.tabs.map(\.id), [c, a, b, f, d, e])
            session.selectTab(b)
            session.reorderTab(b, relativeTo: a, after: false)
            XCTAssertEqual(session.panes.map(\.id), [b, a])
            XCTAssertEqual(session.panes.map(\.weight), widths)
            XCTAssertEqual(session.uiState.focusedPaneID, b)

            session.reorderTab(b, relativeTo: b, after: true)
            session.reorderTab(UUID(), relativeTo: a, after: true)
            XCTAssertEqual(session.tabs.map(\.id), [c, b, a, f, d, e])
            XCTAssertEqual(session.tabs.map(\.orderIndex), Array(0..<ids.count))

            let databaseURL = folder.appendingPathComponent("workspace.sqlite")
            let coordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: databaseURL))
            let restored = WorkspaceSessionController(workspace: session.workspace, coordinator: coordinator)
            XCTAssertEqual(restored.tabs.map(\.id), [c, b, a, f, d, e])
            XCTAssertEqual(restored.uiState.activeTabID, b)
            XCTAssertEqual(restored.splitTabs(in: firstGroup).map(\.id), [b, a])
            XCTAssertEqual(restored.splitTabs(in: secondGroup).map(\.id), [d, e])
            XCTAssertEqual(restored.panes.map(\.weight), widths)
        }
    }

    @MainActor
    func testSplitPairPersistsAndCloseDissolvesItAcrossRestart() throws {
        try withSession(persistent: true) { session, folder in
            let ids = try openMarkdownTabs(["A", "B", "C"], in: session, folder: folder)
            let (a, b, c) = (ids[0], ids[1], ids[2])
            session.selectTab(a)
            session.splitFocusedPane(withTabID: b)
            session.updatePaneWeightsAfterDrag(leftIndex: 0, deltaX: 84)
            let weights = session.panes.map(\.weight)
            let groupID = try XCTUnwrap(session.activeTab?.splitGroupID)
            session.selectTab(c)

            let databaseURL = folder.appendingPathComponent("workspace.sqlite")
            let coordinator = AppCoordinator(store: try WorkspaceStore(databaseURL: databaseURL))
            let restored = WorkspaceSessionController(workspace: session.workspace, coordinator: coordinator)
            XCTAssertEqual(restored.panes.map(\.id), [c])
            XCTAssertEqual(restored.splitTabs(in: groupID).map(\.id), [a, b])
            restored.selectTab(b)
            XCTAssertEqual(restored.panes.map(\.weight), weights)
            restored.closeTab(b)
            XCTAssertEqual(restored.panes.map(\.id), [a])

            let store = try WorkspaceStore(databaseURL: databaseURL)
            let savedTabs = try store.fetchTabs(for: session.workspace.id)
            XCTAssertEqual(savedTabs.map(\.id), [a, c])
            XCTAssertTrue(savedTabs.allSatisfy { $0.splitGroupID == nil && $0.splitWeight == nil })
            XCTAssertEqual(try store.fetchUIState(for: session.workspace.id).activeTabID, a)
            XCTAssertTrue(try store.fetchSplitPanes(for: session.workspace.id).isEmpty)

            XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: restored))
            XCTAssertEqual(restored.activeTab?.title, "B.md")
            XCTAssertNil(restored.activeTab?.splitGroupID)
            XCTAssertEqual(restored.panes.count, 1)
        }
    }

    @MainActor
    func testLegacySplitsMigrateInWorkspacesAndWorkspaceGroups() throws {
        try withSession(persistent: true) { session, folder in
            let ids = try openMarkdownTabs(["A", "B", "C"], in: session, folder: folder)
            let (a, b, c) = (ids[0], ids[1], ids[2])
            let coordinator = session.coordinator
            let store = coordinator.store
            let workspaceID = session.workspace.id
            let group = coordinator.createGroup(name: "Notes", workspaceID: workspaceID, color: .sage)
            try store.saveGroupTabs(session.tabs, for: group.id)

            let legacyPanes = [
                SplitPaneState(workspaceID: workspaceID, tabID: b, weight: 0.65),
                SplitPaneState(workspaceID: workspaceID, tabID: b),
                SplitPaneState(workspaceID: workspaceID, tabID: a, weight: 0.35),
                SplitPaneState(workspaceID: workspaceID, tabID: UUID())
            ]
            try store.saveSplitPanes(legacyPanes, for: workspaceID)
            try store.saveGroupSplitPanes(legacyPanes, for: group.id)
            try store.saveGroupUIState(WorkspaceUIState(workspaceID: group.id, activeTabID: a), for: group.id)
            for table in ["workspace_tabs", "group_tabs"] {
                try store.db.execute("ALTER TABLE \(table) DROP COLUMN split_group_id;")
                try store.db.execute("ALTER TABLE \(table) DROP COLUMN split_weight;")
            }
            try store.db.execute("DELETE FROM schema_version WHERE version >= 8;")

            let migrated = try WorkspaceStore(databaseURL: folder.appendingPathComponent("workspace.sqlite"))
            for tabs in [try migrated.fetchTabs(for: workspaceID), try migrated.fetchGroupTabs(for: group.id)] {
                XCTAssertEqual(tabs.map(\.id), [b, a, c])
                let groupID = try XCTUnwrap(tabs[0].splitGroupID)
                XCTAssertEqual(tabs[1].splitGroupID, groupID)
                XCTAssertNil(tabs[2].splitGroupID)
                XCTAssertEqual(tabs.map(\.splitWeight), [0.65, 0.35, nil])
            }
            XCTAssertTrue(try migrated.fetchSplitPanes(for: workspaceID).isEmpty)
            XCTAssertTrue(try migrated.fetchGroupSplitPanes(for: group.id).isEmpty)

            let restoredCoordinator = AppCoordinator(store: migrated)
            let restored = WorkspaceSessionController(workspace: session.workspace, coordinator: restoredCoordinator)
            restored.switchToGroup(group)
            XCTAssertEqual(restored.panes.map(\.id), [b, a])
            XCTAssertEqual(restored.uiState.focusedPaneID, a)
            restored.closeTab(a)
            XCTAssertEqual(restored.panes.map(\.id), [b])
            XCTAssertTrue(try migrated.fetchGroupTabs(for: group.id).allSatisfy { $0.splitGroupID == nil })
        }
    }

    @MainActor
    private func openMarkdownTabs(
        _ names: [String], in session: WorkspaceSessionController, folder: URL
    ) throws -> [UUID] {
        try names.map { name in
            let url = folder.appendingPathComponent("\(name).md")
            try Data("# \(name)".utf8).write(to: url)
            session.openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
            return try XCTUnwrap(session.activeTab?.id)
        }
    }

    @MainActor
    private func withSession(
        persistent: Bool = false, _ run: (WorkspaceSessionController, URL) throws -> Void
    ) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try persistent
            ? WorkspaceStore(databaseURL: folder.appendingPathComponent("workspace.sqlite"))
            : WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let session = WorkspaceSessionController(workspace: workspace, coordinator: coordinator, isTemporaryWindow: !persistent)
        try run(session, folder)
    }

    private func makePDF(at url: URL, with engine: PDFDocumentEngine) throws {
        let doc = PDFDocument()
        try engine.addPage(style: .blank, in: doc)
        try engine.save(doc, to: url)
    }

    @MainActor
    func testWorkspaceSwitcherHugsPillAndOverlapsDirectoryHeader() {
        let pillFrame = CGRect(x: 92, y: 7, width: 132, height: 20)
        let offset = WorkspaceSwitcherLayout.panelOffset(
            pillFrame: pillFrame,
            isFullScreen: false,
            fullScreenTopInset: 0
        )
        XCTAssertEqual(offset.x, 92)
        XCTAssertEqual(offset.y, 28)
        // TopTabBarView is 34pt tall and the left sidebar directory header sits immediately below it (>= 34pt),
        // so starting at 28pt hugs the pill and overlaps the directory header bar with zero gap.
        XCTAssertLessThan(offset.y, TopTabBarView.barHeight)

        let fullScreenOffset = WorkspaceSwitcherLayout.panelOffset(
            pillFrame: .zero,
            isFullScreen: true,
            fullScreenTopInset: 38
        )
        XCTAssertEqual(fullScreenOffset.x, 82)
        XCTAssertEqual(fullScreenOffset.y, 38 + TopTabBarView.barHeight - 3)
    }

    @MainActor
    func testFullScreenSideIslandTogglesControlOverlaysWithoutChangingDockedVisibility() throws {
        try withSession { session, _ in
            session.uiState.isLeftSidebarVisible = true
            session.uiState.isRightInspectorVisible = false
            session.isFullScreen = true
            XCTAssertFalse(session.leftSidebarOverlay.isVisible)
            XCTAssertFalse(session.rightInspectorOverlay.isVisible)

            session.toggleLeftSidebar()
            XCTAssertTrue(session.leftSidebarOverlay.isVisible)
            XCTAssertFalse(session.rightInspectorOverlay.isVisible)
            session.leftSidebarOverlay.setHovering(true)
            session.leftSidebarOverlay.setHovering(false)
            XCTAssertTrue(session.leftSidebarOverlay.isVisible)

            session.toggleRightInspector()
            XCTAssertTrue(session.rightInspectorOverlay.isVisible)
            session.toggleLeftSidebar()
            XCTAssertFalse(session.leftSidebarOverlay.isVisible)
            XCTAssertTrue(session.rightInspectorOverlay.isVisible)
            session.toggleRightInspector()
            XCTAssertFalse(session.rightInspectorOverlay.isVisible)

            session.leftSidebarOverlay.setHovering(true)
            XCTAssertTrue(session.leftSidebarOverlay.isVisible)
            session.leftSidebarOverlay.setHovering(false)
            XCTAssertFalse(session.leftSidebarOverlay.isVisible)
            session.leftSidebarOverlay.setHovering(true)
            session.toggleLeftSidebar()
            XCTAssertFalse(session.leftSidebarOverlay.isVisible)

            session.toggleLeftSidebar()
            session.toggleRightInspector()
            session.isFullScreen = false
            XCTAssertTrue(session.uiState.isLeftSidebarVisible)
            XCTAssertFalse(session.uiState.isRightInspectorVisible)
            XCTAssertFalse(session.leftSidebarOverlay.isVisible)
            XCTAssertFalse(session.rightInspectorOverlay.isVisible)

            session.toggleLeftSidebar()
            session.toggleRightInspector()
            XCTAssertFalse(session.uiState.isLeftSidebarVisible)
            XCTAssertTrue(session.uiState.isRightInspectorVisible)
        }
    }

    @MainActor
    func testRestoreClosedTabAndClosedSessionWorkLikeBrowserCmdShiftT() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let pdfURL = folder.appendingPathComponent("Deck.pdf")
        let note1URL = folder.appendingPathComponent("First.md")
        let note2URL = folder.appendingPathComponent("DeletedLater.md")
        try makePDF(at: pdfURL, with: PDFDocumentEngine())
        try Data("# First\n".utf8).write(to: note1URL)
        try Data("# Second\n".utf8).write(to: note2URL)

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        var openedWindowIDs: [UUID] = []
        coordinator.onRequestOpenWindow = { openedWindowIDs.append($0) }

        let winID = coordinator.createTemporaryWindowID()
        let session = coordinator.session(for: winID)
        session.openFile(note1URL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        session.openFile(pdfURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        session.openFile(note2URL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf", "DeletedLater.md"])

        let pdfTabID = try XCTUnwrap(session.tabs.first(where: { $0.fileURL == pdfURL })?.id)
        session.updateTabPDFPosition(tabID: pdfTabID, pageIndex: 3, zoomScale: 1.45)

        // Close middle tab (Deck.pdf), then close third tab (DeletedLater.md), then delete DeletedLater.md on disk.
        session.closeTab(pdfTabID)
        let deletedTabID = try XCTUnwrap(session.tabs.last?.id)
        session.closeTab(deletedTabID)
        try FileManager.default.removeItem(at: note2URL)
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md"])
        XCTAssertEqual(coordinator.restoreClosedMenuTitle, "Reopen Closed Tab")

        // Cmd+Shift+T skips DeletedLater.md (missing on disk) and restores Deck.pdf at its saved index & zoom/page.
        XCTAssertTrue(coordinator.restoreLastClosed(preferringSession: session))
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf"])
        let restoredPDF = try XCTUnwrap(session.activeTab)
        XCTAssertEqual(restoredPDF.fileURL.lastPathComponent, "Deck.pdf")
        XCTAssertEqual(restoredPDF.pdfPageIndex, 3)
        XCTAssertEqual(restoredPDF.zoomScale, 1.45, accuracy: 0.001)
        XCTAssertFalse(coordinator.canRestoreClosedEntry)

        // Closing the whole independent window records a ClosedSessionSnapshot; Cmd+Shift+T restores the session window.
        coordinator.unregisterWindow(for: winID)
        XCTAssertEqual(coordinator.restoreClosedMenuTitle, "Reopen Closed Window")
        XCTAssertTrue(coordinator.restoreLastClosed())

        let restoredWinID = try XCTUnwrap(openedWindowIDs.last)
        let restoredSession = coordinator.session(for: restoredWinID)
        XCTAssertEqual(restoredSession.tabs.map(\.fileURL.lastPathComponent), ["First.md", "Deck.pdf"])
        XCTAssertEqual(restoredSession.activeTab?.fileURL.lastPathComponent, "Deck.pdf")
    }

    @MainActor
    func testClosingLastTabInIndependentWindowClosesWindowAndKeepsWorkspaceWindowsOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let note1URL = folder.appendingPathComponent("One.md")
        let note2URL = folder.appendingPathComponent("Two.md")
        try Data("# One\n".utf8).write(to: note1URL)
        try Data("# Two\n".utf8).write(to: note2URL)

        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        let delegate = PreviewAppDelegate()
        XCTAssertTrue(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))

        // 1. Persisted workspace window stays open when closing its last tab.
        let workspace = try XCTUnwrap(coordinator.workspaces.first)
        let wsSession = coordinator.session(for: workspace.id)
        let wsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        wsWindow.isReleasedWhenClosed = false
        coordinator.registerWindow(wsWindow, forSession: wsSession)
        let wsObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: wsWindow,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                coordinator.unregisterWindow(forSession: wsSession)
            }
        }
        defer { NotificationCenter.default.removeObserver(wsObserver) }

        wsSession.openFile(note1URL, inNewTab: false, allowOutsideWorkspacePrompt: false)
        let wsTabID = try XCTUnwrap(wsSession.activeTab?.id)
        wsSession.closeTab(wsTabID)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(wsSession.tabs.isEmpty)
        XCTAssertTrue(coordinator.hasOpenWorkspaceWindows)
        wsWindow.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertFalse(coordinator.hasOpenWorkspaceWindows)

        // 2. Independent window stays open while tabs remain, then closes when its last tab closes.
        let tempID = coordinator.createTemporaryWindowID()
        let tempSession = coordinator.session(for: tempID)
        let tempWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        tempWindow.isReleasedWhenClosed = false
        coordinator.registerWindow(tempWindow, forSession: tempSession)
        let tempObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: tempWindow,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                coordinator.unregisterWindow(forSession: tempSession)
            }
        }
        defer { NotificationCenter.default.removeObserver(tempObserver) }

        tempSession.openFile(note1URL, inNewTab: false, allowOutsideWorkspacePrompt: false)
        tempSession.openFile(note2URL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        XCTAssertEqual(tempSession.tabs.count, 2)

        let firstID = tempSession.tabs[0].id
        tempSession.closeTab(firstID)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(tempSession.tabs.count, 1)
        XCTAssertTrue(coordinator.hasOpenWorkspaceWindows)

        let lastID = try XCTUnwrap(tempSession.tabs.first?.id)
        tempSession.closeTab(lastID)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(coordinator.hasOpenWorkspaceWindows)
        XCTAssertEqual(coordinator.restoreClosedMenuTitle, "Reopen Closed Tab")
    }

    @MainActor
    func testCLIOpenFilesOpensSingleIndependentWindowWithoutOpeningWorkspace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let note1URL = folder.appendingPathComponent("Alpha.md")
        let note2URL = folder.appendingPathComponent("Beta.md")
        try Data("# Alpha\n".utf8).write(to: note1URL)
        try Data("# Beta\n".utf8).write(to: note2URL)

        let store = try WorkspaceStore(inMemory: true)
        let coordinator = AppCoordinator(store: store)
        let defaultWS = try XCTUnwrap(coordinator.workspaces.first)
        var openedWindowIDs: [UUID] = []
        coordinator.onRequestOpenWindow = { openedWindowIDs.append($0) }

        coordinator.handleCLICommand(.openFiles(paths: [note1URL.path, note2URL.path]))

        XCTAssertEqual(openedWindowIDs.count, 1)
        let openedID = try XCTUnwrap(openedWindowIDs.first)
        XCTAssertNotEqual(openedID, defaultWS.id)
        let openedSession = coordinator.session(for: openedID)
        XCTAssertTrue(openedSession.isTemporaryWindow)
        XCTAssertEqual(openedSession.tabs.map(\.fileURL.lastPathComponent), ["Alpha.md", "Beta.md"])
    }
}

extension DocumentPersistenceTests {
    @MainActor
    func testPDFRecognitionWaitsForFocusedFindAndRejectsStaleResults() async throws {
        try await withAsyncSession { session, folder in
            let url = folder.appendingPathComponent("Scan.pdf")
            try makePDF(at: url, with: session.coordinator.pdfEngine)
            session.openFile(url, inNewTab: true)
            let tab = try XCTUnwrap(session.activeTab)
            XCTAssertNil(session.searchScan(for: tab, focused: true))
            session.openFind()
            XCTAssertNil(session.searchScan(for: tab, focused: true))
            session.findQuery = "Lecture"
            XCTAssertNil(session.searchScan(for: tab, focused: false))
            let request = try XCTUnwrap(session.searchScan(for: tab, focused: true))
            session.findQuery = "Lecture 3"
            XCTAssertEqual(session.searchScan(for: tab, focused: true), request)
            session.pdfOCRRevisions[tab.id, default: 0] += 1
            await session.recognizePDFText(for: request)
            XCTAssertNil(session.pdfSearchResult)
            let fresh = try XCTUnwrap(session.searchScan(for: tab, focused: true))
            await session.recognizePDFText(for: fresh)
            XCTAssertEqual(session.pdfSearchResult?.request, fresh)
            session.isFindPresented = false
            XCTAssertNil(session.searchScan(for: tab, focused: true))
            XCTAssertNil(session.pdfSearchResult)
        }
    }

    @MainActor
    func testMemoryPressureDropsThumbnailsWithoutLosingEdits() throws {
        try withSession { session, folder in
            let pdf = folder.appendingPathComponent("Slides.pdf")
            try makePDF(at: pdf, with: session.coordinator.pdfEngine)
            session.openFile(pdf, inNewTab: true)
            let tab = try XCTUnwrap(session.activeTab)
            let doc = try XCTUnwrap(session.pdfDocuments[tab.id])
            let engine = session.coordinator.pdfEngine
            let first = try XCTUnwrap(engine.thumbnail(for: doc, pageIndex: 0))
            session.markPDFDirty(tab.id)
            PreviewAppDelegate.trimRebuildableCaches(session.coordinator)
            XCTAssertFalse(first === engine.thumbnail(for: doc, pageIndex: 0))
            XCTAssertTrue(session.pdfDocuments[tab.id] === doc)
            XCTAssertTrue(session.pdfDirtyTabs.contains(tab.id))
            XCTAssertNotNil(session.cleanPDFSnapshots[tab.id])
        }
    }
}
