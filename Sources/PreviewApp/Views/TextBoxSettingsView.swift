import AppKit
import PreviewPDF
import SwiftUI

struct TextBoxSettingsView: View {
    @AppStorage(TextBoxPreferences.presetsKey) private var presetData = Data()
    @State private var style = TextBoxPreferences.load()

    var body: some View {
        let presets = TextBoxPreferences.presets(from: presetData)

        Form {
            Section("Default Text Box") {
                TextBoxFormatControls(style: $style)
            }
            if !presets.isEmpty {
                Section("Saved Presets") {
                    ForEach(presets) { preset in
                        LabeledContent(preset.name) {
                            HStack {
                                Button("Use as Default") { style = preset.style }
                                Button("Remove", role: .destructive) {
                                    if let data = TextBoxPreferences.removingPreset(preset.id, from: presetData) {
                                        presetData = data
                                    }
                                }
                                .accessibilityLabel("Remove \(preset.name) preset")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { style = TextBoxPreferences.load() }
        .onChange(of: style) { _, style in TextBoxPreferences.save(style) }
    }
}

struct TextBoxFormatControls: View {
    @Binding var style: TextBoxStyle
    var onApplyFormat: (((inout TextBoxStyle) -> Void) -> Void)?

    @State private var panels = TextBoxPanels()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextBoxPresetMenu(applyFormat: { preset in applyFormat { $0 = preset } }, style: style)
            fontMenu
            textColorPicks
            Picker("Alignment", selection: $style.alignment) {
                Text("Left").tag(NSTextAlignment.left)
                Text("Center").tag(NSTextAlignment.center)
                Text("Right").tag(NSTextAlignment.right)
                Text("Justified").tag(NSTextAlignment.justified)
            }
            HStack {
                Button("Fill Color…") { panels.showColors(for: $style, component: .fill) }
                if style.fill != nil {
                    Button("Clear Fill") { style.fill = nil }
                }
            }
            Stepper("Border \(style.borderWidth.formatted()) pt", value: $style.borderWidth, in: 0...12, step: 0.5)
            Toggle("Dashed Border", isOn: Binding(
                get: { !style.borderDash.isEmpty },
                set: { style.borderDash = $0 ? [4, 3] : [] }
            ))
        }
        .onChange(of: style) { _, style in panels.sync(style) }
        .onDisappear { panels.detach() }
    }

    private var fontMenu: some View {
        Menu {
            ForEach(TextBoxQuickFont.allCases) { choice in
                Button {
                    applyFormat { format in
                        if let font = choice.font(at: format.font.pointSize) {
                            format.font = font
                        }
                    }
                } label: {
                    if style.font.fontName == choice.rawValue {
                        Label(choice.title, systemImage: "checkmark")
                    } else {
                        Text(choice.title)
                    }
                }
                .disabled(choice.font(at: style.font.pointSize) == nil)
            }
            Divider()
            Button("Choose Font and Size…") { panels.showFonts(for: $style) }
        } label: {
            LabeledContent("Font", value: "\(style.font.displayName ?? style.font.fontName), \(style.font.pointSize.formatted()) pt")
        }
    }

    private var textColorPicks: some View {
        LabeledContent("Text Color") {
            HStack(spacing: 4) {
                ForEach(TextBoxQuickColor.allCases) { choice in
                    let selected = choice.matches(style.textColor)
                    Button {
                        applyFormat { $0.textColor = choice.color }
                    } label: {
                        Circle()
                            .fill(Color(nsColor: choice.color))
                            .overlay { Circle().strokeBorder(.secondary.opacity(0.35), lineWidth: 0.5) }
                            .padding(3)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                                }
                            }
                            .frame(width: 23, height: 23)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(choice.rawValue)
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Button {
                    panels.showColors(for: $style, component: .text)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 23, height: 23)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Choose Custom Text Color")
                .accessibilityLabel("Choose Custom Text Color")
            }
        }
    }

    private func applyFormat(_ change: (inout TextBoxStyle) -> Void) {
        if let onApplyFormat {
            onApplyFormat(change)
        } else {
            change(&style)
        }
    }
}

private enum TextBoxQuickFont: String, CaseIterable, Identifiable {
    case helvetica = "Helvetica"
    case avenir = "AvenirNext-Regular"
    case georgia = "Georgia"
    case times = "TimesNewRomanPSMT"
    case menlo = "Menlo-Regular"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .helvetica: "Helvetica"
        case .avenir: "Avenir Next"
        case .georgia: "Georgia"
        case .times: "Times New Roman"
        case .menlo: "Menlo"
        }
    }

    func font(at size: CGFloat) -> NSFont? {
        NSFont(name: rawValue, size: size)
    }
}

private enum TextBoxQuickColor: String, CaseIterable, Identifiable {
    case black = "Black"
    case blue = "Blue"
    case red = "Red"
    case green = "Green"
    case purple = "Purple"

    var id: String { rawValue }

    var color: NSColor {
        switch self {
        case .black: .black
        case .blue: NSColor(calibratedRed: 0.13, green: 0.33, blue: 0.70, alpha: 1)
        case .red: NSColor(calibratedRed: 0.68, green: 0.15, blue: 0.19, alpha: 1)
        case .green: NSColor(calibratedRed: 0.10, green: 0.40, blue: 0.24, alpha: 1)
        case .purple: NSColor(calibratedRed: 0.39, green: 0.23, blue: 0.62, alpha: 1)
        }
    }

    func matches(_ candidate: NSColor) -> Bool {
        guard let actual = candidate.usingColorSpace(.genericRGB),
              let expected = color.usingColorSpace(.genericRGB) else { return false }
        let tolerance = 0.01
        return abs(actual.redComponent - expected.redComponent) < tolerance
            && abs(actual.greenComponent - expected.greenComponent) < tolerance
            && abs(actual.blueComponent - expected.blueComponent) < tolerance
            && abs(actual.alphaComponent - expected.alphaComponent) < tolerance
    }
}

private struct TextBoxPresetMenu: View {
    let applyFormat: (TextBoxStyle) -> Void
    let style: TextBoxStyle

    @AppStorage(TextBoxPreferences.presetsKey) private var presetData = Data()
    @State private var isNamingPreset = false
    @State private var presetName = ""

    var body: some View {
        let savedPresets = TextBoxPreferences.presets(from: presetData)

        Menu("Presets") {
            ForEach(TextBoxPreset.builtIn) { preset in
                Button(preset.name) { applyFormat(preset.style) }
            }
            if !savedPresets.isEmpty {
                Divider()
                ForEach(savedPresets) { preset in
                    Button(preset.name) { applyFormat(preset.style) }
                }
            }
            Divider()
            Button("Save Current Style…") {
                presetName = ""
                isNamingPreset = true
            }
        }

        if isNamingPreset {
            let canSave = TextBoxPreferences.canAddPreset(named: presetName, to: savedPresets)
            VStack(alignment: .leading, spacing: 6) {
                TextField("Preset Name", text: $presetName)
                    .onSubmit(savePreset)
                if !canSave && !presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("A preset with that name already exists.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Cancel") { isNamingPreset = false }
                    Button("Save", action: savePreset)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func savePreset() {
        guard let updated = TextBoxPreferences.addingPreset(named: presetName, style: style, to: presetData) else { return }
        presetData = updated
        isNamingPreset = false
    }
}

@MainActor
private final class TextBoxPanels: NSObject {
    // The shared AppKit panel can outlive the SwiftUI inspector that opened it.
    @MainActor
    private final class ColorPanelTarget: NSObject {
        weak var owner: TextBoxPanels?

        @objc func changeColor(_ sender: NSColorPanel) {
            owner?.changeColor(sender)
        }
    }

    private static let colorPanelTarget = ColorPanelTarget()

    enum ColorComponent {
        case text, fill

        func color(in style: TextBoxStyle) -> NSColor {
            switch self {
            case .text: style.textColor
            case .fill: style.fill ?? .clear
            }
        }
    }

    private var fontStyle: Binding<TextBoxStyle>?
    private var colorStyle: Binding<TextBoxStyle>?
    private var colorComponent: ColorComponent?
    private var syncingColor = false

    func showFonts(for style: Binding<TextBoxStyle>) {
        fontStyle = style
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(style.wrappedValue.font, isMultiple: false)
        manager.orderFrontFontPanel(nil)
    }

    func showColors(for style: Binding<TextBoxStyle>, component: ColorComponent) {
        colorStyle = style
        colorComponent = component
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        panel.isContinuous = false
        Self.colorPanelTarget.owner = self
        panel.setTarget(Self.colorPanelTarget)
        panel.setAction(#selector(ColorPanelTarget.changeColor(_:)))
        syncColor(component.color(in: style.wrappedValue))
        panel.orderFront(nil)
    }

    func sync(_ style: TextBoxStyle) {
        if NSFontManager.shared.target === self {
            NSFontManager.shared.setSelectedFont(style.font, isMultiple: false)
        }
        if Self.colorPanelTarget.owner === self, let colorComponent, NSColorPanel.shared.isVisible {
            syncColor(colorComponent.color(in: style))
        }
    }

    func detach() {
        let manager = NSFontManager.shared
        if manager.target === self {
            manager.target = nil
            manager.action = #selector(changeFont(_:))
        }
        if Self.colorPanelTarget.owner === self {
            Self.colorPanelTarget.owner = nil
            NSColorPanel.shared.setAction(nil)
            NSColorPanel.shared.setTarget(nil)
        }
        fontStyle = nil
        colorStyle = nil
        colorComponent = nil
    }

    private func syncColor(_ color: NSColor) {
        let panel = NSColorPanel.shared
        guard panel.color != color else { return }
        syncingColor = true
        panel.color = color
        syncingColor = false
    }

    @objc private func changeFont(_ sender: NSFontManager) {
        if let fontStyle {
            var style = fontStyle.wrappedValue
            style.font = sender.convert(style.font)
            fontStyle.wrappedValue = style
        }
    }

    @objc private func changeColor(_ sender: NSColorPanel) {
        guard !syncingColor, let colorComponent, let colorStyle else { return }
        var style = colorStyle.wrappedValue
        switch colorComponent {
        case .text: style.textColor = sender.color
        case .fill: style.fill = sender.color
        }
        colorStyle.wrappedValue = style
    }
}
