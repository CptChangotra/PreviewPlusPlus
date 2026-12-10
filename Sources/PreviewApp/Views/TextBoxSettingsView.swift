import PreviewPDF
import SwiftUI

struct TextBoxPreferences: Codable {
    struct Preset: Identifiable, Codable {
        var name: String
        var style: PDFFreeTextStyle
        var id: String { name }
    }

    var defaultStyle = PDFFreeTextStyle()
    var presets: [Preset] = []
    static let key = "TextBoxPreferences"

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key) else { return Self() }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    mutating func setPreset(_ name: String, style: PDFFreeTextStyle) {
        presets.removeAll { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
        presets.append(Preset(name: name, style: style))
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct TextBoxSettingsView: View {
    @State private var preferences = TextBoxPreferences.load()
    @State private var namingPreset = false
    @State private var name = ""

    var body: some View {
        Form {
            Section("Default Text Box") {
                Picker("Font", selection: $preferences.defaultStyle.fontFamily) {
                    ForEach(PDFFontFamily.allCases) { Text($0.displayName).tag($0) }
                }
                Stepper("Size \(Int(preferences.defaultStyle.fontSize)) pt", value: $preferences.defaultStyle.fontSize, in: 6...96)
                Picker("Text Color", selection: $preferences.defaultStyle.textColor) {
                    ForEach(PDFTextColorOption.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Background Fill", isOn: $preferences.defaultStyle.hasBackgroundFill)
                if preferences.defaultStyle.hasBackgroundFill {
                    Picker("Fill Color", selection: $preferences.defaultStyle.backgroundColor) {
                        Text("Paper").tag(Optional<PDFTextColorOption>.none)
                        ForEach(PDFTextColorOption.allCases) { Text($0.displayName).tag(Optional($0)) }
                    }
                }
                Stepper("Border \(Int(preferences.defaultStyle.borderWidth)) pt", value: $preferences.defaultStyle.borderWidth, in: 0...8)
                Button("Save Default as Preset…") {
                    name = ""
                    namingPreset = true
                }
            }
            if !preferences.presets.isEmpty {
                Section("Presets") {
                    ForEach(preferences.presets) { preset in
                        HStack {
                            Text(preset.name)
                            Spacer()
                            Button("Use as Default") {
                                preferences.defaultStyle = preset.style
                                preferences.save()
                            }
                            Button("Delete", role: .destructive) {
                                preferences.presets.removeAll { $0.id == preset.id }
                                preferences.save()
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { preferences = .load() }
        .onChange(of: preferences.defaultStyle) { _, _ in preferences.save() }
        .alert("Save Text Box Preset", isPresented: $namingPreset) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                preferences.setPreset(name, style: preferences.defaultStyle)
                preferences.save()
            }
        }
    }
}

struct TextBoxPresetMenu: View {
    @Binding var style: PDFFreeTextStyle
    @AppStorage(TextBoxPreferences.key) private var data = Data()
    @State private var namingPreset = false
    @State private var name = ""

    var body: some View {
        let preferences = (try? JSONDecoder().decode(TextBoxPreferences.self, from: data)) ?? TextBoxPreferences()
        Menu("Presets") {
            Button("Apply Default") { style = preferences.defaultStyle }
            Button("Use Current Format as Default") {
                var updated = preferences
                updated.defaultStyle = style
                updated.save()
            }
            ForEach(preferences.presets) { preset in
                Button(preset.name) { style = preset.style }
            }
            Divider()
            Button("Save Preset…") {
                name = ""
                namingPreset = true
            }
        }
        .menuStyle(.borderlessButton)
        .alert("Save Text Box Preset", isPresented: $namingPreset) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                var updated = TextBoxPreferences.load()
                updated.setPreset(name, style: style)
                updated.save()
            }
        }
    }
}


@MainActor
final class TextBoxMenuAction: NSObject {
    private let handler: () -> Void

    private init(handler: @escaping () -> Void) {
        self.handler = handler
    }

    static func item(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let target = TextBoxMenuAction(handler: handler)
        let item = NSMenuItem(title: title, action: #selector(invoke), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        return item
    }

    @objc private func invoke() { handler() }
}
