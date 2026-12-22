import AppKit
import SwiftUI

extension EnvironmentValues {
    /// Vim's cursor in the text editors. Nil uses the system accent.
    @Entry public var vimCursorColor: NSColor?
}

/// A text view that can carry Vim's modes, shared by the Markdown editor and the plain text, RTF and JSON one.
public class VimTextView: NSTextView {
    static let vimModeDidChange = Notification.Name("PreviewPlusPlus.VimModeDidChange")

    var isolatedUndoManager = UndoManager()
    public override var undoManager: UndoManager? { isolatedUndoManager }

    var vim: VimKeys?
    var cursorBlink: CursorBlink?
    var vimCursorColor = NSColor.controlAccentColor {
        didSet {
            guard oldValue != vimCursorColor, vim != nil else { return }
            updateInsertionPointColor()
            needsDisplay = true
        }
    }
    /// Whether the cursor still moves, selects and copies while the text can't be edited.
    var navigatesReadOnlyText: Bool { false }
    var editorController: MarkdownEditorController? { nil }

    public override var isEditable: Bool { didSet { if oldValue != isEditable, vim != nil { vimModeChanged() } } }

    var hasVimCommands: Bool { vim != nil && (isEditable || navigatesReadOnlyText) }

    /// Nothing can be typed in Markdown's Read Only, so it has no mode.
    var vimModeName: String? { hasVimCommands ? vim?.mode.rawValue : nil }

    func setVim(_ isOn: Bool) {
        guard isOn != (vim != nil) else { return }
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
        if isOn {
            let keys = VimKeys(view: self)
            keys.onModeChange = { [weak self] _ in self?.vimModeChanged() }
            keys.onFind = { [weak self] in self?.editorController?.onFindRequest?($0) }
            keys.onFindStep = { [weak self] in self?.editorController?.onFindStep?($0) }
            keys.insertEnd = { [weak self] in self?.endOfInsertion(from: $0, to: $1) ?? $1 }
            vim = keys
            for name in names {
                NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged), name: name, object: nil)
            }
        } else {
            vim = nil
            for name in names { NotificationCenter.default.removeObserver(self, name: name, object: nil) }
        }
        vimModeChanged()
    }

    /// Markdown completes equations behind the caret.
    func endOfInsertion(from start: Int, to end: Int) -> Int { end }

    func vimModeChanged() {
        updateInsertionPointColor()
        NotificationCenter.default.post(name: Self.vimModeDidChange, object: self)
        updateCursorBlink()
        needsDisplay = true
    }

    private func updateInsertionPointColor() {
        insertionPointColor = vim == nil ? .controlAccentColor : vim?.mode == .insert ? vimCursorColor : .clear
    }

    /// Blinks only while keys would go here, so nothing runs in the background.
    func updateCursorBlink() {
        guard vim?.blockCursor != nil, hasVimCommands, let window, window.isKeyWindow, window.firstResponder === self else {
            cursorBlink?.stop()
            return
        }
        if cursorBlink == nil {
            cursorBlink = CursorBlink { [weak self] in
                guard let self else { return }
                setNeedsDisplay(visibleRect)
            }
        }
        cursorBlink?.restart()
    }

    @objc private func windowKeyChanged(_ note: Notification) {
        guard vim != nil, note.object as? NSWindow === window else { return }
        updateCursorBlink()
        needsDisplay = true
    }

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // The block cursor lies outside what TextKit redraws for a selection.
        guard vim != nil else { return }
        updateCursorBlink()
        setNeedsDisplay(visibleRect)
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        // The window names its new first responder only after this returns.
        if vim != nil { DispatchQueue.main.async { [weak self] in self?.updateCursorBlink() } }
        needsDisplay = needsDisplay || vim != nil
        return accepted
    }

    public override func resignFirstResponder() -> Bool {
        cursorBlink?.stop()
        needsDisplay = needsDisplay || vim != nil
        return super.resignFirstResponder()
    }

    public override func keyDown(with event: NSEvent) {
        if hasVimCommands, let vim, vim.handle(event) { return }
        super.keyDown(with: event)
    }

    private var hasKeyFocus: Bool { window?.firstResponder === self && window?.isKeyWindow == true }

    /// Draws the letter inside the solid block in black, which reads on every workspace color. White text in dark mode would not.
    func blockCursorAttributes(
        _ attributes: [NSAttributedString.Key: Any], at index: Int, effectiveRange: NSRangePointer?
    ) -> [NSAttributedString.Key: Any] {
        let text = string as NSString
        guard let cursor = vim?.blockCursor, hasVimCommands, hasKeyFocus, cursorBlink?.isShown != false, cursor < text.length else { return attributes }
        let letter = text.rangeOfComposedCharacterSequence(at: cursor)
        if NSLocationInRange(index, letter) {
            effectiveRange?.pointee = letter
            return attributes.merging([.foregroundColor: NSColor.black]) { $1 }
        }
        // End the surrounding run at the letter, so it is asked about on its own.
        if let run = effectiveRange?.pointee, NSIntersectionRange(run, letter).length > 0 {
            effectiveRange?.pointee = index < letter.location
                ? NSRange(location: run.location, length: letter.location - run.location)
                : NSRange(location: letter.upperBound, length: run.upperBound - letter.upperBound)
        }
        return attributes
    }

    /// Vim's block cursor. AppKit's caret is a thin indicator view with no block style.
    func drawBlockCursor() {
        guard let index = vim?.blockCursor, hasVimCommands, let layout = layoutManager, let container = textContainer else { return }
        let length = (string as NSString).length
        var rect: NSRect
        if index < length {
            let range = (string as NSString).rangeOfComposedCharacterSequence(at: index)
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            let fragment = layout.lineFragmentRect(forGlyphAt: min(glyphs.location, max(0, layout.numberOfGlyphs - 1)), effectiveRange: nil)
            let font = textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? self.font ?? .systemFont(ofSize: 16)
            let baseline = fragment.minY + layout.location(forGlyphAt: min(glyphs.location, max(0, layout.numberOfGlyphs - 1))).y
            if font.pointSize > 2 {
                rect.origin.y = baseline - font.ascender
                rect.size.height = font.ascender - font.descender
            }
            let isBreak = ["\n", "\r", "\r\n"].contains((string as NSString).substring(with: range))
            if isBreak || rect.width < 3 || rect.width > 80 { rect.size.width = font.pointSize * 0.5 }
        } else if length == 0 || layout.extraLineFragmentRect.height > 0 {
            let extra = layout.extraLineFragmentRect
            let size = font?.pointSize ?? 16
            rect = NSRect(x: extra.minX, y: extra.maxY - size * 1.2, width: size * 0.5, height: size * 1.2)
        } else {
            return
        }
        rect = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        rect = backingAlignedRect(rect.insetBy(dx: -0.5, dy: 0), options: .alignAllEdgesNearest)
        vimCursorColor.set()
        if hasKeyFocus {
            guard cursorBlink?.isShown != false else { return }
            rect.fill()
        } else {
            rect.frame(withWidth: 1)
        }
    }
}
