import AppKit
import PreviewCore
import SwiftUI

struct SuggestionRow: Equatable {
    /// A character such as ∈, or the name of an SF Symbol.
    var symbol = "", icon: String?
    var title: String
    var detail = ""
    var isCode = false
    /// What VoiceOver says instead of the title.
    var name: String?
    var spoken: String { [name ?? title, detail].filter { !$0.isEmpty }.joined(separator: ", ") }
}

/// The small window under the caret: a list of suggestions, or the finished equation with "equation ready!".
///
/// AppKit's own completion list only takes plain words and can show neither symbols nor a picture. A child window
/// may reach past the edges of the note, and never takes the keyboard from it.
@MainActor
final class SuggestionPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowHeight: CGFloat = 28, visibleRows = 8, padding: CGFloat = 6

    var onPick: ((Int) -> Void)?
    /// The window of the note is no longer in front, or closes.
    var onWindowLeft: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    /// The table asks for rows whenever it is laid out, so it has to hear about every change.
    private(set) var rows: [SuggestionRow] = [] { didSet { table.reloadData() } }
    private(set) var isShowingList = false
    private(set) var shownImage: NSImage?
    var isShowingMessage: Bool { !message.isHidden && message.alphaValue > 0 && isVisible }
    /// The user chose a row with the arrow keys.
    private(set) var hasMovedSelection = false
    var selection: Int { max(0, table.selectedRow) }

    private let table = SuggestionTable()
    private var tint = NSColor.controlAccentColor
    private let scroll = NSScrollView()
    private let picture = NSImageView()
    private let message = NSTextField(labelWithString: "equation ready!")
    private var hideMessage: Task<Void, Never>?
    private var anchor = NSRect.zero

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = true
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient]

        let background = NSView()
        contentView = SuggestionBackground(content: background)

        let column = NSTableColumn(identifier: .init("command"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.refusesFirstResponder = true
        table.setAccessibilityLabel("Suggestions")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        background.addSubview(scroll)

        picture.imageScaling = .scaleProportionallyDown
        picture.setAccessibilityLabel("Equation")
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        background.addSubview(picture)
        background.addSubview(message)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: - The list

    func showList(_ rows: [SuggestionRow], tint: NSColor, under caret: NSRect, of window: NSWindow) {
        self.tint = tint
        self.rows = rows
        isShowingList = true
        hasMovedSelection = false
        ignoresMouseEvents = false
        scroll.isHidden = false
        picture.isHidden = true
        endMessage()
        table.selectRowIndexes([0], byExtendingSelection: false)
        table.scrollRowToVisible(0)
        // The longest rows are measured, so that few-letter lists stay small. A long list keeps to the first ones.
        let width = rows.prefix(60).map { SuggestionCell.width(of: $0) }.max() ?? 0
        let shown = CGFloat(min(rows.count, Self.visibleRows))
        let size = NSSize(width: min(440, max(200, ceil(width))) + 2 * Self.padding, height: shown * Self.rowHeight + 2 * Self.padding)
        place(size, under: caret, of: window)
        scroll.frame = NSRect(origin: .zero, size: size).insetBy(dx: Self.padding, dy: Self.padding)
        table.sizeLastColumnToFit()
        announce(selection)
    }

    func moveSelection(by step: Int) {
        guard !rows.isEmpty else { return }
        let row = min(rows.count - 1, max(0, table.selectedRow + step))
        hasMovedSelection = true
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        announce(row)
    }

    @objc private func clicked() {
        if table.clickedRow >= 0 { onPick?(table.clickedRow) }
    }

    /// The keyboard stays in the note, so VoiceOver has to be told what is selected.
    private func announce(_ row: Int) {
        if rows.indices.contains(row) { speak(rows[row].spoken) }
    }

    private func speak(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: - The finished equation

    /// `image` is nil where the equation can already be seen, beside the text.
    func showEquation(_ image: NSImage?, isNew: Bool, under caret: NSRect, of window: NSWindow) {
        isShowingList = false
        rows = []
        ignoresMouseEvents = true
        scroll.isHidden = true
        shownImage = image
        picture.isHidden = image == nil
        picture.image = image
        if isNew { startMessage() }
        layoutEquation(under: caret, of: window)
    }

    private func layoutEquation(under caret: NSRect, of window: NSWindow) {
        let words = message.isHidden ? .zero : message.fittingSize
        var formula = picture.image?.size ?? .zero
        // A long equation is scaled to the width of the window.
        let scale = min(1, max(200, window.frame.width - 80) / max(1, formula.width))
        formula = NSSize(width: ceil(formula.width * scale), height: ceil(formula.height * scale))
        guard formula.height + words.height > 0 else { return close() }
        // Pictures of display math already come with some space around them.
        let gap: CGFloat = formula.height > 0 && words.height > 0 ? 2 : 0
        let size = NSSize(width: max(formula.width, ceil(words.width)) + 24, height: formula.height + gap + ceil(words.height) + 16)
        place(size, under: caret, of: window)
        picture.frame = NSRect(x: (size.width - formula.width) / 2, y: size.height - 8 - formula.height, width: formula.width, height: formula.height)
        message.frame = NSRect(x: 0, y: 8, width: size.width, height: ceil(words.height))
    }

    private func startMessage() {
        hideMessage?.cancel()
        message.alphaValue = 1
        message.isHidden = false
        speak("equation ready")
        hideMessage = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            guard let self, !message.isHidden else { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.3
                    self.message.animator().alphaValue = 0
                }
                if Task.isCancelled { return }
            }
            message.isHidden = true
            if isVisible, !isShowingList, let parent { layoutEquation(under: anchor, of: parent) }
        }
    }

    private func endMessage() {
        hideMessage?.cancel()
        message.isHidden = true
        shownImage = nil
        picture.image = nil
    }

    // MARK: - The window

    /// Below the line, or above it where the screen ends.
    private func place(_ size: NSSize, under caret: NSRect, of window: NSWindow) {
        anchor = caret
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        var origin = NSPoint(x: caret.minX - (isShowingList ? 40 : 14), y: caret.minY - 4 - size.height)
        if origin.y < screen.minY { origin.y = caret.maxY + 4 }
        origin.x = max(screen.minX + 4, min(origin.x, screen.maxX - size.width - 4))
        setFrame(NSRect(origin: origin, size: size), display: true)
        if parent !== window {
            parent?.removeChildWindow(self)
            appearance = nil
            window.addChildWindow(self, ordered: .above)
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onWindowLeft?() }
                }
            }
        }
        appearance = (window.firstResponder as? NSView)?.effectiveAppearance ?? window.effectiveAppearance
        orderFront(nil)
        invalidateShadow()
    }

    func move(under caret: NSRect) {
        guard isVisible, let parent, caret != anchor else { return }
        place(frame.size, under: caret, of: parent)
    }

    override func close() {
        endMessage()
        isShowingList = false
        rows = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard isVisible || parent != nil else { return }
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    // MARK: - Rows

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("command")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? SuggestionCell ?? SuggestionCell()
        cell.identifier = id
        cell.show(rows[row])
        cell.isSelected = tableView.selectedRow == row
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SuggestionRowView(tint: tint) }
}

/// The glass of the app's other floating lists. With Reduce Transparency it is solid.
private final class SuggestionBackground: NSView {
    private static let radius: CGFloat = 14
    private let glass = NSGlassEffectView(), content: NSView
    private var observer: NSObjectProtocol?

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        layer?.cornerCurve = .continuous
        glass.cornerRadius = Self.radius
        addSubview(glass)
        update()
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func update() {
        let isSolid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        glass.isHidden = isSolid
        if isSolid {
            glass.contentView = nil
            addSubview(content)
        } else {
            glass.contentView = content
        }
        needsLayout = true
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = glass.isHidden ? NSColor.windowBackgroundColor.cgColor : nil
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(ToolbarGlassPill.hairline).cgColor
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        content.frame = bounds
    }
}

private final class SuggestionTable: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}

private final class SuggestionRowView: NSTableRowView {
    private let tint: NSColor

    init(tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The fill is light enough for the usual text colors.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool {
        didSet { if numberOfColumns > 0 { (view(atColumn: 0) as? SuggestionCell)?.isSelected = isSelected } }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        tint.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.35 : 0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
}

private final class SuggestionCell: NSTableCellView {
    private static let symbolWidth: CGFloat = 34
    private let symbol = NSTextField(labelWithString: ""), title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private static let detailFont = NSFont.systemFont(ofSize: 11)
    private var isCode = false
    var isSelected = false { didSet { updateFont() } }

    private static func titleFont(isCode: Bool, isSelected: Bool) -> NSFont {
        let weight: NSFont.Weight = isSelected ? .semibold : .regular
        return isCode ? .monospacedSystemFont(ofSize: 13, weight: weight) : .systemFont(ofSize: 13, weight: weight)
    }

    init() {
        super.init(frame: .zero)
        symbol.font = .systemFont(ofSize: 15)
        symbol.alignment = .center
        icon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        icon.contentTintColor = .labelColor.withAlphaComponent(0.72)
        title.lineBreakMode = .byTruncatingMiddle
        detail.font = Self.detailFont
        detail.textColor = .secondaryLabelColor
        detail.alignment = .right
        detail.lineBreakMode = .byTruncatingTail
        [symbol, icon, title, detail].forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func width(of row: SuggestionRow) -> CGFloat {
        let title = (row.title as NSString).size(withAttributes: [.font: titleFont(isCode: row.isCode, isSelected: true)]).width
        let detail = row.detail.isEmpty ? 0 : (row.detail as NSString).size(withAttributes: [.font: detailFont]).width + 24
        return symbolWidth + title + detail + 18
    }

    func show(_ row: SuggestionRow) {
        symbol.stringValue = row.symbol
        icon.image = row.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        title.stringValue = row.title
        detail.stringValue = row.detail
        isCode = row.isCode
        updateFont()
        setAccessibilityLabel(row.spoken)
        needsLayout = true
    }

    private func updateFont() { title.font = Self.titleFont(isCode: isCode, isSelected: isSelected) }

    override func layout() {
        super.layout()
        func center(_ field: NSTextField, x: CGFloat, width: CGFloat) {
            let height = field.fittingSize.height
            field.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, width), height: height)
        }
        let words = detail.stringValue.isEmpty ? 0 : ceil(detail.fittingSize.width)
        center(symbol, x: 0, width: Self.symbolWidth)
        icon.frame = NSRect(x: 0, y: 0, width: Self.symbolWidth, height: bounds.height)
        center(detail, x: bounds.width - words - 10, width: words)
        center(title, x: Self.symbolWidth, width: bounds.width - Self.symbolWidth - words - (words > 0 ? 24 : 10))
    }
}
