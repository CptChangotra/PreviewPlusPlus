import AppKit
import PreviewCore
import SwiftUI
import NaturalLanguage

/// The title field has its own field editor, separate from the note's undo stack.
final class MarkdownTitleField: NSTextField, NSTextFieldDelegate {
    var rename: ((String) -> String?)? {
        didSet { isEditable = rename != nil }
    }
    private var original = ""
    private let error = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        isEditable = false
        delegate = self
        error.textColor = .systemRed
        error.font = .systemFont(ofSize: 11)
        error.isHidden = true
        setAccessibilityLabel("Document title")
    }

    required init?(coder: NSCoder) { nil }

    func controlTextDidBeginEditing(_ obj: Notification) { original = stringValue }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) {
            abortEditing()
            stringValue = original
        } else if command == #selector(NSResponder.insertNewline(_:)) {
            let name = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let invalid = name.isEmpty || name == "." || name == ".." || name.contains(where: { "/:\n\r\0".contains($0) })
            if let message = invalid ? "Enter a valid file name." : (name == original ? nil : rename?(name)) {
                error.stringValue = message
                error.frame = NSRect(x: frame.minX, y: frame.maxY, width: frame.width, height: 15)
                superview?.addSubview(error)
                error.isHidden = false
                return true
            }
            original = name
            abortEditing()
            stringValue = name
        } else { return false }
        error.removeFromSuperview()
        window?.makeFirstResponder(superview)
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        stringValue = original
        error.removeFromSuperview()
    }
}

struct MarkdownStatistics: Equatable, Sendable {
    let words: Int
    let characters: Int
    let selected: Int?

    init(text: String, selection: NSRange) {
        let ns = text as NSString
        let body = MarkdownFrontMatter.range(in: text)?.upperBound ?? 0
        let content = NSRange(location: body, length: ns.length - body)
        func count(_ range: NSRange) -> Int {
            guard range.length > 0 else { return 0 }
            let tokenizer = NLTokenizer(unit: .word)
            let string = ns.substring(with: range)
            tokenizer.string = string
            var total = 0
            tokenizer.enumerateTokens(in: string.startIndex..<string.endIndex) { _, _ in total += 1; return true }
            return total
        }
        words = count(content)
        characters = text.count
        selected = selection.length > 0 ? count(NSIntersectionRange(selection, content)) : nil
    }
}

enum MarkdownFrontMatter {
    static func range(in text: String) -> NSRange? {
        guard text.hasPrefix("---") else { return nil }
        let ns = text as NSString
        var position = 0
        while position < ns.length {
            let line = ns.lineRange(for: NSRange(location: position, length: 0))
            let marker = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if position == 0 && marker != "---" { return nil }
            if position > 0 && marker == "---" { return NSRange(location: 0, length: line.upperBound) }
            position = line.upperBound
        }
        return nil
    }
}

struct MarkdownStatusView: View {
    let text: String
    let controller: MarkdownEditorController
    let backlinks: Int?
    @State private var selection = NSRange()
    @State private var counts: MarkdownStatistics?
    @State private var vimMode: String?
    private struct Input: Equatable {
        var text: String
        var range: NSRange
    }

    var body: some View {
        HStack(spacing: 12) {
            if let vimMode { Text(vimMode).fontWeight(.semibold) }
            if let counts {
                if let selected = counts.selected {
                    Text("\(selected.formatted()) of \(counts.words.formatted()) words")
                } else {
                    Text("\(counts.words.formatted()) words")
                    Text("\(counts.characters.formatted()) characters")
                }
            }
            if let backlinks { Text("\(backlinks.formatted()) backlinks") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 11)
        .modifier(ToolbarGlassPill())
        .opacity(counts == nil && backlinks == nil && vimMode == nil ? 0 : 1)
        .help("\(((counts?.words ?? 0) + 199) / 200) min read")
        .onReceive(NotificationCenter.default.publisher(for: VimTextView.vimModeDidChange)) { note in
            if let view = note.object as? VimTextView, view === controller.textView { vimMode = view.vimModeName }
        }
        .onAppear { vimMode = (controller.textView as? VimTextView)?.vimModeName }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { note in
            if let view = note.object as? NSTextView, view === controller.textView { selection = view.selectedRange() }
        }
        .task(id: Input(text: text, range: selection)) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let range = selection
            let result = await Task.detached(priority: .utility) { [text] in
                MarkdownStatistics(text: text, selection: range)
            }.value
            if !Task.isCancelled { counts = result }
        }
    }
}

/// Vim's mode for plain text, RTF and JSON files, which have no status bar of their own.
public struct VimModePill: View {
    let controller: MarkdownEditorController
    @State private var mode: String?

    public init(controller: MarkdownEditorController) { self.controller = controller }

    public var body: some View {
        Text(mode ?? "")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 11)
            .modifier(ToolbarGlassPill())
            .opacity(mode == nil ? 0 : 1)
            .padding(.vertical, 14)
            // Clear of the scroll bar, which can always be visible.
            .padding(.trailing, 28)
            .allowsHitTesting(false)
            .onReceive(NotificationCenter.default.publisher(for: VimTextView.vimModeDidChange)) { note in
                if let view = note.object as? VimTextView, view === controller.vimTextView { mode = view.vimModeName }
            }
            .onAppear { mode = controller.vimTextView?.vimModeName }
    }
}

extension MarkdownFrontMatter {
    // Limit presentation to simple metadata. Preserve unsupported YAML as editable source.
    static func rows(_ source: String) -> [(String, String)]? {
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var rows: [(String, String)] = []
        for line in lines.dropFirst() {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value == "---" { return rows }
            if value.isEmpty || value.hasPrefix("#") { continue }
            if value.hasPrefix("- "), !rows.isEmpty {
                let last = rows.removeLast()
                rows.append((last.0, last.1 + (last.1.isEmpty ? "" : ", ") + value.dropFirst(2)))
                continue
            }
            guard let colon = value.firstIndex(of: ":"), colon != value.startIndex else { return nil }
            let field = value[value.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if field.hasPrefix("[") && !field.hasSuffix("]") { return nil }
            if field.hasPrefix("{") && !field.hasSuffix("}") { return nil }
            rows.append((String(value[..<colon]), field))
        }
        return nil
    }

    static func html(_ source: String, expanded: Bool) -> String {
        let renderer = MarkdownHTMLRenderer()
        guard let rows = rows(source) else { return "<pre>\(renderer.escapeHTML(source))</pre>" }
        let body = rows.map { "<tr><th>\(renderer.escapeHTML($0.0))</th><td>\(renderer.escapeHTML($0.1))</td></tr>" }.joined()
        return "<details\(expanded ? " open" : "")><summary>Properties</summary><table>\(body)</table></details>"
    }
}
