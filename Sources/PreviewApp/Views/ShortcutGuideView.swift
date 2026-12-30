import AppKit
import SwiftUI

struct ShortcutGuideEntry: Hashable {
    let section: String
    let title: String
    let keys: String

    var keyNames: String {
        keys.reduce(into: "") { result, key in
            let name = switch key {
            case "⌘": " Command Cmd "
            case "⌃": " Control Ctrl "
            case "⌥": " Option Alt "
            case "⇧": " Shift "
            case "↩": " Return Enter "
            case "⎋": " Escape Esc "
            case "⌫": " Backspace Delete "
            case "⌦": " Forward Delete "
            case "⇥": " Tab "
            case "←": " Left "
            case "→": " Right "
            case "↑": " Up "
            case "↓": " Down "
            default: String(key)
            }
            result += name
        }
    }

    func matches(_ query: String) -> Bool {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let chord = Self.searchedChord(search) {
            return keys.components(separatedBy: " / ").contains { alternative in
                KeycapShortcutView.tokens(for: alternative).map(Self.canonicalKey).sorted() == chord
            }
        }
        let searchable = "\(title) \(section) \(keys) \(keyNames)"
        return search.split(whereSeparator: \.isWhitespace).allSatisfy {
            searchable.localizedStandardContains(String($0))
        }
    }

    private static func searchedChord(_ search: String) -> [String]? {
        let compact = KeycapShortcutView.tokens(for: search)
        if compact.count > 1 { return compact.map(canonicalKey).sorted() }
        guard search.contains("+") else { return nil }

        var tokens = search.components(separatedBy: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if search.hasSuffix("++") { tokens.append("+") }
        guard tokens.count > 1 else { return nil }
        return tokens.map(canonicalKey).sorted()
    }

    private static func canonicalKey(_ key: String) -> String {
        switch key.lowercased() {
        case "command", "cmd": "⌘"
        case "control", "ctrl": "⌃"
        case "option", "alt": "⌥"
        case "shift": "⇧"
        case "return", "enter": "↩"
        case "escape", "esc": "⎋"
        case "delete", "backspace": "⌫"
        case "forward delete": "⌦"
        case "tab": "⇥"
        case "left", "left arrow": "←"
        case "right", "right arrow": "→"
        case "up", "up arrow": "↑"
        case "down", "down arrow": "↓"
        default: key.lowercased()
        }
    }
}

@MainActor
enum ShortcutGuideCatalog {
    static func entries(from menu: NSMenu?) -> [ShortcutGuideEntry] {
        let menuEntries = menu?.items.flatMap { item -> [ShortcutGuideEntry] in
            guard !item.isHidden, let submenu = item.submenu else { return [] }
            return entries(in: submenu, section: item.title.isEmpty ? submenu.title : item.title)
        } ?? []
        // Vim's keys do nothing until it is turned on, so they would only be in the way before that.
        let usesVim = UserDefaults.standard.bool(forKey: WorkspaceSessionController.vimKey)
        let contextual = (contextualEntries + (usesVim ? vimEntries : [])).filter { entry in
            !menuEntries.contains { $0.section == entry.section && $0.keys == entry.keys }
        }
        var seen = Set<ShortcutGuideEntry>()
        return (menuEntries + contextual).filter { seen.insert($0).inserted }
    }

    static func sections(
        for entries: [ShortcutGuideEntry], matching query: String
    ) -> [(title: String, entries: [ShortcutGuideEntry])] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Commands without a shortcut come up in a search. Listing them all would bury the shortcuts.
        let matches = entries.filter { search.isEmpty ? !$0.keys.isEmpty : $0.matches(search) }
        let featuredKeys = ["⌘T", "⌘O", "⇧⌘O", "⌘F", "⌘B", "⌃⇧⌘D"]
        let featured = search.isEmpty ? featuredKeys.compactMap { key in
            matches.first { $0.keys == key }
        } : []
        let featuredSet = Set(featured)
        let groups = Dictionary(grouping: matches.filter { !featuredSet.contains($0) }, by: \.section)
        let all = groups.keys.sorted().map { (title: $0, entries: groups[$0] ?? []) }
        return featured.isEmpty ? all : [(title: "Common Shortcuts", entries: featured)] + all
    }

    private static func entries(in menu: NSMenu, section: String) -> [ShortcutGuideEntry] {
        menu.items.flatMap { item -> [ShortcutGuideEntry] in
            guard !item.isHidden, !item.isSeparatorItem else { return [] }
            if let submenu = item.submenu {
                return submenu === NSApp?.servicesMenu ? [] : entries(in: submenu, section: section)
            }
            return entry(for: item, section: section).map { [$0] } ?? []
        }
    }

    private static func entry(for item: NSMenuItem, section: String) -> ShortcutGuideEntry? {
        guard !item.title.isEmpty else { return nil }
        let keys = item.keyEquivalent.isEmpty ? "" : keyLabel(for: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
        return ShortcutGuideEntry(section: section, title: item.title, keys: keys)
    }

    /// The menu command an entry stands for. Keys that views handle themselves have none.
    static func menuItem(for wanted: ShortcutGuideEntry, in menu: NSMenu?) -> NSMenuItem? {
        func find(in menu: NSMenu, section: String) -> NSMenuItem? {
            for item in menu.items where !item.isHidden && !item.isSeparatorItem {
                if let submenu = item.submenu {
                    if let found = find(in: submenu, section: section) { return found }
                } else if entry(for: item, section: section) == wanted {
                    return item
                }
            }
            return nil
        }
        for item in menu?.items ?? [] {
            guard !item.isHidden, let submenu = item.submenu else { continue }
            if let found = find(in: submenu, section: item.title.isEmpty ? submenu.title : item.title) { return found }
        }
        return nil
    }

    /// Runs a menu command once the palette is closed. Commands are off while it is open,
    /// and SwiftUI turns them on again a moment later.
    static func run(_ entry: ShortcutGuideEntry, in menu: NSMenu? = NSApp.mainMenu, unavailable: @escaping () -> Void) {
        Task { @MainActor in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(30))
                // Looked up each time, because SwiftUI may have replaced the item.
                guard let item = menuItem(for: entry, in: menu), let owner = item.menu else { continue }
                owner.update()
                if item.isEnabled {
                    owner.performActionForItem(at: owner.index(of: item))
                    return
                }
            }
            unavailable()
        }
    }

    static func keyLabel(for equivalent: String, modifiers: NSEvent.ModifierFlags) -> String {
        var prefix = ""
        if modifiers.contains(.control) { prefix += "⌃" }
        if modifiers.contains(.option) { prefix += "⌥" }
        // AppKit implies Shift for an uppercase letter even when it is absent from the mask.
        if modifiers.contains(.shift) || equivalent != equivalent.lowercased() { prefix += "⇧" }
        if modifiers.contains(.command) { prefix += "⌘" }

        let key = switch equivalent {
        case "\r", "\n", "\u{3}": "↩"
        case "\t", "\u{19}": "⇥"
        case "\u{8}", "\u{7F}": "⌫"
        case "\u{1B}": "⎋"
        case " ": "Space"
        default: specialKey(equivalent) ?? equivalent.uppercased()
        }
        return prefix + key
    }

    private static func specialKey(_ equivalent: String) -> String? {
        guard equivalent.unicodeScalars.count == 1, let scalar = equivalent.unicodeScalars.first else { return nil }
        return switch Int(scalar.value) {
        case NSLeftArrowFunctionKey: "←"
        case NSRightArrowFunctionKey: "→"
        case NSUpArrowFunctionKey: "↑"
        case NSDownArrowFunctionKey: "↓"
        case NSDeleteFunctionKey: "⌦"
        case NSHomeFunctionKey: "Home"
        case NSEndFunctionKey: "End"
        case NSPageUpFunctionKey: "Page Up"
        case NSPageDownFunctionKey: "Page Down"
        case NSF1FunctionKey...NSF35FunctionKey: "F\(Int(scalar.value) - NSF1FunctionKey + 1)"
        default: nil
        }
    }

    /// Named so that nobody takes them for shortcuts that work everywhere.
    private static let vimEntries: [ShortcutGuideEntry] = [
        ("Go to the Pane on the Left or Right", "⌃W H / ⌃W L"),
        ("Go to the Terminal", "⌃W J"),
        ("Go to the Next Pane", "⌃W W"),
        ("Split Pane", "⌃W V"),
        ("Close Split Pane", "⌃W C"),
        ("Keep Only This Pane", "⌃W O"),
        ("Make Panes the Same Width", "⌃W ="),
        ("Move Down or Up in the Left Pane or Document", "J / K"),
        ("Close or Open a Folder in the Left Pane", "H / L"),
        ("First or Last Row in the Left Pane", "G G / ⇧G"),
        ("Open the Selected File", "O / ↩"),
        ("Back to the Document", "⎋"),
        ("Scroll a PDF, Book, or Image", "J / K"),
        ("Previous or Next Page or Chapter", "H / L"),
        ("Go to a PDF Page by Its Number", "1 2 ⇧G"),
        ("Start or End of the Document", "G G / ⇧G"),
        ("Scroll a Whole Screen", "⌃F / ⌃B"),
        ("Type Before or After the Cursor", "I / A"),
        ("Type at the Start or End of the Line", "⇧I / ⇧A"),
        ("New Line Below or Above", "O / ⇧O"),
        ("Back to Normal Mode", "⎋ / ⌃["),
        ("Move by Character or Line", "H / J / K / L"),
        ("Next or Previous Word", "W / B"),
        ("Start or End of the Line", "0 / $"),
        ("Scroll Half a Screen", "⌃D / ⌃U"),
        ("Delete, Copy, or Change a Line", "D D / Y Y / C C"),
        ("Delete a Word", "D W"),
        ("Paste After or Before the Cursor", "P / ⇧P"),
        ("Select Text or Lines", "V / ⇧V"),
        ("Undo or Redo", "U / ⌃R"),
        ("Repeat the Last Change", "."),
        ("Find, Then Next or Previous Match", "/ / N / ⇧N")
    ].map { ShortcutGuideEntry(section: "Vim", title: "Vim: \($0.0)", keys: $0.1) }

    // Window and editor responders own these bindings, so they have no menu item to read.
    // The File commands can also be absent depending on the active document or group.
    private static let contextualEntries: [ShortcutGuideEntry] = [
        .init(section: "File", title: "Export as PDF…", keys: "⇧⌘E"),
        .init(section: "File", title: "New Group…", keys: "⌃⌘G"),
        .init(section: "Tabs and Navigation", title: "Select the Next Tab in the Switcher", keys: "⌃⇥ / ⌥⇥"),
        .init(section: "Tabs and Navigation", title: "Select the Previous Tab in the Switcher", keys: "⌃⇧⇥ / ⌥⇧⇥"),
        .init(section: "Tabs and Navigation", title: "Close the Highlighted Tab in the Switcher", keys: "⌃⇥ W"),
        .init(section: "Tabs and Navigation", title: "Open the Highlighted Tab in a Split Pane", keys: "⌃⇥ S"),
        .init(section: "Tabs and Navigation", title: "Move Tab or Split Group Left or Right", keys: "⌃⇧← / ⌃⇧→"),
        .init(section: "Tabs and Navigation", title: "Go Back or Forward in History", keys: "⌘← / ⌘→"),
        .init(section: "Tabs and Navigation", title: "Go Back or Forward in History (German Keyboard)", keys: "⌘Ö / ⌘Ä"),
        .init(section: "Tabs and Navigation", title: "Dismiss the Switcher or Active Tool", keys: "⎋ / ⌃⎋"),
        .init(section: "Quick Open", title: "Select the Previous or Next Result", keys: "↑ / ↓"),
        .init(section: "Quick Open", title: "Open the Selected Result in a Tab", keys: "↩"),
        .init(section: "Quick Open", title: "Open the Selected Result in a Split", keys: "⌘↩"),
        .init(section: "Quick Open", title: "Change Search Scope with an Empty Query", keys: "⌫"),
        .init(section: "Find in Workspace", title: "Search This Mac with an Empty Query", keys: "⌫"),
        .init(section: "Find Options", title: "Match Case", keys: "⌥⌘C"),
        .init(section: "Find Options", title: "Whole Word", keys: "⌥⌘W"),
        .init(section: "Find Options", title: "Regular Expression", keys: "⌥⌘R"),
        .init(section: "Find Options", title: "Relaxed Matching", keys: "⌥⌘L"),
        .init(section: "New Document", title: "Switch Between Markdown and PDF", keys: "⇥"),
        .init(section: "EPUB Reading", title: "Previous or Next Chapter", keys: "← / →"),
        .init(section: "EPUB Reading", title: "Scroll the Chapter", keys: "↑ / ↓"),
        .init(section: "EPUB Reading", title: "Scroll by a Screen in the Chapter", keys: "⌥↑ / ⌥↓"),
        .init(section: "PDF Reading", title: "Previous or Next Page", keys: "← / →"),
        .init(section: "PDF Reading", title: "Scroll or Change Page, Depending on Layout", keys: "↑ / ↓"),
        .init(section: "PDF Tools", title: "Cycle the Active Annotation Color", keys: "⌥↑ / ⌥↓"),
        .init(section: "PDF Tools", title: "Nudge the Selected Annotation", keys: "Arrow Keys"),
        .init(section: "PDF Tools", title: "Nudge the Selected Annotation by 10 Points", keys: "⇧ + Arrow Keys"),
        .init(section: "PDF Tools", title: "Remove the Selected Annotation", keys: "⌫ / ⌦"),
        .init(section: "PDF Tools", title: "Start or Apply the Selected Image Crop", keys: "↩"),
        .init(section: "Sidebar", title: "Open the Selected File", keys: "↩"),
        .init(section: "Markdown", title: "Quick Look at the Selected Image", keys: "Space"),
        .init(section: "Graph", title: "Select a Neighboring Note", keys: "Arrow Keys"),
        .init(section: "Graph", title: "Open the Selected Note", keys: "↩"),
        .init(section: "Startup Switcher", title: "Open the Numbered Workspace or Book", keys: "1–9"),
        .init(section: "Startup Switcher", title: "Switch Between Workspaces and Books", keys: "B")
    ]
}

/// A borderless palette still needs to accept keyboard focus for search.
final class ShortcutGuidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct ShortcutGuideView: View {
    let entries: [ShortcutGuideEntry]
    let onClose: () -> Void
    var accentColor: Color = .accentColor
    /// Shows why nothing happened. The palette is gone by then.
    var onUnavailable: (String) -> Void = { _ in NSSound.beep() }
    @State private var query = ""
    @State private var highlighted: ShortcutGuideEntry?
    @State private var focusRequest = 0

    var body: some View {
        let sections = ShortcutGuideCatalog.sections(for: entries, matching: query)
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                searchBar { direction in
                    step(direction, through: sections.flatMap(\.entries), reader: reader)
                } onSubmit: {
                    // While browsing, Return runs only what was chosen with the arrow keys.
                    if let entry = highlighted ?? (query.isEmpty ? nil : sections.first?.entries.first) { run(entry) }
                }
                Divider().opacity(0.45)

                if sections.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text("No matching commands.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    results(sections)
                }

                Divider().opacity(0.45)
                footer
            }
            .onChange(of: query) { _, _ in
                highlighted = nil
                reader.scrollTo("top", anchor: .top)
            }
        }
        .onExitCommand(perform: onClose)
    }

    private func searchBar(onStep: @escaping (Int) -> Void, onSubmit: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Label("Shortcuts", systemImage: "keyboard")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(accentColor.opacity(0.20), in: Capsule())
                .overlay(Capsule().strokeBorder(accentColor.opacity(0.85), lineWidth: 1.25))

            QuickOpenSearchField(
                text: $query,
                placeholder: "Search commands and shortcuts",
                focusRequest: focusRequest,
                isPresented: { true },
                onStep: onStep,
                onSubmit: { _ in onSubmit() },
                onCancel: onClose,
                onBackspaceOnEmpty: nil
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            if !query.isEmpty {
                Button {
                    query = ""
                    focusRequest += 1
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                KeycapShortcutView(shortcut: "↑↓")
                Text("Browse")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                KeycapShortcutView(shortcut: "↩")
                Text("Run")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onClose) {
                HStack(spacing: 4) {
                    KeycapTokenChip(token: "Esc", isActive: false)
                    Text("Close")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Keyboard Shortcuts")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func results(_ sections: [(title: String, entries: [ShortcutGuideEntry])]) -> some View {
        let rowCount = sections.reduce(0) { count, section in count + section.entries.count }
        let contentHeight = CGFloat(26 * sections.count + 35 * rowCount + 12)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Color.clear.frame(height: 0).id("top")
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 10)
                            .padding(.bottom, 3)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(section.entries, id: \.self) { entry in
                            ShortcutGuideRow(entry: entry, isHighlighted: highlighted == entry, accentColor: accentColor)
                                .id(entry)
                                .onTapGesture { run(entry) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { run(entry) }
                        }
                    }
                }
            }
            .padding(6)
        }
        .frame(maxHeight: min(SearchPaletteSurface.resultsHeight, contentHeight))
    }

    private func run(_ entry: ShortcutGuideEntry) {
        guard ShortcutGuideCatalog.menuItem(for: entry, in: NSApp.mainMenu) != nil else { return }
        onClose()
        ShortcutGuideCatalog.run(entry) { onUnavailable("“\(entry.title)” isn’t available here.") }
    }

    private func step(_ direction: Int, through matches: [ShortcutGuideEntry], reader: ScrollViewProxy) {
        guard !matches.isEmpty else { return }
        let current = highlighted.flatMap { matches.firstIndex(of: $0) }
        let next = current.map { min(matches.count - 1, max(0, $0 + direction)) }
            ?? (direction > 0 ? 0 : matches.count - 1)
        let entry = matches[next]
        highlighted = entry
        reader.scrollTo(entry)
    }
}

private struct ShortcutGuideRow: View {
    let entry: ShortcutGuideEntry
    let isHighlighted: Bool
    let accentColor: Color
    @State private var isHovered = false

    var body: some View {
        let isActive = isHighlighted || isHovered
        let alternatives = entry.keys.components(separatedBy: " / ")

        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(isActive ? accentColor : Color.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)

            Text(entry.title)
                .font(.system(size: 13, weight: .medium))
                .layoutPriority(1)

            Spacer(minLength: 0)

            HStack(spacing: 5) {
                if entry.keys.isEmpty {
                    Text(entry.section)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                ForEach(entry.keys.isEmpty ? 0..<0 : alternatives.indices, id: \.self) { index in
                    if index > 0 {
                        Text("/")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    KeycapShortcutView(shortcut: alternatives[index], isActive: isActive)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHighlighted ? accentColor.opacity(0.16) : (isHovered ? Color.primary.opacity(0.06) : .clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.keyNames)
    }

    private var symbol: String {
        switch entry.section {
        case "File": "doc"
        case "Edit", "Find Options": "magnifyingglass"
        case "View", "PDF Reading", "EPUB Reading": "rectangle"
        case "PDF Tools": "pencil.tip"
        case "Markdown": "text.alignleft"
        case "Panes", "Sidebar": "sidebar.left"
        case "Tabs and Navigation", "Window", "Startup Switcher": "rectangle.on.rectangle"
        case "Quick Open": "folder"
        case "Vim": "character.cursor.ibeam"
        case "Graph": "point.3.connected.trianglepath.dotted"
        default: "keyboard"
        }
    }
}
