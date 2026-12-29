import AppKit
import PreviewCore

extension MarkdownEditorController {
    func attachEditor(_ view: NSTextView, text: String, richStorage: NSTextStorage? = nil) {
        if let storage = richStorage ?? documentStorage, let layoutManager = view.layoutManager {
            if let existing = layoutManager.textStorage, existing !== storage {
                existing.removeLayoutManager(layoutManager)
            }
            if !storage.layoutManagers.contains(layoutManager) {
                storage.addLayoutManager(layoutManager)
            }
        }
        if richStorage == nil, !view.string.utf16.elementsEqual(text.utf16) {
            if documentStorage == nil {
                view.string = text
                // AppKit leaves the caret behind the last character.
                view.setSelectedRange(NSRange(location: 0, length: 0))
            } else {
                replaceTextFromModel(in: view, with: text)
            }
        }
        documentStorage = view.textStorage
        textView = view
        if let savedSelection {
            view.setSelectedRange(clampedRange(savedSelection, in: view.string.utf16.count))
            self.savedSelection = nil
        }
    }

    func resumeEditor(_ view: NSTextView) {
        textView = view
        if let savedSelection {
            let range = clampedRange(savedSelection, in: view.string.utf16.count)
            if view.selectedRange() != range { view.setSelectedRange(range) }
            self.savedSelection = nil
        }
    }

    func detachEditor(_ view: NSTextView) {
        view.breakUndoCoalescing()
        if textView === view {
            savedSelection = view.selectedRange()
            textView = nil
            if !documentUndoManager.canUndo && !documentUndoManager.canRedo { documentStorage = nil }
        }
        // Detach only this view's layout manager. Calling replaceTextStorage(NSTextStorage())
        // would swap out the storage for any other view already attached during a SwiftUI transition
        // (e.g. Edit <-> Split), wiping the newly mounted editor empty.
        if let layoutManager = view.layoutManager {
            layoutManager.textStorage?.removeLayoutManager(layoutManager)
        }
    }

    // Preview-only formatting, image drops and disk reloads also need to sit in
    // the same history, even when there is no editor mounted to register the edit.
    public func recordDetachedEdit(from old: String, to new: String) {
        guard textView == nil, !documentUndoManager.isUndoing, !documentUndoManager.isRedoing else { return }
        if let documentStorage, documentStorage.string.utf16.elementsEqual(new.utf16) { return }
        guard !old.utf16.elementsEqual(new.utf16) else { return }
        let temporary = MarkdownNSTextView()
        temporary.isolatedUndoManager = documentUndoManager
        temporary.isRichText = false
        temporary.allowsUndo = true
        attachEditor(temporary, text: old)
        replaceTextFromModel(in: temporary, with: new)
        detachEditor(temporary)
        onUndoStateChanged?()
    }

    public func reloadingRTF(_ document: RTFDocument) -> RTFDocument {
        guard document.readOnlyReason == nil, let documentStorage, canUndo || canRedo else {
            resetUndoHistory()
            return document
        }
        if !documentStorage.isEqual(to: document.storage) {
            if let textView {
                textView.keepingPlace { replaceTextFromModel(in: textView, with: document.storage) }
            } else {
                let temporary = PlainTextNSTextView()
                temporary.isolatedUndoManager = documentUndoManager
                temporary.isRichText = true
                temporary.allowsUndo = true
                attachEditor(temporary, text: "", richStorage: documentStorage)
                replaceTextFromModel(in: temporary, with: document.storage)
                detachEditor(temporary)
            }
        }
        return RTFDocument(storage: documentStorage, metadataFrom: document)
    }

    func replaceTextFromModel(in editor: NSTextView, with new: Any) {
        // The binding already contains the new text. Avoid re-entering the
        // change delegate or applying auto-pairs to programmatic replacements.
        let delegate = editor.delegate
        editor.delegate = nil
        defer { editor.delegate = delegate }
        editor.breakUndoCoalescing()
        let range = NSRange(location: 0, length: editor.string.utf16.count)
        editor.insertText(new, replacementRange: range)
        editor.breakUndoCoalescing()
    }

    private var activeUndoManager: UndoManager {
        textView?.undoManager ?? (documentStorage == nil ? fallbackUndoManager : documentUndoManager)
    }

    public var canUndo: Bool {
        textView?.isEditable != false && activeUndoManager.canUndo
    }

    public var canRedo: Bool {
        textView?.isEditable != false && activeUndoManager.canRedo
    }

    public func undo() {
        guard canUndo else { return }
        activeUndoManager.undo()
        didChangeHistory()
    }

    public func redo() {
        guard canRedo else { return }
        activeUndoManager.redo()
        didChangeHistory()
    }

    private func didChangeHistory() {
        if textView == nil, let documentStorage { onDetachedEdit?(documentStorage.string) }
        onUndoStateChanged?()
    }

    public func resetUndoHistory() {
        textView?.breakUndoCoalescing()
        activeUndoManager.removeAllActions()
        discardParkedEditor()
        documentStorage = nil
        savedSelection = nil
        pendingCodeBlock = false
        onUndoStateChanged?()
    }
}
