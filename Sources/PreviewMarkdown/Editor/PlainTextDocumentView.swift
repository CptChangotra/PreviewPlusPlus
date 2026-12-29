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
    var onEditReadOnly: (() -> Void)?
    /// Code and data are left exactly as typed.
    var checksSpelling = true
    @Environment(\.documentTopInset) private var topInset
    @Environment(\.vimCursorColor) private var vimCursorColor
    @AppStorage("markdown.vim") private var vim = false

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

    func onEditReadOnly(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.onEditReadOnly = action
        return view
    }

    func checksSpelling(_ checks: Bool) -> Self {
        var view = self
        view.checksSpelling = checks
        return view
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
        scrollView.backgroundColor = MarkdownStyle.background

        context.coordinator.appearanceWave = SystemAppearanceWave(over: scrollView)

        let textView = PlainTextNSTextView()
        textView.isRichText = richDocument != nil
        textView.importsGraphics = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = checksSpelling && !isJSON
        textView.isContinuousSpellCheckingEnabled = checksSpelling && !isJSON
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.layoutManager?.delegate = textView
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.font = NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        textView.backgroundColor = MarkdownStyle.background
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
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            controller?.readingTextView = textView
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
        scrollView.setDocumentTopInset(topInset)
        context.coordinator.textView = textView
        applyVim(to: textView)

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
        scrollView.setDocumentTopInset(topInset)
        guard let textView = scrollView.documentView as? PlainTextNSTextView else { return }

        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }
        if isEditable || richDocument != nil {
            controller?.textView = textView
        }
        applyVim(to: textView)
        // The RTF buffer is the text view’s live storage. Reapplying syntax styling would erase its runs.
        if richDocument != nil { return }
        let currentIsDark = textView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let appearanceChanged = context.coordinator.lastIsDarkAppearance != currentIsDark
        let textChanged = !textView.string.utf16.elementsEqual(text.utf16)

        if textChanged {
            textView.keepingPlace {
                if let controller, textView.isEditable {
                    controller.replaceTextFromModel(in: textView, with: text)
                } else {
                    textView.string = text
                }
            } restyle: { _ in
                context.coordinator.applyStyling(to: textView)
            }
        } else if appearanceChanged || wasJSON != isJSON {
            context.coordinator.applyStyling(to: textView)
        }
    }

    private func applyVim(to textView: PlainTextNSTextView) {
        // A picture in picture has no controller, and only shows the text.
        textView.vimCursorColor = vimCursorColor ?? .controlAccentColor
        textView.setVim(vim && controller != nil)
        textView.vim?.onEditReadOnly = onEditReadOnly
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
        var appearanceWave: SystemAppearanceWave?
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

final class PlainTextNSTextView: VimTextView, @preconcurrency NSLayoutManagerDelegate {
    override var navigatesReadOnlyText: Bool { true }
    override var editorController: MarkdownEditorController? { (delegate as? PlainTextEditorView.Coordinator)?.parent.controller }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawBlockCursor()
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldUseTemporaryAttributes attributes: [NSAttributedString.Key: Any] = [:],
        forDrawingToScreen toScreen: Bool, atCharacterIndex index: Int, effectiveRange: NSRangePointer?
    ) -> [NSAttributedString.Key: Any]? {
        blockCursorAttributes(attributes, at: index, effectiveRange: effectiveRange)
    }

    override func setFrameSize(_ newSize: NSSize) {
        // NSTextView recenters on its caret when its width changes; text at the top stays there.
        let scroll = enclosingScrollView
        let wasAtTop = scroll.map { abs($0.contentView.bounds.minY - $0.topOrigin.y) < 1 } ?? false
        super.setFrameSize(newSize)
        if wasAtTop, let scroll, abs(scroll.contentView.bounds.minY - scroll.topOrigin.y) >= 1 {
            scroll.contentView.scroll(to: scroll.topOrigin)
        }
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
    private let isSource: Bool
    @ObservedObject public var controller: MarkdownEditorController
    public var onDocumentClick: (() -> Void)?

    @State private var showFormattedJSON = true

    public init(
        text: Binding<String>,
        isJSON: Bool,
        isSource: Bool = false,
        controller: MarkdownEditorController,
        onDocumentClick: (() -> Void)? = nil
    ) {
        self._text = text
        self.isJSON = isJSON
        self.isSource = isSource
        self.controller = controller
        self.onDocumentClick = onDocumentClick
    }

    public var body: some View {
        editor.overlay(alignment: .bottomTrailing) { VimModePill(controller: controller) }
    }

    @ViewBuilder private var editor: some View {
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

            PlainTextEditorView(
                text: displayingFormatted ? .constant(formattedText) : $text,
                isJSON: true,
                isEditable: !displayingFormatted,
                controller: controller,
                onDocumentClick: onDocumentClick
            )
            .onEditReadOnly { if displayingFormatted { editRaw() } }
            .id(displayingFormatted)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 8) {
                    jsonButton(
                        displayingFormatted ? "Raw" : "Formatted",
                        symbol: displayingFormatted ? "text.alignleft" : "list.bullet.indent",
                        help: displayingFormatted ? "Show and edit the file as written" : "Show the file neatly indented"
                    ) { showFormattedJSON = !displayingFormatted }
                    .disabled(!isValidJSON)

                    jsonButton("Format File", symbol: "curlybraces", help: "Format JSON file in place (⌘⌥⇧F)") {
                        applyFormatInPlace(formattedText)
                    }
                    .disabled(!isValidJSON || text == formattedText)

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 11)
                            .modifier(ToolbarGlassPill())
                            .help(errorMessage)
                    }
                }
                .padding(14)
            }
        } else {
            PlainTextEditorView(
                text: $text,
                isJSON: false,
                isEditable: true,
                controller: controller,
                onDocumentClick: onDocumentClick
            )
            .checksSpelling(!isSource)
        }
    }

    /// The indented text is only a picture of the file, so Vim's editing keys lead to the file as written.
    private func editRaw() {
        let window = controller.vimTextView?.window
        showFormattedJSON = false
        Task {
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(25))
                if let view = controller.textView, view.window != nil, view.window === window {
                    window?.makeFirstResponder(view)
                    return
                }
            }
        }
    }

    private func jsonButton(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 11)
                .modifier(ToolbarGlassPill())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(help)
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
