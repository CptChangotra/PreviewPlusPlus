import AppKit
import PDFKit
import SwiftUI

@MainActor
final class StickyNotePopoverController: NSObject, NSPopoverDelegate {
    var currentText: String
    let annotation: PDFAnnotation?
    let point: CGPoint
    let page: PDFPage
    var didExplicitlyFinish = false
    var onCommit: (String) -> Void
    var onClosed: (NSEvent?) -> Void

    init(
        initialText: String,
        annotation: PDFAnnotation?,
        point: CGPoint,
        page: PDFPage,
        onCommit: @escaping (String) -> Void,
        onClosed: @escaping (NSEvent?) -> Void
    ) {
        self.currentText = initialText
        self.annotation = annotation
        self.point = point
        self.page = page
        self.onCommit = onCommit
        self.onClosed = onClosed
    }

    func popoverWillClose(_ notification: Notification) {
        if !didExplicitlyFinish {
            if !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onCommit(currentText)
            }
            let closingEvent = NSApp != nil ? NSApp.currentEvent : nil
            onClosed(closingEvent)
        } else {
            onClosed(nil)
        }
    }
}

extension InteractivePDFView {
    func editStickyNote(_ annotation: PDFAnnotation? = nil, at point: CGPoint, on page: PDFPage) {
        guard let parent = coordinator?.parent, document != nil, !isReadOnlyPDF, window != nil else { return }
        dismissStickyNotePopover(commit: false)

        let popover = NSPopover()
        popover.behavior = .transient

        let commitBlock: (String) -> Void = { [weak self] text in
            guard let self, let parent = coordinator?.parent else { return }
            if let annotation {
                parent.onStickyNoteEdited?(annotation, text)
            } else {
                let idx = self.document?.index(for: page) ?? NSNotFound
                if idx != NSNotFound {
                    parent.onStickyNoteRequested?(point, idx, text)
                }
            }
        }

        let controller = StickyNotePopoverController(
            initialText: annotation?.contents ?? "",
            annotation: annotation,
            point: point,
            page: page,
            onCommit: commitBlock,
            onClosed: { [weak self, weak popover] event in
                guard let self else { return }
                if let event {
                    self.lastStickyNotePopoverCloseEventNumber = event.eventNumber
                    self.lastStickyNotePopoverCloseUptime = ProcessInfo.processInfo.systemUptime
                }
                if self.stickyNotePopover === popover {
                    self.stickyNotePopover = nil
                    self.stickyNotePopoverController = nil
                }
            }
        )
        popover.delegate = controller

        let onDelete: (() -> Void)? = annotation.map { target in
            { [weak self, weak popover, weak controller] in
                controller?.didExplicitlyFinish = true
                if self?.selectedStickyNote === target {
                    self?.selectedStickyNote = nil
                }
                self?.coordinator?.parent.onStickyNoteDeleted?(target)
                self?.coordinator?.updatePageOverlays()
                popover?.close()
            }
        }

        popover.contentViewController = NSHostingController(rootView: StickyNoteEditor(
            initialText: annotation?.contents ?? "",
            tint: Color(nsColor: annotation?.color ?? parent.inkColor),
            onTextChanged: { [weak controller] newText in
                controller?.currentText = newText
            },
            onCancel: { [weak popover, weak controller] in
                controller?.didExplicitlyFinish = true
                popover?.close()
            },
            onDelete: onDelete,
            onDone: { [weak popover, weak controller] text in
                controller?.didExplicitlyFinish = true
                commitBlock(text)
                popover?.close()
            }
        ))

        stickyNotePopoverController = controller
        stickyNotePopover = popover
        let anchor = convert(point, from: page)
        popover.show(relativeTo: CGRect(x: anchor.x - 3, y: anchor.y - 3, width: 6, height: 6), of: self, preferredEdge: .maxX)
    }

    // MARK: - Hit Testing & Selection

    func hitStickyNote(atViewPoint viewPoint: CGPoint) -> (annotation: PDFAnnotation, page: PDFPage)? {
        guard let page = page(for: viewPoint, nearest: false) else { return nil }
        let pagePoint = convert(viewPoint, to: page)
        guard let note = hitStickyNote(atPagePoint: pagePoint, on: page) else { return nil }
        return (note, page)
    }

    func hitStickyNote(atPagePoint pagePoint: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first { annotation in
            annotation.type == "Text" && annotation.bounds.insetBy(dx: -4, dy: -4).contains(pagePoint)
        }
    }

    func selectStickyNote(_ annotation: PDFAnnotation?) {
        if let annotation {
            guard annotation.type == "Text", annotation.page?.document === document else { return }
            if selectedStickyNote !== annotation {
                selectedStickyNote = annotation
            }
            if coordinator?.parent.selectedTextBoxes.isEmpty == false {
                coordinator?.parent.onTextBoxSelectionChanged?(nil, false)
            }
            if coordinator?.parent.selectedImageAnnotation != nil {
                coordinator?.parent.onImageObjectSelected?(nil)
            }
            coordinator?.updatePageOverlays()
        } else if selectedStickyNote != nil {
            selectedStickyNote = nil
            coordinator?.updatePageOverlays()
        }
    }

    func dismissStickyNotePopover(commit: Bool) {
        guard let popover = stickyNotePopover else { return }
        if let controller = stickyNotePopoverController {
            controller.didExplicitlyFinish = true
            if commit, !controller.currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                controller.onCommit(controller.currentText)
            }
        }
        popover.close()
        stickyNotePopover = nil
        stickyNotePopoverController = nil
    }

    func wasStickyNotePopoverJustDismissed(by event: NSEvent) -> Bool {
        if stickyNotePopover?.isShown == true {
            return true
        }
        let withinGrace = (ProcessInfo.processInfo.systemUptime - lastStickyNotePopoverCloseUptime) < 0.12
        let matchesEvent = lastStickyNotePopoverCloseEventNumber != nil && lastStickyNotePopoverCloseEventNumber == event.eventNumber
        if matchesEvent || withinGrace {
            lastStickyNotePopoverCloseEventNumber = nil
            lastStickyNotePopoverCloseUptime = 0
            return true
        }
        return false
    }

    /// Handles a click while a sticky note is selected. Returns true if the click only deselects (never spawns a new sticky note).
    public func dismissStickyNoteSelectionOnClick(_ event: NSEvent) -> Bool {
        let viewPoint = convert(event.locationInWindow, from: nil)
        var canPlaceStickyNote = false
        if let page = page(for: viewPoint, nearest: false) {
            let pagePoint = convert(viewPoint, to: page)
            if let note = hitStickyNote(atPagePoint: pagePoint, on: page) {
                let isSelected = note === selectedStickyNote
                let canSelect = event.type == .leftMouseDown && [.browse, .stickyNote].contains(interactionMode)
                if isSelected || canSelect {
                    return false
                }
            }
            let hitMovable = PDFDocumentEngine.movableAnnotation(at: pagePoint, on: page)
            canPlaceStickyNote = hitMovable == nil && page.bounds(for: displayBox).contains(pagePoint)
        }
        selectStickyNote(nil)
        return event.type == .leftMouseDown && interactionMode == .stickyNote && canPlaceStickyNote
    }

    // MARK: - Keyboard Handling

    func handleStickyNoteKeyDown(_ event: NSEvent) -> Bool {
        guard [.browse, .stickyNote].contains(interactionMode),
              !isReadOnlyPDF,
              let note = selectedStickyNote,
              let page = note.page,
              page.document === document,
              stickyNotePopover?.isShown != true,
              inlineTextEditor == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }

        if event.keyCode == 51 || event.keyCode == 117 {
            selectedStickyNote = nil
            coordinator?.parent.onStickyNoteDeleted?(note)
            coordinator?.updatePageOverlays()
            return true
        }

        let distance: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta: CGPoint
        switch event.keyCode {
        case 123: delta = CGPoint(x: -distance, y: 0)
        case 124: delta = CGPoint(x: distance, y: 0)
        case 125: delta = CGPoint(x: 0, y: -distance)
        case 126: delta = CGPoint(x: 0, y: distance)
        default:
            return false
        }

        let oldBounds = note.bounds
        let originView = convert(oldBounds.origin, from: page)
        let movedOrigin = convert(
            CGPoint(x: originView.x + delta.x * scaleFactor, y: originView.y + delta.y * scaleFactor),
            to: page
        )
        let pageBounds = page.bounds(for: displayBox)
        let newBounds = PDFDocumentEngine.clampedBounds(for: oldBounds.size, origin: movedOrigin, inside: pageBounds)
        guard newBounds != oldBounds else { return true }

        note.bounds = newBounds
        let pageIndex = document?.index(for: page) ?? 0
        coordinator?.parent.onAnnotationMoved?(note, pageIndex, oldBounds, pageIndex, newBounds)
        annotationsChanged(on: page)
        invalidateAnnotationDirtyRect(previousBounds: oldBounds, currentBounds: newBounds, on: page)
        coordinator?.updatePageOverlays()
        return true
    }

    // MARK: - Context Menu

    func makeStickyNoteContextMenu(for note: PDFAnnotation, on page: PDFPage) -> NSMenu {
        selectStickyNote(note)
        let menu = NSMenu()
        if !isReadOnlyPDF {
            let editItem = menu.addItem(withTitle: "Edit Sticky Note", action: #selector(editContextMenuStickyNote(_:)), keyEquivalent: "")
            editItem.target = self
            let deleteItem = menu.addItem(withTitle: "Delete Sticky Note", action: #selector(deleteContextMenuStickyNote(_:)), keyEquivalent: "")
            deleteItem.target = self
        }
        if coordinator?.parent.onFitPage != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let width = menu.addItem(withTitle: "Fit Page to Width", action: #selector(fitContextMenuWidth), keyEquivalent: "")
            width.target = self
            let height = menu.addItem(withTitle: "Fit Page to Height", action: #selector(fitContextMenuHeight), keyEquivalent: "")
            height.target = self
        }
        return menu
    }

    func validateStickyNoteMenuItem(_ item: NSMenuItem) -> Bool? {
        guard let action = item.action else { return nil }
        switch action {
        case #selector(editContextMenuStickyNote(_:)), #selector(deleteContextMenuStickyNote(_:)):
            return !isReadOnlyPDF && selectedStickyNote != nil
        default:
            return nil
        }
    }

    @objc func editContextMenuStickyNote(_ sender: Any?) {
        guard let note = selectedStickyNote, let page = note.page, page.document === document else { return }
        editStickyNote(note, at: CGPoint(x: note.bounds.midX, y: note.bounds.midY), on: page)
    }

    @objc func deleteContextMenuStickyNote(_ sender: Any?) {
        guard let note = selectedStickyNote else { return }
        selectedStickyNote = nil
        coordinator?.parent.onStickyNoteDeleted?(note)
        coordinator?.updatePageOverlays()
    }
}

private struct StickyNoteEditor: View {
    @State private var text: String
    @FocusState private var isFocused: Bool
    let tint: Color
    var onTextChanged: (String) -> Void
    var onCancel: () -> Void
    var onDelete: (() -> Void)?
    var onDone: (String) -> Void

    init(
        initialText: String,
        tint: Color,
        onTextChanged: @escaping (String) -> Void,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil,
        onDone: @escaping (String) -> Void
    ) {
        _text = State(initialValue: initialText)
        self.tint = tint
        self.onTextChanged = onTextChanged
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sticky Note").font(.headline)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 95)
                .background(tint.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .focused($isFocused)
                .accessibilityLabel("Sticky Note Text")
                .onChange(of: text) { _, newValue in
                    onTextChanged(newValue)
                }
            HStack {
                if let onDelete {
                    Button("Delete", role: .destructive, action: onDelete)
                }
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Done") { onDone(text) }.keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 290)
        .onAppear { isFocused = true }
    }
}
