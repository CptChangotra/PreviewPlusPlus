import AppKit
import PreviewCore
import PreviewMarkdown
import SwiftUI
import UniformTypeIdentifiers

enum MarkdownOutlineEntry: Identifiable {
    case heading(MarkdownHeadingInfo)
    case task(MarkdownTaskInfo)

    var id: Int {
        switch self {
        case .heading(let heading): heading.lineNumber
        case .task(let task): task.lineNumber
        }
    }

    var title: String {
        switch self {
        case .heading(let heading): heading.title
        case .task(let task): task.title
        }
    }

    static func entries(in parsed: MarkdownDocumentParseResult) -> [Self] {
        (parsed.headings.map(Self.heading) + parsed.tasks.map(Self.task)).sorted { $0.id < $1.id }
    }
}

extension WorkspaceSessionController {
    public var activeMarkdownController: MarkdownEditorController? {
        guard let tab = activeTab, tab.kind.isEditableText else { return nil }
        return markdownController(for: tab.id)
    }

    public func markdownController(for tabID: UUID) -> MarkdownEditorController {
        if let controller = markdownControllers[tabID] { return controller }
        let controller = MarkdownEditorController()
        wireMarkdownController(controller, for: tabID)
        markdownControllers[tabID] = controller
        return controller
    }

    /// Run again when a tab arrives from another window, to point the callbacks here.
    func wireMarkdownController(_ controller: MarkdownEditorController, for tabID: UUID) {
        controller.onDetachedEdit = { [weak self] text in
            guard let self else { return }
            if let document = self.rtfDocuments[tabID] {
                self.didEditRTF(document, for: tabID)
            } else {
                self.updateMarkdownText(text, for: tabID)
            }
        }
        controller.onEditingEnded = { [weak self] in
            guard let self, self.isDocumentDirty(tabID) else { return }
            self.saveDocument(tabID)
        }
        controller.onUndoStateChanged = { [weak self] in
            self?.notifyUndoStateChanged()
        }
        controller.onCodeCopied = { [weak self] in
            self?.showStatus("Copied to clipboard!")
        }
        controller.onFindRequest = { [weak self] in self?.openVimSearch($0) }
        controller.onFindStep = { [weak self] in self?.stepVimSearch($0, in: tabID) }
        controller.onTagClick = { [weak self] name, view, rect in
            self?.showNotes(tagged: name, from: view, at: rect, in: tabID)
        }
        controller.suggestionSource = suggestionSource(for: tabID)
    }

    public func handleInlineImageContextAction(_ action: InlineImageContextAction, for tabID: UUID) {
        switch action {
        case .openInNewTab(let url):
            openFile(url, inNewTab: true, allowOutsideWorkspacePrompt: false)
        case .copyPath(let url):
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(url.path, forType: .string)
            showStatus("Copied image path")
        case .revealInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .selectSourceRange(let range):
            guard let tv = markdownController(for: tabID).textView else { return }
            tv.window?.makeFirstResponder(tv)
            let maxLen = (tv.string as NSString).length
            let loc = min(max(0, range.location), maxLen)
            let len = min(max(0, range.length), maxLen - loc)
            let safe = NSRange(location: loc, length: len)
            tv.setSelectedRange(safe)
            tv.scrollRangeToVisible(safe)
        }
    }

    public func updateMarkdownText(_ newValue: String, for tabID: UUID) {
        guard let oldValue = markdownTexts[tabID], !oldValue.utf8.elementsEqual(newValue.utf8) else { return }
        markdownController(for: tabID).recordDetachedEdit(from: oldValue, to: newValue)
        markdownTexts[tabID] = newValue
        documentEditCount += 1
        markdownDirtyTabs.insert(tabID)
        scheduleAutosave(tabID)
    }

    func insertMarkdownAttachments(urls: [URL], imageData: Data?, into tabID: UUID) -> String? {
        guard markdownViewMode(for: tabID) == .edit,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .markdown else { return nil }
        guard isTabInsideWorkspace(tab), let rootURL = workspace.rootURL else {
            presentIndependentFileNotice(for: tab.fileURL)
            return nil
        }

        let settings = coordinator.appSettings
        let folder = coordinator.fileSystem.markdownAttachmentFolderURL(
            for: tab.fileURL,
            workspaceRootURL: rootURL,
            mode: settings.attachmentFolderMode,
            customFolderName: settings.customAttachmentFolderName
        )

        var linkedURLs: [URL] = []
        var failure: Error?
        for source in urls {
            if WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) {
                linkedURLs.append(WorkspaceScopeGate.resolveCanonicalURL(source))
                continue
            }
            do {
                linkedURLs.append(try coordinator.fileSystem.copyAttachmentAtomically(from: source, to: folder))
            } catch {
                failure = error
            }
        }
        if let imageData {
            do {
                linkedURLs.append(try coordinator.fileSystem.writeAttachmentAtomically(data: imageData, extension: "png", to: folder))
            } catch {
                failure = error
            }
        }
        if let failure {
            showStatus("Could not save an attachment. \(failure.localizedDescription)", duration: 6)
        }
        guard !linkedURLs.isEmpty else { return nil }
        refreshFileTree()
        let links = attachmentLinks(to: linkedURLs, from: tab.fileURL)
        activeLinkIndex?.scheduleRebuild()
        markdownAssetRevision += 1
        return links
    }

    /// Uses a file's name alone only where that leads to this file, not to another one with the same name.
    func attachmentLinks(to files: [URL], from noteURL: URL) -> String {
        for file in files { activeLinkIndex?.updateFile(at: file) }
        let resolver = activeLinkIndex?.resolverSnapshot()
        let format = coordinator.appSettings.markdownLinkFormat
        func leads(_ target: String, to file: URL) -> Bool {
            guard let resolver, case .resolved(let found, _, false, _) = resolver.resolveLink(
                rawTarget: target, isWikilink: true, from: noteURL
            ) else { return false }
            return found.path == WorkspaceScopeGate.resolveCanonicalURL(file).path
        }
        return files.map { file in
            let isNote = DocumentKind.detect(for: file) == .markdown
            let name = isNote ? file.deletingPathExtension().lastPathComponent : file.lastPathComponent
            guard format == .wikilink, let resolver, !leads(name, to: file) else {
                return coordinator.fileSystem.formatAttachmentLink(to: file, from: noteURL, format: format)
            }
            let relative = resolver.relativePath(for: file)
            let path = isNote ? (relative as NSString).deletingPathExtension : relative
            return coordinator.fileSystem.formatAttachmentLink(
                to: file, from: noteURL, format: leads(path, to: file) ? .wikilink : .markdown, wikiPath: path
            )
        }.joined(separator: "\n")
    }

    /// A PDF or a player shows as source while the cursor is in its paragraph, so it gets its own line and the cursor goes below it.
    private func insertAttachmentLinks(_ links: String, asBlock: Bool, in textView: NSTextView, at range: NSRange) {
        guard asBlock else {
            textView.insertText(links, replacementRange: range)
            return
        }
        let text = textView.string as NSString
        let lineStart = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: range.location - lineStart))
        let startsLine = before.allSatisfy(\.isWhitespace)
        let endsLine = range.upperBound < text.length && text.character(at: range.upperBound) == 10
        textView.insertText((startsLine ? "" : "\n") + links + (endsLine ? "" : "\n"), replacementRange: range)
        if endsLine { textView.setSelectedRange(NSRange(location: textView.selectedRange().upperBound + 1, length: 0)) }
    }

    public func handleAsyncMarkdownImageInsert(
        urls: [URL],
        imageData: Data?,
        insertionRange: NSRange,
        in textView: NSTextView,
        for tabID: UUID
    ) {
        guard markdownViewMode(for: tabID) == .edit, textView.isEditable,
              let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        guard isTabInsideWorkspace(tab), let rootURL = workspace.rootURL else {
            presentIndependentFileNotice(for: tab.fileURL)
            return
        }

        guard !urls.isEmpty || imageData != nil else { return }
        // Pictures can sit in a line of text. PDFs, sound and video show as a block.
        let embedsBlock = urls.contains {
            WorkspaceLinkParser.isEmbeddableFile($0) && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) != true
        }

        let largeThresholdBytes: Int64 = 5 * 1024 * 1024
        let isLargeTransfer = (imageData.map { Int64($0.count) > largeThresholdBytes } ?? false)
            || urls.contains { source in
                guard !WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) else { return false }
                let values = try? source.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                // The size of a package is not known without looking through it.
                return values?.isDirectory == true || Int64(values?.fileSize ?? 0) > largeThresholdBytes
            }

        let settings = coordinator.appSettings
        let mode = settings.attachmentFolderMode
        let customFolder = settings.customAttachmentFolderName
        let noteURL = tab.fileURL

        if !isLargeTransfer {
            if let linkText = insertMarkdownAttachments(urls: urls, imageData: imageData, into: tabID) {
                insertAttachmentLinks(linkText, asBlock: embedsBlock, in: textView, at: insertionRange)
                updateMarkdownText(textView.string, for: tabID)
                activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: textView.string)
            }
            return
        }

        let token = UUID()
        let placeholder = "<!-- Adding attachment… (\(token.uuidString.prefix(8))) -->"
        pendingUploadTokens[placeholder] = token
        textView.insertText(placeholder, replacementRange: insertionRange)
        updateMarkdownText(textView.string, for: tabID)

        let fileSystem = coordinator.fileSystem
        Task.detached(priority: .userInitiated) {
            let folder = fileSystem.markdownAttachmentFolderURL(
                for: noteURL,
                workspaceRootURL: rootURL,
                mode: mode,
                customFolderName: customFolder
            )
            var linkedURLs: [URL] = []
            var firstError: Error?
            for source in urls {
                if WorkspaceScopeGate.isInsideWorkspace(fileURL: source, workspaceRootURL: rootURL) {
                    linkedURLs.append(WorkspaceScopeGate.resolveCanonicalURL(source))
                    continue
                }
                do {
                    linkedURLs.append(try fileSystem.copyAttachmentAtomically(from: source, to: folder))
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if let imageData {
                do {
                    linkedURLs.append(try fileSystem.writeAttachmentAtomically(data: imageData, extension: "png", to: folder))
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            let (added, failure) = (linkedURLs, firstError)

            await MainActor.run { [weak self, weak textView] in
                guard let self else { return }
                let stillActive = self.pendingUploadTokens.removeValue(forKey: placeholder) == token
                guard stillActive else { return }
                if let failure {
                    self.showStatus("Could not save an attachment. \(failure.localizedDescription)", duration: 6)
                }
                let links = self.attachmentLinks(to: added, from: noteURL)
                if let tv = textView ?? self.markdownController(for: tabID).textView {
                    let nsText = tv.string as NSString
                    let foundRange = nsText.range(of: placeholder)
                    // If the user undid the placeholder (`⌘Z`), cancel completing the link insertion.
                    if foundRange.location == NSNotFound { return }
                    self.insertAttachmentLinks(links, asBlock: embedsBlock, in: tv, at: foundRange)
                    self.updateMarkdownText(tv.string, for: tabID)
                    self.activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: tv.string)
                } else if let current = self.markdownTexts[tabID], current.contains(placeholder) {
                    let updated = current.replacingOccurrences(of: placeholder, with: links)
                    self.updateMarkdownText(updated, for: tabID)
                    self.activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: updated)
                }
                self.refreshFileTree()
                self.activeLinkIndex?.scheduleRebuild()
                self.markdownAssetRevision += 1
            }
        }
    }

    public func pasteMarkdownImages(
        _ payloads: [ImagePastePayload],
        insertionRange: NSRange,
        in textView: NSTextView?,
        for tabID: UUID,
        date: Date = Date()
    ) {
        guard markdownViewMode(for: tabID) == .edit, textView?.isEditable != false, !payloads.isEmpty,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .markdown else { return }

        let settings = coordinator.appSettings
        let fileSystem = coordinator.fileSystem
        let stem = fileSystem.pastedImageTimestampStem(date: date)
        let isUntitled = tab.isUntitled
        let noteURL = tab.fileURL
        let rootURL = workspace.rootURL

        let destFolder: URL
        if isUntitled {
            if let existing = untitledAssetFolders[tabID] {
                destFolder = existing
            } else {
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("previewpp-untitled-\(tabID.uuidString)", isDirectory: true)
                untitledAssetFolders[tabID] = temp
                destFolder = temp
            }
        } else {
            destFolder = fileSystem.markdownImagePasteFolderURL(
                for: noteURL,
                mode: settings.imagePasteFolderMode,
                customFolderName: settings.customAttachmentFolderName,
                workspaceRootURL: rootURL
            )
        }

        let totalBytes = payloads.reduce(0) { $0 + $1.data.count }
        let totalPixels = payloads.reduce(0) { $0 + ($1.pixelWidth * $1.pixelHeight) }
        let isLarge = totalBytes >= 5 * 1024 * 1024 || totalPixels >= 12_000_000

        let textBefore = textView?.string ?? markdownTexts[tabID] ?? ""
        let applyLinks: @MainActor ([(url: URL, linkTarget: String, markdown: String)]) -> Void = { [weak self, weak textView] written in
            guard let self else { return }
            // Writing a large picture takes a moment, in which the tab can go on to another note.
            guard self.tabs.first(where: { $0.id == tabID })?.fileURL == noteURL else {
                self.showStatus("The picture was saved, but “\(tab.title)” is no longer open.", duration: 6)
                return
            }
            let insertionRange = Self.range(insertionRange, in: textBefore, after: textView?.string ?? self.markdownTexts[tabID] ?? "")
            if isUntitled {
                var list = self.untitledPastedImages[tabID] ?? []
                for item in written {
                    list.append((tempURL: item.url, linkTarget: item.linkTarget))
                }
                self.untitledPastedImages[tabID] = list
            }
            let joined = written.map(\.markdown).joined(separator: "\n\n")
            if let tv = textView ?? self.markdownController(for: tabID).textView {
                let nsLen = (tv.string as NSString).length
                let safeLoc = min(max(0, insertionRange.location), nsLen)
                let safeLen = min(max(0, insertionRange.length), nsLen - safeLoc)
                let safeRange = NSRange(location: safeLoc, length: safeLen)
                tv.breakUndoCoalescing()
                tv.insertText(joined, replacementRange: safeRange)
                self.updateMarkdownText(tv.string, for: tabID)
            } else {
                let current = self.markdownTexts[tabID] ?? ""
                let ns = current as NSString
                let safeLoc = min(max(0, insertionRange.location), ns.length)
                let safeLen = min(max(0, insertionRange.length), ns.length - safeLoc)
                let updated = ns.replacingCharacters(in: NSRange(location: safeLoc, length: safeLen), with: joined)
                self.updateMarkdownText(updated, for: tabID)
            }
            if !isUntitled && self.isTabInsideWorkspace(tab) {
                self.activeLinkIndex?.updateFile(at: noteURL, overrideMarkdownText: self.markdownTexts[tabID])
                self.activeLinkIndex?.scheduleRebuild()
            }
            self.refreshFileTree()
            self.markdownAssetRevision += 1
        }

        let writeWork: @Sendable () throws -> [(url: URL, linkTarget: String, markdown: String)] = {
            var results: [(url: URL, linkTarget: String, markdown: String)] = []
            do {
                for payload in payloads {
                    let savedURL = try fileSystem.writeImagePasteAtomically(
                        data: payload.data,
                        stem: stem,
                        extension: payload.preferredExtension,
                        to: destFolder
                    )
                    let markdown: String
                    let linkTarget: String
                    if isUntitled {
                        let virtualNoteDir = URL(fileURLWithPath: "/untitled-root", isDirectory: true)
                        let virtualNote = virtualNoteDir.appendingPathComponent("Untitled.md")
                        let virtualSubfolder: URL = switch settings.imagePasteFolderMode {
                        case .sameAsNote:
                            virtualNoteDir
                        case .assetsSubfolder:
                            virtualNoteDir.appendingPathComponent("assets", isDirectory: true)
                        case .documentAssets, .rootAttachments, .customFolder:
                            virtualNoteDir.appendingPathComponent("Untitled.assets", isDirectory: true)
                        }
                        let virtualImg = virtualSubfolder.appendingPathComponent(savedURL.lastPathComponent)
                        markdown = fileSystem.formatStandardMarkdownImageLink(to: virtualImg, from: virtualNote)
                        if let openParen = markdown.firstIndex(of: "("), markdown.hasSuffix(")") {
                            linkTarget = String(markdown[markdown.index(after: openParen)..<markdown.index(before: markdown.endIndex)])
                        } else {
                            linkTarget = savedURL.lastPathComponent
                        }
                    } else {
                        markdown = fileSystem.formatStandardMarkdownImageLink(to: savedURL, from: noteURL)
                        linkTarget = ""
                    }
                    results.append((url: savedURL, linkTarget: linkTarget, markdown: markdown))
                }
                return results
            } catch {
                for item in results {
                    try? FileManager.default.removeItem(at: item.url)
                }
                throw error
            }
        }

        if !isLarge {
            do {
                let written = try writeWork()
                applyLinks(written)
            } catch {
                showStatus("Could not save pasted image: \(error.localizedDescription)", duration: 6)
            }
            return
        }

        Task.detached(priority: .userInitiated) {
            do {
                let written = try writeWork()
                await MainActor.run {
                    applyLinks(written)
                    self.largeImagePasteCompletion?()
                }
            } catch {
                await MainActor.run {
                    self.showStatus("Could not save pasted image: \(error.localizedDescription)", duration: 6)
                    self.largeImagePasteCompletion?()
                }
            }
        }
    }

    /// Where a place in `old` is once the text has become `new`.
    private static func range(_ range: NSRange, in old: String, after new: String) -> NSRange {
        guard old != new else { return range }
        let before = Array(old.utf16), after = Array(new.utf16), shorter = min(before.count, after.count)
        let prefix = zip(before, after).prefix { $0 == $1 }.count
        let suffix = min(zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count, shorter - prefix)
        if range.upperBound <= prefix { return range }
        if range.location >= before.count - suffix {
            return NSRange(location: range.location + after.count - before.count, length: range.length)
        }
        // The place itself was edited, so nothing is replaced there.
        return NSRange(location: min(range.location, after.count), length: 0)
    }

    public func markdownViewMode(for tabID: UUID) -> MarkdownViewMode {
        tabs.first(where: { $0.id == tabID })?.markdownLayout ?? defaultMarkdownViewMode
    }

    var canEditActiveMarkdown: Bool {
        guard let tab = activeTab, tab.kind == .markdown else { return false }
        return markdownViewMode(for: tab.id) == .edit && markdownControllers[tab.id]?.textView?.isEditable != false
    }

    var activeMarkdownIsReadOnly: Bool {
        guard let tab = activeTab, tab.kind == .markdown else { return false }
        return markdownViewMode(for: tab.id) == .readOnly
    }

    public func setMarkdownViewMode(_ mode: MarkdownViewMode, for tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if mode == .readOnly, activeTab?.id == tabID { armedMarkdownFormat = nil }
        tabs[index].markdownLayout = mode
        persistTabsAndUI()
    }

    func updateDefaultMarkdownViewMode(_ mode: MarkdownViewMode) {
        guard defaultMarkdownViewMode != mode else { return }
        for index in tabs.indices where tabs[index].kind == .markdown && tabs[index].markdownLayout == nil {
            tabs[index].markdownLayout = defaultMarkdownViewMode
        }
        persistTabsAndUI()
        defaultMarkdownViewMode = mode
    }

    func forgetMarkdownView(for tabID: UUID) {
        markdownControllers.removeValue(forKey: tabID)?.resetUndoHistory()
    }

    public func cycleMarkdownViewMode(by delta: Int = 1) {
        guard let tab = activeTab, tab.kind == .markdown else { return }
        let order = MarkdownViewMode.allCases
        let current = markdownViewMode(for: tab.id)
        let currentIndex = order.firstIndex(of: current) ?? 0
        let nextIndex = ((currentIndex + delta) % order.count + order.count) % order.count
        setMarkdownViewMode(order[nextIndex], for: tab.id)
    }

    public var activeMarkdownContentWidth: MarkdownContentWidth {
        guard let tab = activeTab, tab.kind == .markdown else {
            return coordinator.appSettings.defaultMarkdownContentWidth
        }
        return markdownContentWidth(for: tab.id)
    }

    public func markdownContentWidth(for tabID: UUID) -> MarkdownContentWidth {
        tabs.first { $0.id == tabID }.map { markdownContentWidth(for: $0) } ?? coordinator.appSettings.defaultMarkdownContentWidth
    }

    func markdownContentWidth(for tab: TabState) -> MarkdownContentWidth {
        if tab.isUntitled {
            return untitledMarkdownContentWidths[tab.id] ?? coordinator.appSettings.defaultMarkdownContentWidth
        }
        let normalized = tab.fileURL.standardizedFileURL.path
        return markdownContentWidthOverridesByPath[normalized] ?? coordinator.appSettings.defaultMarkdownContentWidth
    }

    public func setMarkdownContentWidth(_ width: MarkdownContentWidth, for tabID: UUID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), tab.kind == .markdown else { return }
        if tab.isUntitled {
            untitledMarkdownContentWidths[tabID] = width
            return
        }
        let normalized = tab.fileURL.standardizedFileURL.path
        markdownContentWidthOverridesByPath[normalized] = width
        try? coordinator.store.saveMarkdownContentWidth(width, forFilePath: normalized)
        for session in coordinator.sessions.values where session !== self {
            session.markdownContentWidthOverridesByPath[normalized] = width
        }
    }

    public func toggleActiveMarkdownContentWidth() {
        guard let tab = activeTab, tab.kind == .markdown else { return }
        let next: MarkdownContentWidth = markdownContentWidth(for: tab.id) == .fullWidth ? .readable : .fullWidth
        setMarkdownContentWidth(next, for: tab.id)
        showStatus(next == .fullWidth ? "Full width" : "Readable width")
    }

    public func shouldLoadRemoteMarkdownContent(for tabID: UUID) -> Bool {
        coordinator.appSettings.loadRemoteMarkdownImages || remoteContentApprovedTabs.contains(tabID)
    }

    public func triggerMarkdownFormat(_ format: MarkdownArmedFormat) {
        guard canEditActiveMarkdown, let markdownController = activeMarkdownController else { return }
        if markdownController.hasSelection {
            markdownController.applyArmedFormat(format)
            armedMarkdownFormat = nil
            showStatus("Applied \(format.displayName)")
        } else if armedMarkdownFormat == format {
            armedMarkdownFormat = nil
            showStatus("\(format.displayName) disarmed")
        } else {
            armedMarkdownFormat = format
            showStatus("\(format.displayName) armed — select any text to apply")
        }
    }

    public func autoFormatActiveMarkdown() {
        guard let tab = activeTab else { return }
        if tab.kind == .json {
            let current = markdownTexts[tab.id] ?? ""
            switch JSONDocumentFormatter.prettyPrint(current) {
            case .success(let formatted):
                if formatted != current {
                    updateMarkdownText(formatted, for: tab.id)
                    showStatus("Formatted JSON")
                }
            case .failure(let error):
                showStatus("Invalid JSON: \(error.localizedDescription)", duration: 5)
            }
            return
        }
        guard canEditActiveMarkdown else { return }
        let current = markdownTexts[tab.id] ?? ""
        let binding = Binding<String>(
            get: { [weak self] in self?.markdownTexts[tab.id] ?? current },
            set: { [weak self] in self?.updateMarkdownText($0, for: tab.id) }
        )
        markdownController(for: tab.id).formatDocument(updating: binding)
        showStatus("Formatted Markdown")
    }

    func revealOutlineEntry(_ entry: MarkdownOutlineEntry, in tabID: UUID) {
        guard activeTab?.id == tabID else { return }
        switch entry {
        case .heading(let heading):
            revealMarkdownHeading(heading, in: tabID)
        case .task(let task):
            markdownController(for: tabID).revealTextMatch(NSRange(location: task.markerLocation - 1, length: 3))
        }
    }

    public func markdownExcerpt(for tab: TabState) -> String {
        if let cached = markdownTexts[tab.id], !cached.isEmpty {
            return String(cached.prefix(2400))
        }
        if tab.kind == .rtf { return String((rtfDocuments[tab.id]?.text ?? "").prefix(2400)) }
        if let disk = try? String(contentsOf: tab.fileURL, encoding: .utf8) {
            return String(disk.prefix(2400))
        }
        return ""
    }
}
