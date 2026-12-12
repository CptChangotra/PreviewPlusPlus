import AppKit
import PreviewPDF

struct TextBoxPreset: Identifiable {
    let id: UUID
    let name: String
    let style: TextBoxStyle

    init(id: UUID = UUID(), name: String, style: TextBoxStyle) {
        self.id = id
        self.name = name
        self.style = style
    }

    @MainActor static let builtIn: [TextBoxPreset] = {
        var heading = TextBoxStyle()
        heading.font = NSFont(name: "Helvetica-Bold", size: 22) ?? .boldSystemFont(ofSize: 22)

        var note = TextBoxStyle()
        note.font = NSFont(name: "Georgia", size: 14) ?? .systemFont(ofSize: 14)
        note.fill = NSColor(calibratedRed: 1, green: 0.96, blue: 0.80, alpha: 1)

        return [
            TextBoxPreset(name: "Standard", style: TextBoxStyle()),
            TextBoxPreset(name: "Heading", style: heading),
            TextBoxPreset(name: "Note", style: note)
        ]
    }()
}

enum TextBoxPreferences {
    private static let defaultsKey = "TextBoxNativeDefaults"
    static let presetsKey = "TextBoxNativePresets"

    private static let archiveClasses: [AnyClass] = [
        NSDictionary.self, NSArray.self, NSString.self, NSNumber.self, NSFont.self, NSColor.self
    ]

    static func load() -> TextBoxStyle {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let values = unarchive(data) as? [String: Any] else { return TextBoxStyle() }
        return style(from: values)
    }

    static func save(_ style: TextBoxStyle) {
        if let data = archive(styleValues(for: style)) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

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

    @MainActor static func canAddPreset(named rawName: String, to savedPresets: [TextBoxPreset]) -> Bool {
        let name = trimmedName(rawName)
        return !name.isEmpty && !(TextBoxPreset.builtIn + savedPresets).contains {
            $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    @MainActor static func addingPreset(named rawName: String, style: TextBoxStyle, to data: Data) -> Data? {
        var savedPresets = presets(from: data)
        guard canAddPreset(named: rawName, to: savedPresets) else { return nil }
        savedPresets.append(TextBoxPreset(name: trimmedName(rawName), style: style))
        return archivePresets(savedPresets)
    }

    static func removingPreset(_ id: UUID, from data: Data) -> Data? {
        archivePresets(presets(from: data).filter { $0.id != id })
    }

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
        return values
    }

    private static func style(from values: [String: Any]) -> TextBoxStyle {
        var style = TextBoxStyle()
        if let font = values["font"] as? NSFont { style.font = font }
        if let color = values["textColor"] as? NSColor { style.textColor = color }
        style.fill = values["fill"] as? NSColor
        if let width = values["borderWidth"] as? NSNumber { style.borderWidth = CGFloat(width.doubleValue) }
        if let dash = values["borderDash"] as? [NSNumber] { style.borderDash = dash }
        if let alignment = values["alignment"] as? NSNumber {
            style.alignment = NSTextAlignment(rawValue: alignment.intValue) ?? .left
        }
        return style
    }
}
