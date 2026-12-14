import AppKit
import PreviewPDF

struct TextBoxPreset: Identifiable, Equatable {
    let id: UUID
    var name: String
    var style: TextBoxStyle

    init(id: UUID = UUID(), name: String, style: TextBoxStyle) {
        self.id = id
        self.name = name
        self.style = style
    }

    static func == (lhs: TextBoxPreset, rhs: TextBoxPreset) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && TextBoxPreferences.stylesMatch(lhs.style, rhs.style)
    }

    @MainActor static let builtIn: [TextBoxPreset] = {
        var standard = TextBoxStyle()

        var heading = TextBoxStyle()
        heading.font = NSFont(name: "Helvetica-Bold", size: 22) ?? .boldSystemFont(ofSize: 22)

        var note = TextBoxStyle()
        note.font = NSFont(name: "Georgia", size: 14) ?? .systemFont(ofSize: 14)
        note.fill = NSColor(calibratedRed: 1, green: 0.96, blue: 0.80, alpha: 1)

        return [
            TextBoxPreset(name: "Standard", style: standard),
            TextBoxPreset(name: "Heading", style: heading),
            TextBoxPreset(name: "Note", style: note)
        ]
    }()
}

@MainActor
enum TextBoxPreferences {
    private static let defaultsKey = "TextBoxNativeDefaults"
    static let presetsKey = "TextBoxNativePresets"
    static let allPresetsKey = "TextBoxAllEditablePresets"
    static let defaultPresetIDKey = "TextBoxDefaultPresetID"
    static let recentFontsKey = "TextBoxRecentFontNames"
    static let textPaletteKey = "TextBoxTextColorPalette"
    static let fillPaletteKey = "TextBoxFillColorPalette"
    static let lastBorderWidthKey = "TextBoxLastBorderWidth"
    static let maxPaletteCount = 12
    static let maxRecentFonts = 6

    private static let archiveClasses: [AnyClass] = [
        NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSFont.self, NSColor.self
    ]

    static let defaultTextColors: [NSColor] = [
        .black,
        NSColor(srgbRed: 0.13, green: 0.33, blue: 0.70, alpha: 1),
        NSColor(srgbRed: 0.72, green: 0.14, blue: 0.18, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.42, blue: 0.24, alpha: 1),
        NSColor(srgbRed: 0.41, green: 0.22, blue: 0.65, alpha: 1),
        NSColor(srgbRed: 0.76, green: 0.35, blue: 0.06, alpha: 1),
        NSColor(srgbRed: 0.12, green: 0.47, blue: 0.50, alpha: 1),
        NSColor(srgbRed: 0.36, green: 0.38, blue: 0.42, alpha: 1),
        .white
    ]

    static let defaultFillColors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.96, blue: 0.78, alpha: 1),
        NSColor(srgbRed: 0.87, green: 0.95, blue: 0.89, alpha: 1),
        NSColor(srgbRed: 0.86, green: 0.93, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 0.99, green: 0.89, blue: 0.90, alpha: 1),
        NSColor(srgbRed: 0.93, green: 0.89, blue: 0.98, alpha: 1),
        NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 1),
        NSColor(srgbRed: 0.15, green: 0.17, blue: 0.20, alpha: 1),
        NSColor(srgbRed: 0.98, green: 0.85, blue: 0.55, alpha: 1)
    ]

    // MARK: - Lossless Style Value Comparison

    nonisolated static func stylesMatch(_ lhs: TextBoxStyle, _ rhs: TextBoxStyle) -> Bool {
        guard lhs.font.fontName == rhs.font.fontName,
              abs(lhs.font.pointSize - rhs.font.pointSize) < 0.01,
              TextBoxColorMath.colorsEqual(lhs.textColor, rhs.textColor, tolerance: 0.001),
              lhs.alignment == rhs.alignment,
              abs(lhs.borderWidth - rhs.borderWidth) < 0.01,
              lhs.borderDash.count == rhs.borderDash.count else {
            return false
        }
        for (a, b) in zip(lhs.borderDash, rhs.borderDash) {
            if abs(a.doubleValue - b.doubleValue) >= 0.01 { return false }
        }
        switch (lhs.fill, rhs.fill) {
        case (nil, nil):
            return true
        case (let f1?, let f2?):
            return TextBoxColorMath.colorsEqual(f1, f2, tolerance: 0.001)
        default:
            return false
        }
    }

    // MARK: - Conflict Sanitization

    static func sanitizeStyle(
        _ style: TextBoxStyle,
        adjustingTextWhenConflicting: Bool = false,
        textPalette: [NSColor]? = nil,
        fillPalette: [NSColor]? = nil,
        using rng: inout some RandomNumberGenerator
    ) -> (style: TextBoxStyle, notice: String?) {
        guard TextBoxColorMath.isConflict(textColor: style.textColor, fill: style.fill) else {
            return (style, nil)
        }
        var updated = style
        if adjustingTextWhenConflicting {
            let palette = textPalette ?? loadTextPalette()
            if let picked = TextBoxColorMath.resolveConflictColor(against: style.fill ?? .clear, palette: palette, using: &rng) {
                updated.textColor = picked
                return (updated, "Text color changed to avoid matching fill")
            }
        } else {
            let palette = fillPalette ?? loadFillPalette()
            if let picked = TextBoxColorMath.resolveConflictColor(against: style.textColor, palette: palette, using: &rng) {
                updated.fill = picked
                return (updated, "Fill color changed to avoid matching text")
            }
        }
        return (updated, nil)
    }

    // MARK: - Default Style & Presets Catalog

    static func load(defaults: UserDefaults = .standard) -> TextBoxStyle {
        guard let data = defaults.data(forKey: defaultsKey),
              let values = unarchive(data) as? [String: Any] else { return TextBoxStyle() }
        return style(from: values)
    }

    static func save(_ style: TextBoxStyle, defaults: UserDefaults = .standard) {
        if let data = archive(styleValues(for: style)) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    static func loadAllPresets(defaults: UserDefaults = .standard) -> [TextBoxPreset] {
        if let data = defaults.data(forKey: allPresetsKey) {
            let parsed = presets(from: data)
            if !parsed.isEmpty { return parsed }
        }
        var catalog = TextBoxPreset.builtIn
        if let legacyData = defaults.data(forKey: presetsKey) {
            let legacy = presets(from: legacyData)
            for item in legacy where !catalog.contains(where: { $0.id == item.id }) {
                catalog.append(item)
            }
        }
        return catalog
    }

    static func saveAllPresets(_ presets: [TextBoxPreset], defaults: UserDefaults = .standard) {
        let nonEmpty = presets.isEmpty ? [TextBoxPreset.builtIn[0]] : presets
        if let data = archivePresets(nonEmpty) {
            defaults.set(data, forKey: allPresetsKey)
        }
    }

    static func resetPresets(defaults: UserDefaults = .standard) -> [TextBoxPreset] {
        let factory = TextBoxPreset.builtIn
        saveAllPresets(factory, defaults: defaults)
        if let standard = factory.first {
            defaults.set(standard.id.uuidString, forKey: defaultPresetIDKey)
            save(standard.style, defaults: defaults)
        }
        return factory
    }

    static func matchingPreset(for style: TextBoxStyle, in presets: [TextBoxPreset]) -> TextBoxPreset? {
        presets.first { stylesMatch($0.style, style) }
    }

    static func currentDefaultPreset(in presets: [TextBoxPreset], defaults: UserDefaults = .standard) -> TextBoxPreset? {
        if let raw = defaults.string(forKey: defaultPresetIDKey),
           let id = UUID(uuidString: raw),
           let byID = presets.first(where: { $0.id == id }) {
            return byID
        }
        let defaultStyle = load(defaults: defaults)
        return matchingPreset(for: defaultStyle, in: presets)
    }

    static func isCurrentDefault(_ style: TextBoxStyle, in presets: [TextBoxPreset], defaults: UserDefaults = .standard) -> Bool {
        if let current = currentDefaultPreset(in: presets, defaults: defaults) {
            return stylesMatch(current.style, style)
        }
        return stylesMatch(load(defaults: defaults), style)
    }

    static func setAsNewDefault(
        style: TextBoxStyle,
        defaults: UserDefaults = .standard,
        rng: inout some RandomNumberGenerator
    ) -> (preset: TextBoxPreset, presets: [TextBoxPreset], style: TextBoxStyle, notice: String?) {
        var catalog = loadAllPresets(defaults: defaults)
        let (sanitized, notice) = sanitizeStyle(
            style,
            adjustingTextWhenConflicting: true,
            textPalette: loadTextPalette(defaults: defaults),
            fillPalette: loadFillPalette(defaults: defaults),
            using: &rng
        )

        let chosenPreset: TextBoxPreset
        if let existing = matchingPreset(for: sanitized, in: catalog) {
            chosenPreset = existing
        } else {
            let name = nextCustomPresetName(in: catalog)
            let created = TextBoxPreset(name: name, style: sanitized)
            catalog.append(created)
            saveAllPresets(catalog, defaults: defaults)
            chosenPreset = created
        }
        defaults.set(chosenPreset.id.uuidString, forKey: defaultPresetIDKey)
        save(sanitized, defaults: defaults)
        return (chosenPreset, catalog, sanitized, notice)
    }

    static func nextCustomPresetName(in presets: [TextBoxPreset]) -> String {
        var n = 1
        while presets.contains(where: { $0.name.compare("Custom \(n)", options: [.caseInsensitive]) == .orderedSame }) {
            n += 1
        }
        return "Custom \(n)"
    }

    @discardableResult
    static func renamePreset(id: UUID, to rawName: String, defaults: UserDefaults = .standard) -> [TextBoxPreset]? {
        let name = trimmedName(rawName)
        guard !name.isEmpty else { return nil }
        var catalog = loadAllPresets(defaults: defaults)
        guard let idx = catalog.firstIndex(where: { $0.id == id }) else { return nil }
        let duplicate = catalog.contains {
            $0.id != id && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        guard !duplicate else { return nil }
        catalog[idx].name = name
        saveAllPresets(catalog, defaults: defaults)
        return catalog
    }

    @discardableResult
    static func deletePreset(id: UUID, defaults: UserDefaults = .standard) -> [TextBoxPreset]? {
        var catalog = loadAllPresets(defaults: defaults)
        guard catalog.count > 1 else { return nil }
        catalog.removeAll { $0.id == id }
        saveAllPresets(catalog, defaults: defaults)
        if defaults.string(forKey: defaultPresetIDKey) == id.uuidString, let first = catalog.first {
            defaults.set(first.id.uuidString, forKey: defaultPresetIDKey)
            save(first.style, defaults: defaults)
        }
        return catalog
    }

    // Legacy preset helpers kept intact for existing tests & settings binding
    static func presets(from data: Data) -> [TextBoxPreset] {
        guard let records = unarchive(data) as? [[String: Any]] else { return [] }
        return records.compactMap { record in
            guard let rawID = record["id"] as? String, let id = UUID(uuidString: rawID),
                  let name = record["name"] as? String, let values = record["style"] as? [String: Any] else {
                return nil
            }
            return TextBoxPreset(id: id, name: name, style: style(from: values))
        }
    }

    static func canAddPreset(named rawName: String, to savedPresets: [TextBoxPreset]) -> Bool {
        let name = trimmedName(rawName)
        return !name.isEmpty && !(TextBoxPreset.builtIn + savedPresets).contains {
            $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    static func addingPreset(named rawName: String, style: TextBoxStyle, to data: Data) -> Data? {
        var savedPresets = presets(from: data)
        guard canAddPreset(named: rawName, to: savedPresets) else { return nil }
        var rng = SystemRandomNumberGenerator()
        let (sanitized, _) = sanitizeStyle(style, using: &rng)
        savedPresets.append(TextBoxPreset(name: trimmedName(rawName), style: sanitized))
        return archivePresets(savedPresets)
    }

    static func removingPreset(_ id: UUID, from data: Data) -> Data? {
        archivePresets(presets(from: data).filter { $0.id != id })
    }

    // MARK: - Recent Fonts

    static func loadRecentFontNames(defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: recentFontsKey) ?? []
    }

    @discardableResult
    static func recordRecentFontName(_ fontName: String, defaults: UserDefaults = .standard) -> [String] {
        var recent = loadRecentFontNames(defaults: defaults).filter { $0 != fontName }
        recent.insert(fontName, at: 0)
        if recent.count > maxRecentFonts { recent = Array(recent.prefix(maxRecentFonts)) }
        defaults.set(recent, forKey: recentFontsKey)
        return recent
    }

    // MARK: - Color Palettes (Max 12, Lossless Alpha)

    static func loadTextPalette(defaults: UserDefaults = .standard) -> [NSColor] {
        loadPalette(key: textPaletteKey, factory: defaultTextColors, defaults: defaults)
    }

    static func saveTextPalette(_ colors: [NSColor], defaults: UserDefaults = .standard) {
        savePalette(colors, key: textPaletteKey, defaults: defaults)
    }

    static func resetTextPalette(defaults: UserDefaults = .standard) -> [NSColor] {
        savePalette(defaultTextColors, key: textPaletteKey, defaults: defaults)
        return defaultTextColors
    }

    static func loadFillPalette(defaults: UserDefaults = .standard) -> [NSColor] {
        loadPalette(key: fillPaletteKey, factory: defaultFillColors, defaults: defaults)
    }

    static func saveFillPalette(_ colors: [NSColor], defaults: UserDefaults = .standard) {
        savePalette(colors, key: fillPaletteKey, defaults: defaults)
    }

    static func resetFillPalette(defaults: UserDefaults = .standard) -> [NSColor] {
        savePalette(defaultFillColors, key: fillPaletteKey, defaults: defaults)
        return defaultFillColors
    }

    static func lastBorderWidth(defaults: UserDefaults = .standard) -> CGFloat {
        let raw = defaults.double(forKey: lastBorderWidthKey)
        return raw >= 0.5 && raw <= 20 ? CGFloat(raw) : 1.0
    }

    static func saveLastBorderWidth(_ width: CGFloat, defaults: UserDefaults = .standard) {
        guard width >= 0.5 && width <= 20 else { return }
        defaults.set(Double(width), forKey: lastBorderWidthKey)
    }

    private static func loadPalette(key: String, factory: [NSColor], defaults: UserDefaults) -> [NSColor] {
        guard let data = defaults.data(forKey: key),
              let decoded = unarchive(data) as? [NSColor], !decoded.isEmpty else {
            return factory
        }
        return Array(decoded.prefix(maxPaletteCount))
    }

    private static func savePalette(_ colors: [NSColor], key: String, defaults: UserDefaults) {
        let capped = Array(colors.prefix(maxPaletteCount))
        if let data = archive(capped) {
            defaults.set(data, forKey: key)
        }
    }

    // MARK: - Serialization Helpers

    private static func trimmedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func archivePresets(_ presets: [TextBoxPreset]) -> Data? {
        let records: [[String: Any]] = presets.map { preset in
            ["id": preset.id.uuidString, "name": preset.name, "style": styleValues(for: preset.style)]
        }
        return archive(records)
    }

    private static func archive(_ value: Any) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)
    }

    private static func unarchive(_ data: Data) -> Any? {
        guard !data.isEmpty else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClasses: archiveClasses, from: data)
    }

    private static func styleValues(for style: TextBoxStyle) -> [String: Any] {
        var values: [String: Any] = [
            "font": style.font, "textColor": style.textColor,
            "borderWidth": style.borderWidth, "borderDash": style.borderDash,
            "alignment": style.alignment.rawValue
        ]
        if let fill = style.fill { values["fill"] = fill }
        if let borderColor = style.borderColor { values["borderColor"] = borderColor }
        return values
    }

    private static func style(from values: [String: Any]) -> TextBoxStyle {
        var style = TextBoxStyle()
        if let font = values["font"] as? NSFont { style.font = font }
        if let color = values["textColor"] as? NSColor { style.textColor = color }
        style.fill = values["fill"] as? NSColor
        style.borderColor = values["borderColor"] as? NSColor
        if let width = values["borderWidth"] as? NSNumber { style.borderWidth = CGFloat(width.doubleValue) }
        if let dash = values["borderDash"] as? [NSNumber] { style.borderDash = dash }
        if let alignment = values["alignment"] as? NSNumber {
            style.alignment = NSTextAlignment(rawValue: alignment.intValue) ?? .left
        }
        return style
    }
}
