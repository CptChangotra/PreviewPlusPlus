import AppKit

/// A laid-out editor kept off screen after its tab is switched away.
///
/// Styling and laying out a long note takes hundreds of milliseconds, which made every return to a
/// tab stall. SwiftUI has no way to keep a representable's native view when its identity leaves the
/// tree, so the document's controller holds on to it. The scroll position, the folds and the rendered
/// math survive with it.
@MainActor
struct ParkedMarkdownEditor {
    let scrollView: NSScrollView
    let content: MarkdownSplitContentView
    let coordinator: MarkdownSplitEditorView.Coordinator
}

extension MarkdownEditorController {
    static let parkingLimit = 5
    private static let largestParkedLength = 1_000_000
    private struct WeakController { weak var value: MarkdownEditorController? }
    private static var recentlyParked: [WeakController] = []

    /// Returns false when the editor should be torn down instead.
    func park(_ editor: ParkedMarkdownEditor) -> Bool {
        let view = editor.content.textView
        guard textView === view, view.window != nil || view.superview != nil,
              let storage = view.textStorage, storage === documentStorage,
              storage.length <= Self.largestParkedLength else { return false }
        discardParkedEditor()
        view.breakUndoCoalescing()
        savedSelection = view.selectedRange()
        textView = nil
        parkedEditor = editor
        Self.recentlyParked.removeAll { $0.value == nil || $0.value === self }
        Self.recentlyParked.append(WeakController(value: self))
        while Self.recentlyParked.count > Self.parkingLimit {
            Self.recentlyParked.removeFirst().value?.discardParkedEditor()
        }
        return true
    }

    /// Hands back the parked editor, unless the document moved to different storage in the meantime.
    func takeParkedEditor() -> ParkedMarkdownEditor? {
        guard let parkedEditor else { return nil }
        guard textView == nil, let documentStorage,
              parkedEditor.content.textView.textStorage === documentStorage else {
            discardParkedEditor()
            return nil
        }
        self.parkedEditor = nil
        Self.recentlyParked.removeAll { $0.value === self }
        return parkedEditor
    }

    /// Lets go of the mounted and parked views, which call back into the window they were made in.
    /// Undo history and the selection stay, for the next view.
    public func releaseViews() {
        if let textView { detachEditor(textView) }
        discardParkedEditor()
    }

    func discardParkedEditor() {
        guard let editor = parkedEditor else { return }
        parkedEditor = nil
        Self.recentlyParked.removeAll { $0.value === self }
        if let layout = editor.content.textView.layoutManager {
            layout.textStorage?.removeLayoutManager(layout)
        }
        if textView == nil, !documentUndoManager.canUndo, !documentUndoManager.canRedo { documentStorage = nil }
    }
}
