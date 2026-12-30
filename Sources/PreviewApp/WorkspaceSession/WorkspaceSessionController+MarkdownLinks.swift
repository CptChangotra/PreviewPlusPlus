import AppKit
import PreviewCore
import PreviewMarkdown

extension WorkspaceSessionController {
    public func isTabInsideWorkspace(_ tab: TabState) -> Bool {
        guard activeGroup == nil,
              tab.kind.isFile,
              let rootURL = workspace.rootURL else {
            return false
        }
        return WorkspaceScopeGate.isInsideWorkspace(fileURL: tab.fileURL, workspaceRootURL: rootURL)
    }

    public func presentIndependentFileNotice(for noteURL: URL) {
        guard independentFileNotice == nil else { return }
        independentFileNotice = IndependentFileNotice(noteURL: noteURL.standardizedFileURL)
    }

    public func openParentFolderAsWorkspaceForNotice() {
        guard let notice = independentFileNotice else { return }
        independentFileNotice = nil
        let folderURL = notice.noteURL.deletingLastPathComponent()
        setWorkspaceFolder(folderURL)
    }

    func openWikiLink(_ target: String, from tab: TabState) {
        openMarkdownLink(MarkdownRenderedLinkClick(target: target, isWikilink: true, openInNewTab: false), from: tab)
    }

    public func makeMarkdownImageResolver(for tabID: UUID) -> (@Sendable (String, Bool) -> URL?)? {
        tabs.first { $0.id == tabID }.flatMap { makeMarkdownImageResolver(for: $0) }
    }

    /// `tab` may stand for a file that is not open, as for a translation's original.
    func makeMarkdownImageResolver(for tab: TabState) -> (@Sendable (String, Bool) -> URL?)? {
        if tab.isUntitled {
            guard let tempFolder = untitledAssetFolders[tab.id] else { return nil }
            let resolvedFolder = WorkspaceScopeGate.resolveCanonicalURL(tempFolder)
            return { destination, isWikilink in
                guard !isWikilink else { return nil }
                let decoded = (destination.removingPercentEncoding ?? destination)
                let filename = URL(fileURLWithPath: decoded).lastPathComponent
                let candidate = resolvedFolder.appendingPathComponent(filename)
                guard WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: resolvedFolder),
                      FileManager.default.fileExists(atPath: candidate.path) else {
                    return nil
                }
                return candidate
            }
        }
        let noteURL = tab.fileURL
        let noteDir = noteURL.deletingLastPathComponent()
        let pasteFolder = WorkspaceScopeGate.resolveCanonicalURL(
            coordinator.fileSystem.markdownImagePasteFolderURL(
                for: noteURL,
                mode: coordinator.appSettings.imagePasteFolderMode,
                customFolderName: coordinator.appSettings.customAttachmentFolderName,
                workspaceRootURL: contentRoot(for: tab) ?? workspace.rootURL
            )
        )
        if isTabInsideWorkspace(tab), let snapshot = activeLinkIndex?.resolverSnapshot() {
            let rootURL = workspace.rootURL
            return { destination, isWikilink in
                if let indexed = snapshot.resolveImageURL(destination: destination, isWikilink: isWikilink, from: noteURL) {
                    return indexed
                }
                guard !isWikilink else { return nil }
                let decoded = destination.removingPercentEncoding ?? destination
                let candidate = WorkspaceScopeGate.resolveCanonicalURL(
                    URL(fileURLWithPath: decoded, relativeTo: noteDir)
                )
                let insideRoot = rootURL.map { WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: $0) } ?? false
                let insidePasteFolder = WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: pasteFolder)
                guard (insideRoot || insidePasteFolder), FileManager.default.fileExists(atPath: candidate.path) else {
                    return nil
                }
                return candidate
            }
        }
        return { destination, isWikilink in
            guard !isWikilink else { return nil }
            let decoded = destination.removingPercentEncoding ?? destination
            let candidate = WorkspaceScopeGate.resolveCanonicalURL(
                URL(fileURLWithPath: decoded, relativeTo: noteDir)
            )
            guard WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: pasteFolder),
                  FileManager.default.fileExists(atPath: candidate.path) else {
                return nil
            }
            return candidate
        }
    }

    public func allowedMarkdownImageRoots(for tabID: UUID) -> [URL]? {
        tabs.first { $0.id == tabID }.flatMap { allowedMarkdownImageRoots(for: $0) }
    }

    /// `tab` may stand for a file that is not open, as for a translation's original.
    func allowedMarkdownImageRoots(for tab: TabState) -> [URL]? {
        if tab.isUntitled {
            return untitledAssetFolders[tab.id].map { [$0] } ?? []
        }
        let pasteFolder = coordinator.fileSystem.markdownImagePasteFolderURL(
            for: tab.fileURL,
            mode: coordinator.appSettings.imagePasteFolderMode,
            customFolderName: coordinator.appSettings.customAttachmentFolderName,
            workspaceRootURL: contentRoot(for: tab) ?? workspace.rootURL
        )
        if isTabInsideWorkspace(tab), let rootURL = workspace.rootURL {
            return [rootURL, pasteFolder]
        }
        return [pasteFolder]
    }

    public func makeMarkdownLinkMetaResolver(for tabID: UUID) -> (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? {
        tabs.first { $0.id == tabID }.flatMap { makeMarkdownLinkMetaResolver(for: $0) }
    }

    /// `tab` may stand for a file that is not open, as for a translation's original.
    func makeMarkdownLinkMetaResolver(for tab: TabState) -> (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? {
        guard isTabInsideWorkspace(tab), let snapshot = activeLinkResolver else {
            return { _, isWikilink in
                MarkdownResolvedLinkMeta(isResolved: !isWikilink, tooltipPath: nil)
            }
        }
        let noteURL = tab.fileURL
        return { target, isWikilink in
            switch snapshot.resolveLink(rawTarget: target, isWikilink: isWikilink, from: noteURL) {
            case .resolved(let url, _, let isAmbiguous, let candidates):
                if isAmbiguous && candidates.count > 1 {
                    let rels = candidates.prefix(3).map { snapshot.relativePath(for: $0) }.joined(separator: ", ")
                    return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: "Multiple matches: \(rels)", url: url)
                }
                return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: snapshot.relativePath(for: url), url: url)
            case .unresolved(let clean, _):
                return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: clean)
            }
        }
    }

    public func resolveMarkdownLinkMeta(target: String, isWikilink: Bool, for tabID: UUID) -> MarkdownResolvedLinkMeta {
        guard let tab = tabs.first(where: { $0.id == tabID }) else {
            return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: nil)
        }
        guard isTabInsideWorkspace(tab), let resolver = activeLinkResolver else {
            return MarkdownResolvedLinkMeta(isResolved: !isWikilink, tooltipPath: nil)
        }
        switch resolver.resolveLink(rawTarget: target, isWikilink: isWikilink, from: tab.fileURL) {
        case .resolved(let url, _, let isAmbiguous, let candidates):
            if isAmbiguous && candidates.count > 1 {
                let rels = candidates.prefix(3).map { relativePath(for: $0) }.joined(separator: ", ")
                return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: "Multiple matches: \(rels)", url: url)
            }
            return MarkdownResolvedLinkMeta(isResolved: true, tooltipPath: relativePath(for: url), url: url)
        case .unresolved(let clean, _):
            return MarkdownResolvedLinkMeta(isResolved: false, tooltipPath: clean)
        }
    }

    public func openMarkdownLink(_ click: MarkdownRenderedLinkClick, from sourceTab: TabState) {
        let trimmed = click.target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Same-document heading jump works everywhere (both inside workspaces and in independent files).
        if trimmed.hasPrefix("#") {
            let anchor = String(trimmed.dropFirst())
            scrollTabToHeading(sourceTab.id, anchor: anchor)
            return
        }

        guard isTabInsideWorkspace(sourceTab), let resolver = activeLinkResolver else {
            let pod = podLimitingLinks(from: sourceTab.fileURL)
            if click.isWikilink, pod != nil {
                showStatus("Wikilinks don’t work in files from a Pod.")
                return
            }
            if click.isWikilink {
                let key = WorkspaceScopeGate.resolveCanonicalURL(sourceTab.fileURL).path
                if !shownWikilinkNoticePaths.contains(key) {
                    shownWikilinkNoticePaths.insert(key)
                    presentIndependentFileNotice(for: sourceTab.fileURL)
                } else {
                    showStatus("Wikilinks are only available inside a workspace.")
                }
                return
            }
            let (decoded, anchor) = WorkspaceLinkParser.splitMarkdownDestination(trimmed)
            // Copy with Source writes `/Books/Dune.epub`, which also has to work in a note kept in Books.
            let ownPodFile = pod.flatMap { decoded.hasPrefix("/") ? WorkspacePod.file(at: String(decoded.dropFirst()), in: [$0]) : nil }
            let candidate = ownPodFile
                ?? URL(fileURLWithPath: decoded, relativeTo: sourceTab.fileURL.deletingLastPathComponent()).standardizedFileURL
            if let pod, pod.path(for: candidate) == nil {
                let prefix = "/\(pod.name)/"
                if decoded.hasPrefix(prefix),
                   !FileManager.default.fileExists(atPath: pod.folderURL.appendingPathComponent(String(decoded.dropFirst(prefix.count))).path) {
                    showStatus("No file named “\(decoded)” was found.")
                    return
                }
                showStatus("Files in the Pod “\(pod.name)” can only link to other files in it.")
                return
            }
            if FileManager.default.fileExists(atPath: candidate.path) {
                navigateFromMarkdownLink(to: candidate, headingAnchor: anchor, openInNewTab: click.openInNewTab, from: sourceTab)
            } else {
                showStatus("No file named “\(decoded)” was found.")
            }
            return
        }

        switch resolver.resolveLink(rawTarget: trimmed, isWikilink: click.isWikilink, from: sourceTab.fileURL) {
        case .resolved(let targetURL, let headingAnchor, let isAmbiguous, let candidates):
            let chosenURL: URL
            if isAmbiguous && candidates.count > 1 && canPresentAlerts {
                let alert = NSAlert()
                alert.alertStyle = .informational
                alert.messageText = "Multiple notes match “\(trimmed)”"
                alert.informativeText = "Choose which note to open:"
                let limited = Array(candidates.prefix(5))
                for url in limited {
                    alert.addButton(withTitle: relativePath(for: url))
                }
                alert.addButton(withTitle: "Cancel")
                let response = alert.runModal()
                let idx = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                guard limited.indices.contains(idx) else { return }
                chosenURL = limited[idx]
            } else {
                chosenURL = targetURL
            }
            navigateFromMarkdownLink(to: chosenURL, headingAnchor: headingAnchor, openInNewTab: click.openInNewTab, from: sourceTab)

        case .unresolved(let cleanTarget, let headingAnchor):
            guard click.isWikilink else {
                showStatus("No file named “\(cleanTarget)” was found.")
                return
            }
            let pathPart = cleanTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pathPart.isEmpty else { return }
            let ext = URL(fileURLWithPath: pathPart).pathExtension.lowercased()
            if !ext.isEmpty && ext != "md" && ext != "markdown" {
                showStatus("File “\(pathPart)” was not found.")
                return
            }
            guard let baseFolder = sourceTab.kind == .markdown ? sourceTab.fileURL.deletingLastPathComponent() : workspace.rootURL else {
                return
            }
            let targetDir = (pathPart.contains("/") ? workspace.rootURL : baseFolder) ?? baseFolder
            guard WorkspaceScopeGate.isInsideWorkspace(
                fileURL: targetDir.appendingPathComponent(pathPart), workspaceRootURL: workspace.rootURL
            ) else {
                showStatus("The linked note is outside this workspace.")
                return
            }
            switch fileOps.createMarkdownFile(named: pathPart, in: targetDir, defaultExtension: "md", autoSuffixOnCollision: false) {
            case .success(let createdURL):
                expandAncestors(of: createdURL)
                refreshFileTree()
                activeLinkIndex?.updateFile(at: createdURL)
                markdownAssetRevision += 1
                navigateFromMarkdownLink(to: createdURL, headingAnchor: headingAnchor, openInNewTab: click.openInNewTab, from: sourceTab)
                showStatus("Created “\(createdURL.lastPathComponent)”")
            case .failure(let error):
                showStatus("Could not create note “\(pathPart)”: \(error.localizedDescription)", duration: 5)
            }
        }
    }

    /// Follows a PDF's link to another file, which opens here only when it is a document in the same workspace.
    /// `page` counts from zero.
    func openPDFFileLink(_ url: URL, page: Int?, openInNewTab: Bool, from sourceTab: TabState) {
        guard isTabInsideWorkspace(sourceTab) else {
            showStatus("Links to other files only open inside a workspace.")
            return
        }
        // Links can add more after the page, such as "page=3&zoom=100".
        var anchor = url.fragment(percentEncoded: false)?.split(separator: "&").first { $0.hasPrefix("page=") }.map(String.init)
            ?? url.fragment(percentEncoded: false)
        if let page, page > 0, page < 1_000_000 { anchor = "page=\(page + 1)" }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty else {
            if let anchor { revealLinkAnchor(for: sourceTab.id, anchor: anchor) }
            return
        }
        let target = URL(fileURLWithPath: path, relativeTo: sourceTab.fileURL.deletingLastPathComponent()).standardizedFileURL
        let isLocal = ["", "localhost"].contains(url.host()?.lowercased() ?? "")
        guard isLocal, WorkspaceScopeGate.isInsideWorkspace(fileURL: target, workspaceRootURL: workspace.rootURL) else {
            showStatus("The linked file is outside this workspace.")
            return
        }
        guard FileManager.default.fileExists(atPath: target.path) else {
            showStatus("No file named “\(target.lastPathComponent)” was found.")
            return
        }
        navigateFromMarkdownLink(to: target, headingAnchor: anchor, openInNewTab: openInNewTab, from: sourceTab)
    }

    private func navigateFromMarkdownLink(
        to targetURL: URL,
        headingAnchor: String?,
        openInNewTab: Bool,
        from sourceTab: TabState
    ) {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(targetURL)
        let targetKind = DocumentKind.detect(for: canonical)
        guard targetKind != .graph else { return }
        guard targetKind != .unsupported else {
            openOutsidePreview(canonical)
            return
        }

        // A book that a Pod shows through a symlink opens from there, so copying from it still gives a link.
        let isPodSymlink = coordinator.pod(containing: targetURL) == nil && coordinator.pod(listing: targetURL) != nil
        let fileToOpen = isPodSymlink ? targetURL : canonical

        if openInNewTab {
            if panes.count > 1 {
                openFile(fileToOpen, inNewTab: true, allowOutsideWorkspacePrompt: false)
                if let headingAnchor, let opened = activeTab,
                   WorkspaceScopeGate.resolveCanonicalURL(opened.fileURL).path == canonical.path {
                    revealLinkAnchor(for: opened.id, anchor: headingAnchor)
                }
            } else if let existing = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
                selectTab(existing.id)
                if let headingAnchor {
                    revealLinkAnchor(for: existing.id, anchor: headingAnchor)
                }
            } else {
                openFile(fileToOpen, inNewTab: true, allowOutsideWorkspacePrompt: false)
                if let headingAnchor,
                   let opened = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
                    revealLinkAnchor(for: opened.id, anchor: headingAnchor)
                }
            }
            return
        }

        if panes.count > 1 {
            let visibleSplitTabs = panes.compactMap { pane in
                tabs.first(where: { $0.id == pane.tabID })
            }
            if let otherTab = visibleSplitTabs.first(where: {
                $0.id != sourceTab.id && WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path
            }) {
                focusPane(otherTab.id)
                if let headingAnchor {
                    revealLinkAnchor(for: otherTab.id, anchor: headingAnchor)
                }
                return
            }
        }

        let isSourceDirty = markdownDirtyTabs.contains(sourceTab.id) || pdfDirtyTabs.contains(sourceTab.id)
        if sourceTab.kind == .markdown,
           targetKind == .markdown,
           !isSourceDirty,
           let idx = tabs.firstIndex(where: { $0.id == sourceTab.id }) {
            let sourceCanonical = WorkspaceScopeGate.resolveCanonicalURL(sourceTab.fileURL)
            if sourceCanonical.path == canonical.path {
                if let headingAnchor {
                    scrollTabToHeading(sourceTab.id, anchor: headingAnchor)
                }
                return
            }

            let oldCursor = markdownController(for: sourceTab.id).textView?.selectedRange().location ?? 0
            ensureHistoryInitialized(
                for: sourceTab.id,
                fallbackLocation: NavigationLocation(filePath: sourceCanonical.path, cursorLocation: oldCursor)
            )
            tabHistories[sourceTab.id]?.updateCurrentInPlace(
                NavigationLocation(filePath: sourceCanonical.path, cursorLocation: oldCursor)
            )

            tabs[idx].filePath = canonical.path
            tabs[idx].title = canonical.lastPathComponent
            markdownTexts.removeValue(forKey: sourceTab.id)
            documentVersions.removeValue(forKey: sourceTab.id)
            documentLoadErrors.removeValue(forKey: sourceTab.id)
            documentSaveErrors.removeValue(forKey: sourceTab.id)
            documentConflicts.remove(sourceTab.id)
            forgetMarkdownView(for: sourceTab.id)
            loadDocumentIfNeeded(for: sourceTab.id)

            let targetLocation = resolvedHeadingLocation(anchor: headingAnchor, in: canonical, tabID: sourceTab.id)
            tabHistories[sourceTab.id]?.visit(
                NavigationLocation(
                    filePath: canonical.path,
                    cursorLocation: targetLocation?.characterLocation ?? 0,
                    headingAnchor: headingAnchor
                )
            )
            persistTabsAndUI()
            if let headingAnchor {
                revealLinkAnchor(for: sourceTab.id, anchor: headingAnchor)
            }
            return
        }

        let shouldOpenInNewTab = panes.count <= 1
        openFile(
            fileToOpen,
            inNewTab: shouldOpenInNewTab,
            allowOutsideWorkspacePrompt: false,
            targetPaneID: shouldOpenInNewTab ? nil : sourceTab.id
        )
        if let headingAnchor,
           let opened = (shouldOpenInNewTab
               ? tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path })
               : activeTab),
           WorkspaceScopeGate.resolveCanonicalURL(opened.fileURL).path == canonical.path {
            revealLinkAnchor(for: opened.id, anchor: headingAnchor)
        }
    }

    private func resolvedHeadingLocation(anchor: String?, in noteURL: URL, tabID: UUID) -> MarkdownHeadingInfo? {
        guard let anchor, !anchor.isEmpty else { return nil }
        if let text = markdownTexts[tabID] {
            let headings = WorkspaceLinkParser.parse(markdown: text, outlineOnly: true).headings
            let normalized = WorkspaceLinkParser.headingSlug(anchor)
            if let hit = headings.first(where: { $0.slug == normalized || $0.title.localizedCaseInsensitiveCompare(anchor) == .orderedSame }) {
                return hit
            }
        }
        return activeLinkIndex?.headingMatch(anchor: anchor, in: noteURL)
    }

    private func revealLinkAnchor(for tabID: UUID, anchor: String) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        switch tab.kind {
        case .pdf:
            guard let page = SourceLocation.index(anchor, key: "page"),
                  let document = pdfDocuments[tabID], page < document.pageCount else { return }
            updateTabPDFPosition(tabID: tabID, pageIndex: page, zoomScale: tab.zoomScale, recordHistoryJump: true)
            return
        case .epub:
            guard let link = SourceLocation.chapterLink(anchor) else { return }
            if let loading = epubLoadTasks[tabID] {
                Task { @MainActor [weak self] in
                    await loading.value
                    guard let self, self.tabs.contains(where: { $0.id == tabID && $0.fileURL == tab.fileURL }) else { return }
                    self.openEPUBPassage(link.passage, inChapter: link.chapter, for: tabID)
                }
            } else {
                openEPUBPassage(link.passage, inChapter: link.chapter, for: tabID)
            }
            return
        case .markdown:
            break
        default:
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, self.tabs.contains(where: { $0.id == tabID && $0.fileURL == tab.fileURL }) else { return }
            self.scrollTabToHeading(tabID, anchor: anchor)
        }
    }

    public func scrollTabToHeading(_ tabID: UUID, anchor: String) {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        if let line = SourceLocation.index(anchor, key: "line"), let text = markdownTexts[tabID],
           let range = SourceLocation.lineRange(line, in: text) {
            markdownController(for: tabID).revealTextMatch(range)
            return
        }
        if anchor.hasPrefix("^") {
            guard let text = markdownTexts[tabID], let block = MarkdownExcerpt.range(of: anchor, in: text) else {
                showStatus("The linked paragraph is no longer in “\(tab.title)”.")
                return
            }
            markdownController(for: tabID).revealTextMatch(block)
            return
        }
        // `Note#Chapter#Section` names the way to the last heading.
        let anchor = anchor.split(separator: "#").last.map(String.init) ?? anchor
        let slug = WorkspaceLinkParser.headingSlug(anchor)
        let heading = resolvedHeadingLocation(anchor: anchor, in: tab.fileURL, tabID: tabID)
        revealMarkdownHeading(heading, in: tabID, fallbackSlug: slug)
    }

    func revealMarkdownHeading(_ heading: MarkdownHeadingInfo?, in tabID: UUID, fallbackSlug: String = "") {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        let slug = heading?.slug ?? fallbackSlug
        let controller = markdownController(for: tabID)
        if !isNavigatingHistory {
            let oldCursor = controller.textView?.selectedRange().location ?? 0
            let canonicalPath = tab.isUntitled ? nil : WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL).path
            ensureHistoryInitialized(
                for: tabID,
                fallbackLocation: NavigationLocation(filePath: canonicalPath, cursorLocation: oldCursor)
            )
            tabHistories[tabID]?.visit(
                NavigationLocation(
                    filePath: canonicalPath,
                    cursorLocation: heading?.characterLocation ?? 0,
                    headingAnchor: slug
                )
            )
        }
        controller.scrollToHeading(
            slug: slug,
            lineNumber: heading?.lineNumber,
            characterLocation: heading?.characterLocation
        )
    }

    public func activeBacklinks() -> [BacklinkMention] {
        guard let tab = activeTab,
              tab.kind == .markdown,
              isTabInsideWorkspace(tab),
              let index = activeLinkIndex else {
            return []
        }
        return index.backlinks(for: tab.fileURL)
    }

    public func openBacklink(_ mention: BacklinkMention, inNewTab: Bool = false) {
        guard let sourceTab = activeTab else {
            openFile(mention.sourceURL, inNewTab: inNewTab, allowOutsideWorkspacePrompt: false)
            return
        }
        navigateFromMarkdownLink(
            to: mention.sourceURL,
            headingAnchor: mention.headingAnchor,
            openInNewTab: inNewTab,
            from: sourceTab
        )
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self,
                  let targetTab = self.tabs.first(where: {
                      WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path
                          == WorkspaceScopeGate.resolveCanonicalURL(mention.sourceURL).path
                  }) else {
                return
            }
            self.jumpToMarkdownLocation(mention.rangeLocation, in: targetTab.id)
        }
    }

    public func openGraphTab() {
        guard isWorkspaceGraphEnabled else {
            showStatus("Open a workspace to use the graph")
            return
        }
        if let existing = tabs.first(where: { $0.kind == .graph }) {
            selectTab(existing.id)
            return
        }
        let tab = TabState(
            workspaceID: workspace.id,
            filePath: "previewpp://graph/\(workspace.id.uuidString)",
            title: "Graph View",
            kind: .graph,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        activateTab(tab.id)
        persistTabsAndUI()
    }

    public func openGraphNode(_ node: GraphNode, inBackground: Bool) {
        guard isWorkspaceGraphEnabled, let rootURL = workspace.rootURL else {
            showStatus("Open a workspace to use the graph")
            return
        }
        if node.isUnresolved {
            switch fileOps.createMarkdownFile(named: node.label, in: rootURL, defaultExtension: "md", autoSuffixOnCollision: false) {
            case .success(let created):
                expandAncestors(of: created)
                refreshFileTree()
                activeLinkIndex?.updateFile(at: created)
                markdownAssetRevision += 1
                openFileInTab(created, activate: !inBackground)
                showStatus("Created “\(created.lastPathComponent)”")
            case .failure(let error):
                showStatus("Could not create note “\(node.label)”: \(error.localizedDescription)", duration: 5)
            }
            return
        }
        guard let url = node.fileURL else { return }
        openFileInTab(url, activate: !inBackground)
    }

    private func openFileInTab(_ url: URL, activate: Bool) {
        let canonical = WorkspaceScopeGate.resolveCanonicalURL(url)
        let kind = DocumentKind.detect(for: canonical)
        guard kind != .unsupported, kind != .graph else { return }
        if let existing = tabs.first(where: { WorkspaceScopeGate.resolveCanonicalURL($0.fileURL).path == canonical.path }) {
            if activate { selectTab(existing.id) }
            return
        }
        let tab = TabState(
            workspaceID: workspace.id,
            filePath: canonical.path,
            title: canonical.lastPathComponent,
            kind: kind,
            orderIndex: tabs.count
        )
        tabs.append(tab)
        if kind == .pdf { newPDFTabIDs.insert(tab.id) }
        if activate {
            activateTab(tab.id)
        } else {
            updateTabOrder()
        }
        persistTabsAndUI()
    }

    public var activeLinkIndex: WorkspaceLinkIndex? {
        guard activeGroup == nil, workspace.rootURL != nil else { return nil }
        if let retainedLinkIndex { return retainedLinkIndex }
        let index = coordinator.linkIndex(for: workspace)
        retainedLinkIndex = index
        return index
    }

    public var isWorkspaceGraphEnabled: Bool {
        activeGroup == nil && workspace.rootURL != nil
    }
}
