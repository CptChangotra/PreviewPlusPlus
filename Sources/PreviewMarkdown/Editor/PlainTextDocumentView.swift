import AppKit
import PreviewCore
import SwiftUI

/// Pure-Foundation JSON formatter using `JSONSerialization` for pretty-printing.
public enum JSONDocumentFormatter {
    public static func prettyPrint(_ text: String) -> Result<String, Error> {
        let data = Data(text.utf8)
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            let formatted: Data
            if JSONSerialization.isValidJSONObject(object) {
                formatted = try JSONSerialization.data(
                    withJSONObject: object,
                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                )
            } else {
                // Scalar top-level JSON values (e.g., string, number, bool, null)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return .success(trimmed)
            }
            guard let string = String(data: formatted, encoding: .utf8) else {
                return .failure(CocoaError(.fileReadInapplicableStringEncoding))
            }
            return .success(string)
        } catch {
            return .failure(error)
        }
    }
}

/// Native text editor backed by `NSTextView` with optional `CodeSyntaxHighlighter` JSON coloring.
public struct PlainTextEditorView: NSViewRepresentable {
    @Binding public var text: String
    private var richDocument: RTFDocument?
    private var onRichTextChange: (() -> Void)?
    public var isJSON: Bool
    public var isEditable: Bool
    public var controller: MarkdownEditorController?
    public var onDocumentClick: (() -> Void)?

    public init(
        text: Binding<String>,
        isJSON: Bool,
        isEditable: Bool = true,
        controller: MarkdownEditorController? = nil,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.isJSON = isJSON
        self.isEditable = isEditable
        self.controller = controller
        self.onDocumentClick = onDocumentClick
    }

    public init(
        richDocument: RTFDocument, controller: MarkdownEditorController,
        onChange: @escaping () -> Void, onDocumentClick: (() -> Void)? = nil
    ) {
        self.init(text: .constant(""), isJSON: false, isEditable: richDocument.readOnlyReason == nil,
                  controller: controller, onDocumentClick: onDocumentClick)
        self.richDocument = richDocument
        self.onRichTextChange = onChange
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        context.coordinator.clickMonitor = DocumentClickMonitor(view: scrollView, onClick: onDocumentClick)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor

        let textView = PlainTextNSTextView()
        textView.isRichText = richDocument != nil
        textView.importsGraphics = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = !isJSON
        textView.isContinuousSpellCheckingEnabled = !isJSON
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.font = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        textView.backgroundColor = NSColor.textBackgroundColor
        textView.insertionPointColor = NSColor.controlAccentColor
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true

        if let controller, isEditable || richDocument != nil {
            textView.isolatedUndoManager = controller.documentUndoManager
            controller.attachEditor(textView, text: text, richStorage: richDocument?.storage)
        } else {
            textView.string = text
        }
        if let richDocument {
            textView.usesFontPanel = true
            textView.usesAdaptiveColorMappingForDarkAppearance = true
            if richDocument.storage.length == 0 {
                textView.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.textColor]
            }
        } else {
            context.coordinator.applyStyling(to: textView)
        }
        textView.delegate = context.coordinator
        scrollView.documentView = textView
        context.coordinator.textView = textView

        if isEditable || richDocument != nil {
            controller?.editorDidMount()
            context.coordinator.observeUndoManager(textView.isolatedUndoManager)
        }
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let wasJSON = context.coordinator.parent.isJSON
        context.coordinator.parent = self
        context.coordinator.clickMonitor?.onClick = onDocumentClick
        guard let textView = scrollView.documentView as? NSTextView else { return }

        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }
        if isEditable || richDocument != nil {
            controller?.textView = textView
        }
        // The RTF buffer is the text view’s live storage. Reapplying syntax styling would erase its runs.
        if richDocument != nil { return }
        let currentIsDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearanceChanged = context.coordinator.lastIsDarkAppearance != currentIsDark
        let textChanged = !textView.string.utf16.elementsEqual(text.utf16)

        if textChanged {
            let selected = textView.selectedRange()
            if let controller, textView.isEditable {
                controller.replaceTextFromModel(in: textView, with: text)
            } else {
                textView.string = text
            }
            context.coordinator.applyStyling(to: textView)
            let clamped = min(selected.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clamped, length: 0))
        } else if appearanceChanged || wasJSON != isJSON {
            context.coordinator.applyStyling(to: textView)
        }
    }

    public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.tearDown(scrollView: scrollView)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainTextEditorView
        var clickMonitor: DocumentClickMonitor?
        weak var textView: NSTextView?
        var lastIsDarkAppearance: Bool?
        nonisolated(unsafe) private var undoObservers: [NSObjectProtocol] = []

        init(parent: PlainTextEditorView) {
            self.parent = parent
        }

        deinit {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
        }

        func observeUndoManager(_ manager: UndoManager) {
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            let names: [Notification.Name] = [
                .NSUndoManagerDidOpenUndoGroup,
                .NSUndoManagerDidCloseUndoGroup,
                .NSUndoManagerDidUndoChange,
                .NSUndoManagerDidRedoChange
            ]
            for name in names {
                let token = NotificationCenter.default.addObserver(
                    forName: name,
                    object: manager,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.parent.controller?.onUndoStateChanged?()
                    }
                }
                undoObservers.append(token)
            }
        }

        func tearDown(scrollView: NSScrollView) {
            clickMonitor = nil
            for token in undoObservers {
                NotificationCenter.default.removeObserver(token)
            }
            undoObservers.removeAll()
            textView?.delegate = nil
            if let textView, parent.isEditable || parent.richDocument != nil {
                parent.controller?.detachEditor(textView)
            }
        }

        public func textDidEndEditing(_ notification: Notification) {
            if parent.isEditable {
                parent.controller?.onEditingEnded?()
            }
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView, parent.isEditable else { return }
            if let onChange = parent.onRichTextChange {
                onChange()
                parent.controller?.onUndoStateChanged?()
                return
            }
            let updated = textView.string
            if !parent.text.utf16.elementsEqual(updated.utf16) {
                parent.text = updated
            }
            applyStyling(to: textView)
            parent.controller?.onUndoStateChanged?()
        }

        func applyStyling(to view: NSTextView) {
            guard let storage = view.textStorage else { return }
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            lastIsDarkAppearance = isDark
            let fullRange = NSRange(location: 0, length: storage.length)
            guard fullRange.length > 0 else { return }

            let baseFont = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineHeightMultiple = parent.isJSON ? 1.32 : 1.4

            storage.beginEditing()
            storage.setAttributes([
                .font: baseFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraphStyle
            ], range: fullRange)

            if parent.isJSON, storage.length <= 200_000 {
                let tokens = CodeSyntaxHighlighter.tokenize(storage.string, language: "json")
                for token in tokens {
                    guard NSMaxRange(token.range) <= storage.length else { continue }
                    let color = CodeSyntaxHighlighter.nsColor(for: token.kind, isDarkAppearance: isDark)
                    storage.addAttribute(.foregroundColor, value: color, range: token.range)
                }
            }
            storage.endEditing()
        }
    }
}

final class PlainTextNSTextView: NSTextView {
    var isolatedUndoManager = UndoManager()
    override var undoManager: UndoManager? { isolatedUndoManager }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let maxLineWidth: CGFloat = 760
        let targetInsetX = max(28, floor((newSize.width - maxLineWidth) / 2))
        if abs(textContainerInset.width - targetInsetX) > 1 {
            textContainerInset.width = targetInsetX
        }
    }
}

/// Workspace view for `.txt` and `.json` files.
/// JSON files default to a read-only pretty-printed + syntax-highlighted view without mutating the file on disk,
/// with a one-click Raw/Formatted toggle and in-place Format action (`⌘⌥⇧F`).
public struct PlainTextWorkspaceView: View {
    @Binding public var text: String
    public let isJSON: Bool
    @ObservedObject public var controller: MarkdownEditorController
    public var onDocumentClick: (() -> Void)?

    @State private var showFormattedJSON = true

    public init(
        text: Binding<String>,
        isJSON: Bool,
        controller: MarkdownEditorController,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.isJSON = isJSON
        self.controller = controller
        self.onDocumentClick = onDocumentClick
    }

    public var body: some View {
        if isJSON {
            let formattedResult = JSONDocumentFormatter.prettyPrint(text)
            let isValidJSON: Bool = {
                if case .success = formattedResult { return true }
                return false
            }()
            let formattedText: String = {
                if case .success(let value) = formattedResult { return value }
                return text
            }()
            let errorMessage: String? = {
                if case .failure(let error) = formattedResult { return error.localizedDescription }
                return nil
            }()
            let displayingFormatted = showFormattedJSON && isValidJSON

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Picker("View", selection: $showFormattedJSON) {
                        Text("Formatted").tag(true)
                        Text("Raw").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                    .disabled(!isValidJSON)

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer()

                    Button {
                        applyFormatInPlace(formattedText)
                    } label: {
                        Label("Format", systemImage: "curlybraces")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                    .disabled(!isValidJSON || text == formattedText)
                    .help("Format JSON file in place (⌘⌥⇧F)")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                Divider().opacity(0.45)

                PlainTextEditorView(
                    text: displayingFormatted ? .constant(formattedText) : $text,
                    isJSON: true,
                    isEditable: !displayingFormatted,
                    controller: controller,
                    onDocumentClick: onDocumentClick
                )
                .id(displayingFormatted)
            }
        } else {
            PlainTextEditorView(
                text: $text,
                isJSON: false,
                isEditable: true,
                controller: controller,
                onDocumentClick: onDocumentClick
            )
        }
    }

    private func applyFormatInPlace(_ formatted: String) {
        if let tv = controller.textView, tv.isEditable {
            let fullRange = NSRange(location: 0, length: (tv.string as NSString).length)
            if tv.shouldChangeText(in: fullRange, replacementString: formatted) {
                tv.replaceCharacters(in: fullRange, with: formatted)
                tv.didChangeText()
            }
        }
        text = formatted
    }
}
