import AppKit
import PreviewCore
import PreviewMarkdown

extension WorkspaceSessionController {
    // Transfer a fresh, unattached text storage to the main actor only after decoding.
    @concurrent private static func readRTF(at url: URL) async throws -> sending (RTFDocument, DocumentFileVersion) {
        try DocumentFileVersion.checkedRead(at: url) { try RTFDocument(contentsOf: url) }
    }

    func loadRTF(_ tab: TabState, replacing: Bool = false) {
        let id = tab.id
        guard rtfLoadTasks[id] == nil, replacing || rtfDocuments[id] == nil else { return }
        rtfLoadTasks[id] = Task { @MainActor [weak self] in
            do {
                let (document, version) = try await Self.readRTF(at: tab.fileURL)
                guard let self, !Task.isCancelled else { return }
                self.rtfLoadTasks.removeValue(forKey: id)
                guard let current = self.tabs.first(where: { $0.id == id }), current.kind == .rtf else { return }
                guard current.fileURL == tab.fileURL else {
                    self.loadRTF(current)
                    return
                }
                if replacing {
                    self.autosaveTasks.removeValue(forKey: id)?.cancel()
                    self.markdownDirtyTabs.remove(id)
                    self.documentConflicts.remove(id)
                    self.documentSaveErrors.removeValue(forKey: id)
                    self.documentLoadErrors.removeValue(forKey: id)
                    self.rtfDocuments[id] = self.markdownController(for: id).reloadingRTF(document)
                    self.showStatus("Reloaded “\(tab.title)” from disk")
                } else {
                    self.rtfDocuments[id] = document
                }
                self.documentVersions[id] = version
                self.scheduleDigestIfNeeded(for: id, url: tab.fileURL, version: version)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.rtfLoadTasks.removeValue(forKey: id)
                if self.rtfDocuments[id] == nil { self.documentLoadErrors[id] = error.localizedDescription }
                self.showStatus("Could not read \(tab.title). \(error.localizedDescription)", duration: 6)
            }
        }
    }

    func didEditRTF(_ document: RTFDocument, for id: UUID) {
        guard rtfDocuments[id] === document, document.readOnlyReason == nil else { return }
        // An edit during an external reload must keep the live document and its original disk version.
        rtfLoadTasks.removeValue(forKey: id)?.cancel()
        document.didEdit()
        documentEditCount += 1
        markdownDirtyTabs.insert(id)
        scheduleAutosave(id)
    }
}

extension WorkspaceSessionController {
    var canEditActiveRTF: Bool {
        guard let id = activeTab?.id, let doc = rtfDocuments[id] else { return false }
        return doc.readOnlyReason == nil
    }

    enum RTFAction { case bold, italic, underline, fonts, color }

    func formatRTF(_ action: RTFAction) {
        guard let tab = activeTab, tab.kind == .rtf,
              let view = markdownController(for: tab.id).textView,
              view.isRichText, view.isEditable else { return }
        view.window?.makeFirstResponder(view)
        let manager = NSFontManager.shared
        switch action {
        case .bold, .italic:
            let trait: NSFontTraitMask = action == .bold ? .boldFontMask : .italicFontMask
            let item = NSMenuItem()
            item.tag = Int(trait.rawValue)
            let previousTarget = manager.target
            manager.target = view
            defer { manager.target = previousTarget }
            let selection = view.selectedRange()
            let font = selection.length == 0
                ? view.typingAttributes[.font] as? NSFont
                : view.textStorage?.attribute(.font, at: selection.location, effectiveRange: nil) as? NSFont
            if let font, manager.traits(of: font).contains(trait) {
                manager.removeFontTrait(item)
            } else {
                manager.addFontTrait(item)
            }
        case .underline:
            view.underline(nil)
        case .fonts:
            manager.orderFrontFontPanel(nil)
        case .color:
            NSApp.orderFrontColorPanel(nil)
        }
    }
}
