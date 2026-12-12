import AppKit
import PDFKit
import SwiftUI

extension InteractivePDFView {
    func editStickyNote(_ annotation: PDFAnnotation? = nil, at point: CGPoint, on page: PDFPage) {
        guard let parent = coordinator?.parent, let document, !document.isEncrypted else { return }
        stickyNotePopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: StickyNoteEditor(
            initialText: annotation?.contents ?? "",
            tint: Color(nsColor: annotation?.color ?? parent.inkColor),
            onCancel: { [weak popover] in popover?.close() },
            onDone: { [weak self, weak popover] text in
                guard let self, let parent = coordinator?.parent else { return }
                if let annotation {
                    parent.onStickyNoteEdited?(annotation, text)
                } else {
                    parent.onStickyNoteRequested?(point, document.index(for: page), text)
                }
                popover?.close()
            }
        ))
        stickyNotePopover = popover
        let anchor = convert(point, from: page)
        popover.show(relativeTo: CGRect(x: anchor.x - 3, y: anchor.y - 3, width: 6, height: 6), of: self, preferredEdge: .maxX)
    }
}

private struct StickyNoteEditor: View {
    @State private var text: String
    @FocusState private var isFocused: Bool
    let tint: Color
    var onCancel: () -> Void
    var onDone: (String) -> Void

    init(initialText: String, tint: Color, onCancel: @escaping () -> Void, onDone: @escaping (String) -> Void) {
        _text = State(initialValue: initialText)
        self.tint = tint
        self.onCancel = onCancel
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
            HStack {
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
