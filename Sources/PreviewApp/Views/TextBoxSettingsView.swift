import AppKit
import PreviewPDF
import SwiftUI

struct TextBoxSettingsView: View {
    @State private var style = TextBoxPreferences.load()
    @State private var presets = TextBoxPreferences.loadAllPresets()
    @State private var conflictNotice: String?

    var body: some View {
        Form {
            Section("Default Text Box") {
                TextBoxFormatControls(
                    style: $style,
                    conflictNotice: conflictNotice,
                    onSetTextColor: { color in
                        var rng = SystemRandomNumberGenerator()
                        var next = style
                        next.textColor = color
                        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(next, adjustingTextWhenConflicting: false, using: &rng)
                        style = sanitized
                        conflictNotice = notice
                    },
                    onSetFillColor: { fill in
                        var rng = SystemRandomNumberGenerator()
                        var next = style
                        next.fill = fill
                        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(next, adjustingTextWhenConflicting: true, using: &rng)
                        style = sanitized
                        conflictNotice = notice
                    },
                    onApplyPreset: { preset in
                        var rng = SystemRandomNumberGenerator()
                        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(preset.style, adjustingTextWhenConflicting: true, using: &rng)
                        style = sanitized
                        conflictNotice = notice
                    },
                    onDismissNotice: { conflictNotice = nil }
                )
            }
            if !presets.isEmpty {
                Section("Presets") {
                    ForEach(presets) { preset in
                        LabeledContent(preset.name) {
                            HStack {
                                Button("Use as Default") {
                                    style = preset.style
                                }
                                if presets.count > 1 {
                                    Button("Remove", role: .destructive) {
                                        if let updated = TextBoxPreferences.deletePreset(id: preset.id) {
                                            presets = updated
                                        }
                                    }
                                    .accessibilityLabel("Remove \(preset.name) preset")
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button("Reset Presets to Defaults") {
                        presets = TextBoxPreferences.resetPresets()
                        style = TextBoxPreferences.load()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            style = TextBoxPreferences.load()
            presets = TextBoxPreferences.loadAllPresets()
        }
        .onChange(of: style) { _, updated in
            TextBoxPreferences.save(updated)
            presets = TextBoxPreferences.loadAllPresets()
        }
    }
}

struct TextBoxFormatControls: View {
    @Binding var style: TextBoxStyle
    var inspection: WorkspaceSessionController.TextBoxInspectionState? = nil
    var conflictNotice: String? = nil
    var onApplyFormat: (((inout TextBoxStyle) -> Void) -> Void)? = nil
    var onSetTextColor: ((NSColor) -> Void)? = nil
    var onSetFillColor: ((NSColor?) -> Void)? = nil
    var onApplyPreset: ((TextBoxPreset) -> Void)? = nil
    var onDismissNotice: (() -> Void)? = nil
    var onHoldBegin: (() -> Void)? = nil
    var onHoldStep: ((CGFloat, Bool) -> Void)? = nil
    var onHoldEnd: ((String) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var panels = TextBoxPanels()
    @State private var presets = TextBoxPreferences.loadAllPresets()
    @State private var recentFonts = TextBoxPreferences.loadRecentFontNames()
    @State private var textPalette = TextBoxPreferences.loadTextPalette()
    @State private var fillPalette = TextBoxPreferences.loadFillPalette()

    @State private var isFontPopoverPresented = false
    @State private var fontSearchQuery = ""
    @State private var sizeText = ""
    @State private var editingPresetRenameID: UUID?
    @State private var presetRenameDraft = ""
    @State private var localNotice: String?

    private var isFontMixed: Bool { inspection?.isFontMixed ?? false }
    private var isSizeMixed: Bool { inspection?.isSizeMixed ?? false }
    private var isTextColorMixed: Bool { inspection?.isTextColorMixed ?? false }
    private var isAlignmentMixed: Bool { inspection?.isAlignmentMixed ?? false }
    private var isFillMixed: Bool { inspection?.isFillMixed ?? false }
    private var isBorderEnabledMixed: Bool { inspection?.isBorderEnabledMixed ?? false }
    private var isBorderWidthMixed: Bool { inspection?.isBorderWidthMixed ?? false }
    private var isDashedMixed: Bool { inspection?.isDashedMixed ?? false }

    private var effectiveBorderEnabled: Bool {
        !isBorderEnabledMixed && style.borderWidth > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            fontDropdownSection
            sizeStepperSection
            Divider().opacity(0.4)
            presetSection
            Divider().opacity(0.4)
            textColorPaletteSection
            alignmentSection
            Divider().opacity(0.4)
            fillPaletteSection
            if let notice = conflictNotice ?? localNotice {
                inlineConflictBanner(notice)
            }
            Divider().opacity(0.4)
            borderSection
            dashedBorderSection
        }
        .onAppear {
            refreshCatalogs()
            syncSizeField()
        }
        .onChange(of: style) { _, updated in
            panels.sync(updated)
            presets = TextBoxPreferences.loadAllPresets()
            syncSizeField()
        }
        .onDisappear { panels.detach() }
    }

    // MARK: - 1. Font Dropdown

    private var fontDropdownSection: some View {
        let missing = isFontMissing(style.font)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    isFontPopoverPresented.toggle()
                } label: {
                    HStack {
                        Text(isFontMixed ? "Mixed Fonts" : (style.font.displayName ?? style.font.fontName))
                            .font(isFontMixed ? .body : Font(style.font.withSize(12)))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(strokeHighlightColor, lineWidth: strokeHairlineWidth)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Font")
                .accessibilityValue(isFontMixed ? "Mixed" : (style.font.displayName ?? style.font.fontName))
                .help("Choose font family and face")
                .popover(isPresented: $isFontPopoverPresented, arrowEdge: .leading) {
                    fontPickerPopover
                }

                Button("More Fonts…") {
                    panels.showFonts(for: $style) { fontName in
                        recentFonts = TextBoxPreferences.recordRecentFontName(fontName)
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("More Fonts")
                .help("Open native Font Panel")
            }

            if missing && !isFontMixed {
                Label("Missing font “\(style.font.fontName)” — showing fallback", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Missing font fallback for \(style.font.fontName)")
            }
        }
    }

    private var fontPickerPopover: some View {
        let faces = filteredFontFaces()
        let recents = recentFontItems()
        return VStack(alignment: .leading, spacing: 6) {
            TextField("Search fonts…", text: $fontSearchQuery)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search installed fonts")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !recents.isEmpty && fontSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Recently Used")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.top, 2)
                        ForEach(recents, id: \.postScriptName) { item in
                            fontRowButton(item)
                        }
                        Divider().padding(.vertical, 3)
                    }

                    Text("All Installed Fonts")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                    ForEach(faces, id: \.postScriptName) { item in
                        fontRowButton(item)
                    }
                }
            }
            .frame(width: 240, height: 260)

            Divider()
            Button("More Fonts…") {
                isFontPopoverPresented = false
                panels.showFonts(for: $style) { fontName in
                    recentFonts = TextBoxPreferences.recordRecentFontName(fontName)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
    }

    private func fontRowButton(_ item: FontFaceEntry) -> some View {
        let isCurrent = !isFontMixed && style.font.fontName == item.postScriptName
        return Button {
            selectFont(postScriptName: item.postScriptName)
            isFontPopoverPresented = false
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCurrent ? "checkmark" : "")
                    .frame(width: 12)
                    .font(.caption2.weight(.semibold))
                Text(item.displayTitle)
                    .font(Font(item.previewFont))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isCurrent ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.displayTitle)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    // MARK: - 2. Size - / Field / +

    private var sizeStepperSection: some View {
        HStack(spacing: 6) {
            Text("Size")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)

            RepeatActionButton(
                symbol: "minus",
                label: "Decrease Font Size",
                helpText: "Decrease font size (Option = 0.5 pt, Shift = 10 pt)",
                isDisabled: !isSizeMixed && style.font.pointSize <= 4,
                onStart: { onHoldBegin?() },
                onStep: { applySizeDelta(-sizeStepForCurrentModifiers()) },
                onEnd: { onHoldEnd?("Resize Font") }
            )

            TextField("", text: $sizeText)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .frame(width: 54)
                .accessibilityLabel("Font Size")
                .accessibilityValue(isSizeMixed ? "Mixed" : "\(formattedNumber(style.font.pointSize)) points")
                .onSubmit {
                    if let parsed = Double(sizeText.replacingOccurrences(of: ",", with: ".")) {
                        let clamped = min(400, max(4, parsed))
                        applyFormat { format in
                            let rounded = (clamped * 2).rounded() / 2
                            format.font = NSFont(descriptor: format.font.fontDescriptor, size: CGFloat(rounded))
                                ?? format.font.withSize(CGFloat(rounded))
                        }
                    }
                    syncSizeField()
                }

            RepeatActionButton(
                symbol: "plus",
                label: "Increase Font Size",
                helpText: "Increase font size (Option = 0.5 pt, Shift = 10 pt)",
                isDisabled: !isSizeMixed && style.font.pointSize >= 400,
                onStart: { onHoldBegin?() },
                onStep: { applySizeDelta(sizeStepForCurrentModifiers()) },
                onEnd: { onHoldEnd?("Resize Font") }
            )
        }
    }

    // MARK: - 3. Preset Dropdown + Set as New Default

    private var presetSection: some View {
        let matched = inspection?.isAnyMixed == true ? nil : TextBoxPreferences.matchingPreset(for: style, in: presets)
        let defaultPreset = TextBoxPreferences.currentDefaultPreset(in: presets)
        let isDefault = !(inspection?.isAnyMixed ?? false)
            && TextBoxPreferences.isCurrentDefault(style, in: presets)
        let title = inspection?.isAnyMixed == true ? "Mixed" : (matched?.name ?? "Custom")

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(presets) { preset in
                        let isMatched = matched?.id == preset.id
                        let isDef = defaultPreset?.id == preset.id
                        Button {
                            applyPresetChoice(preset)
                        } label: {
                            let label = isDef ? "\(preset.name) (Default)" : preset.name
                            if isMatched {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                    if let matched {
                        Divider()
                        Button("Rename “\(matched.name)”…") {
                            presetRenameDraft = matched.name
                            editingPresetRenameID = matched.id
                        }
                        Button("Delete “\(matched.name)”", role: .destructive) {
                            if let updated = TextBoxPreferences.deletePreset(id: matched.id) {
                                presets = updated
                            }
                        }
                        .disabled(presets.count <= 1)
                    }
                    Divider()
                    Button("Reset Presets to Defaults") {
                        presets = TextBoxPreferences.resetPresets()
                    }
                } label: {
                    HStack {
                        Text(title)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(strokeHighlightColor, lineWidth: strokeHairlineWidth)
                    }
                }
                .accessibilityLabel("Preset")
                .accessibilityValue(title)
                .help("Choose or manage text box presets")

                Button("Set as new default") {
                    var rng = SystemRandomNumberGenerator()
                    let res = TextBoxPreferences.setAsNewDefault(style: style, rng: &rng)
                    presets = res.presets
                    if let notice = res.notice {
                        localNotice = notice
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isDefault || (inspection?.isAnyMixed ?? false))
                .opacity(isDefault ? 0.5 : 1.0)
                .accessibilityLabel("Set as new default preset")
                .help(isDefault ? "Current style is already the default preset" : "Save current style as default for new text boxes")
            }

            if let renameID = editingPresetRenameID {
                HStack(spacing: 4) {
                    TextField("Preset Name", text: $presetRenameDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { commitPresetRename(id: renameID) }
                    Button("Save") { commitPresetRename(id: renameID) }
                        .buttonStyle(.borderedProminent)
                    Button("Cancel") { editingPresetRenameID = nil }
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    // MARK: - 4. Text Colors (Vertical List)

    private var textColorPaletteSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Text Color")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    guard textPalette.count < TextBoxPreferences.maxPaletteCount else { return }
                    panels.showColorPanel(initial: style.textColor) { chosen in
                        textPalette.append(chosen)
                        TextBoxPreferences.saveTextPalette(textPalette)
                        applyTextColorChoice(chosen)
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .disabled(textPalette.count >= TextBoxPreferences.maxPaletteCount)
                .accessibilityLabel("Add Text Color")
                .help(textPalette.count >= TextBoxPreferences.maxPaletteCount ? "Maximum 12 colors" : "Add text color via Color Panel")

                Button("Reset") {
                    textPalette = TextBoxPreferences.resetTextPalette()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .accessibilityLabel("Reset Text Colors")
                .help("Restore factory text colors")
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(textPalette.enumerated()), id: \.offset) { index, color in
                    let isSelected = !isTextColorMixed && TextBoxColorMath.colorsEqual(style.textColor, color)
                    HStack(spacing: 6) {
                        Button {
                            applyTextColorChoice(color)
                        } label: {
                            ColorSwatchRow(
                                color: color,
                                label: colorAccessibilityName(color),
                                isSelected: isSelected,
                                highContrast: colorSchemeContrast == .increased
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Text Color \(index + 1): \(colorAccessibilityName(color))")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .contextMenu {
                            Button("Edit Color…") { editTextPaletteColor(at: index) }
                            if textPalette.count > 1 {
                                Button("Remove Color", role: .destructive) { removeTextPaletteColor(at: index) }
                            }
                        }

                        if isSelected {
                            Button {
                                editTextPaletteColor(at: index)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Edit Selected Text Color")
                            .help("Edit this color in Color Panel")
                        }
                    }
                }
            }

            Button("More Colors…") {
                panels.showColors(for: $style, component: .text) { chosen in
                    applyTextColorChoice(chosen)
                }
            }
            .buttonStyle(.borderless)
            .font(.caption2)
            .accessibilityLabel("More Text Colors")
            .help("Open native Color Panel for text color")
        }
    }

    // MARK: - 5. Alignment (3 Buttons)

    private var alignmentSection: some View {
        let current = isAlignmentMixed ? nil : style.alignment
        return HStack(spacing: 6) {
            Text("Alignment")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                alignmentButton(.left, symbol: "text.alignleft", label: "Align Left", active: current == .left)
                alignmentButton(.center, symbol: "text.aligncenter", label: "Align Center", active: current == .center)
                alignmentButton(.right, symbol: "text.alignright", label: "Align Right", active: current == .right)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func alignmentButton(_ alignment: NSTextAlignment, symbol: String, label: String, active: Bool) -> some View {
        Button {
            applyFormat { $0.alignment = alignment }
        } label: {
            Image(systemName: symbol)
                .frame(width: 28, height: 22)
                .background(
                    active ? Color.accentColor.opacity(0.22) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(active ? Color.accentColor : strokeHighlightColor, lineWidth: active ? 1.5 : strokeHairlineWidth)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
    }

    // MARK: - 6. Fill (Own Vertical List + None)

    private var fillPaletteSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    guard fillPalette.count < TextBoxPreferences.maxPaletteCount else { return }
                    panels.showColorPanel(initial: style.fill ?? .white) { chosen in
                        fillPalette.append(chosen)
                        TextBoxPreferences.saveFillPalette(fillPalette)
                        applyFillColorChoice(chosen)
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .disabled(fillPalette.count >= TextBoxPreferences.maxPaletteCount)
                .accessibilityLabel("Add Fill Color")
                .help(fillPalette.count >= TextBoxPreferences.maxPaletteCount ? "Maximum 12 colors" : "Add fill color via Color Panel")

                Button("Reset") {
                    fillPalette = TextBoxPreferences.resetFillPalette()
                }
                .buttonStyle(.borderless)
                .font(.caption2)
                .accessibilityLabel("Reset Fill Colors")
                .help("Restore factory fill colors")
            }

            VStack(alignment: .leading, spacing: 4) {
                let isNoneSelected = !isFillMixed && style.fill == nil
                Button {
                    applyFillColorChoice(nil)
                } label: {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(Color.clear)
                                .frame(width: 16, height: 16)
                                .overlay {
                                    Circle().strokeBorder(.secondary.opacity(0.6), lineWidth: 1)
                                }
                            Image(systemName: "line.diagonal")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            if isNoneSelected {
                                Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                                    .frame(width: 20, height: 20)
                            }
                        }
                        Text("None")
                            .font(.caption2)
                        Spacer(minLength: 0)
                        if isNoneSelected {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("No Fill")
                .accessibilityAddTraits(isNoneSelected ? .isSelected : [])
                .help("Transparent fill (no background color)")

                ForEach(Array(fillPalette.enumerated()), id: \.offset) { index, color in
                    let isSelected = !isFillMixed && style.fill.map { TextBoxColorMath.colorsEqual($0, color) } == true
                    HStack(spacing: 6) {
                        Button {
                            applyFillColorChoice(color)
                        } label: {
                            ColorSwatchRow(
                                color: color,
                                label: colorAccessibilityName(color),
                                isSelected: isSelected,
                                highContrast: colorSchemeContrast == .increased
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fill Color \(index + 1): \(colorAccessibilityName(color))")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .contextMenu {
                            Button("Edit Color…") { editFillPaletteColor(at: index) }
                            if fillPalette.count > 1 {
                                Button("Remove Color", role: .destructive) { removeFillPaletteColor(at: index) }
                            }
                        }

                        if isSelected {
                            Button {
                                editFillPaletteColor(at: index)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Edit Selected Fill Color")
                            .help("Edit this fill color in Color Panel")
                        }
                    }
                }
            }

            Button("More Colors…") {
                panels.showColors(for: $style, component: .fill) { chosen in
                    applyFillColorChoice(chosen)
                }
            }
            .buttonStyle(.borderless)
            .font(.caption2)
            .accessibilityLabel("More Fill Colors")
            .help("Open native Color Panel for fill color")
        }
    }

    private func inlineConflictBanner(_ notice: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.secondary)
            Text(notice)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                localNotice = nil
                onDismissNotice?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss color adjustment note")
        }
        .padding(6)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel(notice)
    }

    // MARK: - 7. Border: - | Toggle | +

    private var borderSection: some View {
        let disabledSteppers = !effectiveBorderEnabled || (!isBorderWidthMixed && style.borderWidth <= 0)
        return HStack(spacing: 6) {
            Text("Border")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)

            RepeatActionButton(
                symbol: "minus",
                label: "Decrease Border Width",
                helpText: "Decrease border width (Shift = 2 pt)",
                isDisabled: disabledSteppers || (!isBorderWidthMixed && style.borderWidth <= 0.5),
                onStart: { onHoldBegin?() },
                onStep: { applyBorderWidthDelta(-borderStepForCurrentModifiers()) },
                onEnd: { onHoldEnd?("Change Border Width") }
            )

            Button {
                toggleBorderOnOff()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: effectiveBorderEnabled ? "square" : "square.slash")
                        .font(.caption2)
                    Text(isBorderEnabledMixed ? "Mixed" : (effectiveBorderEnabled ? "\(formattedNumber(style.borderWidth)) pt" : "Off"))
                        .font(.caption2.monospacedDigit())
                }
                .frame(minWidth: 56, minHeight: 22)
                .background(
                    effectiveBorderEnabled ? Color.accentColor.opacity(0.2) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(effectiveBorderEnabled ? Color.accentColor : strokeHighlightColor, lineWidth: effectiveBorderEnabled ? 1.5 : strokeHairlineWidth)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Border on/off")
            .accessibilityValue(isBorderEnabledMixed ? "Mixed" : (effectiveBorderEnabled ? "\(formattedNumber(style.borderWidth)) pt" : "Off"))
            .help("Border on/off")

            RepeatActionButton(
                symbol: "plus",
                label: "Increase Border Width",
                helpText: "Increase border width (Shift = 2 pt)",
                isDisabled: disabledSteppers || (!isBorderWidthMixed && style.borderWidth >= 20),
                onStart: { onHoldBegin?() },
                onStep: { applyBorderWidthDelta(borderStepForCurrentModifiers()) },
                onEnd: { onHoldEnd?("Change Border Width") }
            )
        }
    }

    // MARK: - 8. Dashed Border Toggle

    private var dashedBorderSection: some View {
        let dashedOn = !isDashedMixed && !style.borderDash.isEmpty
        return HStack {
            Toggle(isOn: Binding(
                get: { dashedOn },
                set: { newValue in
                    applyFormat { format in
                        guard format.borderWidth > 0 else { return }
                        format.borderDash = newValue
                            ? TextBoxStyle.scaledDashPattern(forLineWidth: format.borderWidth)
                            : []
                    }
                }
            )) {
                Label("Dashed", systemImage: "rectangle.dashed")
                    .font(.caption)
            }
            .toggleStyle(.button)
            .disabled(!effectiveBorderEnabled)
            .accessibilityLabel("Dashed Border")
            .accessibilityValue(isDashedMixed ? "Mixed" : (dashedOn ? "On" : "Off"))
            .help("Toggle dashed border pattern")
        }
    }

    // MARK: - Helpers & Actions

    private var strokeHighlightColor: Color {
        colorSchemeContrast == .increased ? Color.primary.opacity(0.55) : Color.primary.opacity(0.18)
    }

    private var strokeHairlineWidth: CGFloat {
        colorSchemeContrast == .increased ? 1.25 : 0.75
    }

    private func refreshCatalogs() {
        presets = TextBoxPreferences.loadAllPresets()
        recentFonts = TextBoxPreferences.loadRecentFontNames()
        textPalette = TextBoxPreferences.loadTextPalette()
        fillPalette = TextBoxPreferences.loadFillPalette()
    }

    private func syncSizeField() {
        sizeText = isSizeMixed ? "—" : formattedNumber(style.font.pointSize)
    }

    private func formattedNumber(_ value: CGFloat) -> String {
        let d = Double(value)
        if abs(d - d.rounded()) < 0.05 {
            return String(Int(d.rounded()))
        }
        return String(format: "%.1f", d)
    }

    private func sizeStepForCurrentModifiers() -> CGFloat {
        let flags = NSApp?.currentEvent?.modifierFlags ?? []
        if flags.contains(.shift) { return 10 }
        if flags.contains(.option) { return 0.5 }
        return 1
    }

    private func borderStepForCurrentModifiers() -> CGFloat {
        let flags = NSApp?.currentEvent?.modifierFlags ?? []
        return flags.contains(.shift) ? 2 : 0.5
    }

    private func applySizeDelta(_ delta: CGFloat) {
        if let onHoldStep {
            onHoldStep(delta, false)
            return
        }
        applyFormat { format in
            let next = min(400, max(4, format.font.pointSize + delta))
            let rounded = (next * 2).rounded() / 2
            format.font = NSFont(descriptor: format.font.fontDescriptor, size: rounded) ?? format.font.withSize(rounded)
        }
    }

    private func applyBorderWidthDelta(_ delta: CGFloat) {
        if let onHoldStep {
            onHoldStep(delta, true)
            return
        }
        applyFormat { format in
            guard format.borderWidth > 0 else { return }
            let next = min(20, max(0.5, format.borderWidth + delta))
            let rounded = (next * 2).rounded() / 2
            format.borderWidth = rounded
            TextBoxPreferences.saveLastBorderWidth(rounded)
            if !format.borderDash.isEmpty {
                format.borderDash = TextBoxStyle.scaledDashPattern(forLineWidth: rounded)
            }
        }
    }

    private func toggleBorderOnOff() {
        let turnOn = !effectiveBorderEnabled
        if turnOn {
            let restoredWidth = TextBoxPreferences.lastBorderWidth()
            applyFormat { format in
                format.borderWidth = restoredWidth
                if format.borderColor == nil {
                    format.borderColor = format.textColor
                }
            }
        } else {
            if style.borderWidth > 0 {
                TextBoxPreferences.saveLastBorderWidth(style.borderWidth)
            }
            applyFormat { format in
                if format.borderWidth > 0 {
                    TextBoxPreferences.saveLastBorderWidth(format.borderWidth)
                }
                format.borderWidth = 0
                format.borderDash = []
            }
        }
    }

    private func selectFont(postScriptName: String) {
        applyFormat { format in
            if let f = NSFont(name: postScriptName, size: format.font.pointSize) {
                format.font = f
            }
        }
        recentFonts = TextBoxPreferences.recordRecentFontName(postScriptName)
    }

    private func applyTextColorChoice(_ color: NSColor) {
        if let onSetTextColor {
            onSetTextColor(color)
            return
        }
        var rng = SystemRandomNumberGenerator()
        applyFormat { format in
            format.textColor = color
            let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(format, adjustingTextWhenConflicting: false, using: &rng)
            format = sanitized
            localNotice = notice
        }
    }

    private func applyFillColorChoice(_ fill: NSColor?) {
        if let onSetFillColor {
            onSetFillColor(fill)
            return
        }
        var rng = SystemRandomNumberGenerator()
        applyFormat { format in
            format.fill = fill
            let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(format, adjustingTextWhenConflicting: true, using: &rng)
            format = sanitized
            localNotice = notice
        }
    }

    private func applyPresetChoice(_ preset: TextBoxPreset) {
        if let onApplyPreset {
            onApplyPreset(preset)
            return
        }
        var rng = SystemRandomNumberGenerator()
        let (sanitized, notice) = TextBoxPreferences.sanitizeStyle(preset.style, adjustingTextWhenConflicting: true, using: &rng)
        applyFormat { $0 = sanitized }
        localNotice = notice
    }

    private func editTextPaletteColor(at index: Int) {
        guard textPalette.indices.contains(index) else { return }
        panels.showColorPanel(initial: textPalette[index]) { chosen in
            guard textPalette.indices.contains(index) else { return }
            textPalette[index] = chosen
            TextBoxPreferences.saveTextPalette(textPalette)
            applyTextColorChoice(chosen)
        }
    }

    private func removeTextPaletteColor(at index: Int) {
        guard textPalette.count > 1, textPalette.indices.contains(index) else { return }
        textPalette.remove(at: index)
        TextBoxPreferences.saveTextPalette(textPalette)
    }

    private func editFillPaletteColor(at index: Int) {
        guard fillPalette.indices.contains(index) else { return }
        panels.showColorPanel(initial: fillPalette[index]) { chosen in
            guard fillPalette.indices.contains(index) else { return }
            fillPalette[index] = chosen
            TextBoxPreferences.saveFillPalette(fillPalette)
            applyFillColorChoice(chosen)
        }
    }

    private func removeFillPaletteColor(at index: Int) {
        guard fillPalette.count > 1, fillPalette.indices.contains(index) else { return }
        fillPalette.remove(at: index)
        TextBoxPreferences.saveFillPalette(fillPalette)
    }

    private func commitPresetRename(id: UUID) {
        if let updated = TextBoxPreferences.renamePreset(id: id, to: presetRenameDraft) {
            presets = updated
            editingPresetRenameID = nil
        }
    }

    private func applyFormat(_ change: (inout TextBoxStyle) -> Void) {
        if let onApplyFormat {
            onApplyFormat(change)
        } else {
            change(&style)
        }
    }

    // MARK: - Installed Font Enumeration

    private struct FontFaceEntry {
        let postScriptName: String
        let displayTitle: String
        let previewFont: NSFont
    }

    private func allFontFaces() -> [FontFaceEntry] {
        var entries: [FontFaceEntry] = []
        let manager = NSFontManager.shared
        for family in manager.availableFontFamilies.sorted() {
            guard let members = manager.availableMembers(ofFontFamily: family) else { continue }
            for member in members {
                guard let psName = member.first as? String else { continue }
                let faceName = (member.count > 1 ? member[1] as? String : nil) ?? ""
                let title = faceName.isEmpty || faceName == "Regular" ? family : "\(family) — \(faceName)"
                if let font = NSFont(name: psName, size: 12) {
                    entries.append(FontFaceEntry(postScriptName: psName, displayTitle: title, previewFont: font))
                }
            }
        }
        return entries
    }

    private func recentFontItems() -> [FontFaceEntry] {
        recentFonts.compactMap { psName in
            guard let font = NSFont(name: psName, size: 12) else { return nil }
            let title = font.displayName ?? psName
            return FontFaceEntry(postScriptName: psName, displayTitle: title, previewFont: font)
        }
    }

    private func filteredFontFaces() -> [FontFaceEntry] {
        let q = fontSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = allFontFaces()
        guard !q.isEmpty else { return all }
        return all.filter { $0.displayTitle.lowercased().contains(q) || $0.postScriptName.lowercased().contains(q) }
    }

    private func isFontMissing(_ font: NSFont) -> Bool {
        guard let fam = font.familyName else { return true }
        return !NSFontManager.shared.availableFontFamilies.contains(fam)
    }

    private func colorAccessibilityName(_ color: NSColor) -> String {
        let c = TextBoxColorMath.sRGBComponents(color)
        return String(format: "R%.0f%% G%.0f%% B%.0f%% A%.0f%%", c.r * 100, c.g * 100, c.b * 100, c.a * 100)
    }
}

// MARK: - Subcomponents

private struct ColorSwatchRow: View {
    let color: NSColor
    let label: String
    let isSelected: Bool
    let highContrast: Bool

    var body: some View {
        let lum = TextBoxColorMath.relativeLuminance(color)
        let checkmarkColor: Color = lum > 0.55 ? .black : .white
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Color(nsColor: color))
                    .frame(width: 18, height: 18)
                    .overlay {
                        Circle().strokeBorder(Color.primary.opacity(highContrast ? 0.55 : 0.25), lineWidth: highContrast ? 1.2 : 0.6)
                    }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(checkmarkColor)
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .frame(width: 23, height: 23)
                }
            }
            Text(label)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
    }
}

private struct RepeatActionButton: View {
    let symbol: String
    let label: String
    let helpText: String
    let isDisabled: Bool
    let onStart: () -> Void
    let onStep: () -> Void
    let onEnd: () -> Void

    @State private var isPressing = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .frame(width: 22, height: 22)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.75)
            }
            .opacity(isDisabled ? 0.4 : 1.0)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isDisabled, !isPressing else { return }
                        isPressing = true
                        onStart()
                        onStep()
                        repeatTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(380))
                            while !Task.isCancelled && isPressing {
                                onStep()
                                try? await Task.sleep(for: .milliseconds(75))
                            }
                        }
                    }
                    .onEnded { _ in
                        guard isPressing else { return }
                        isPressing = false
                        repeatTask?.cancel()
                        repeatTask = nil
                        onEnd()
                    }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityAction {
                guard !isDisabled else { return }
                onStart()
                onStep()
                onEnd()
            }
            .help(helpText)
    }
}

// MARK: - Native NSFontPanel / NSColorPanel Sync Coordinator

@MainActor
private final class TextBoxPanels: NSObject {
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
    private var fontPickedCallback: ((String) -> Void)?
    private var colorStyle: Binding<TextBoxStyle>?
    private var colorComponent: ColorComponent?
    private var colorChosenCallback: ((NSColor) -> Void)?
    private var syncingColor = false

    func showFonts(for style: Binding<TextBoxStyle>, onFontChanged: ((String) -> Void)? = nil) {
        fontStyle = style
        fontPickedCallback = onFontChanged
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(style.wrappedValue.font, isMultiple: false)
        manager.orderFrontFontPanel(nil)
    }

    func showColors(for style: Binding<TextBoxStyle>, component: ColorComponent, onColorChanged: ((NSColor) -> Void)? = nil) {
        colorStyle = style
        colorComponent = component
        colorChosenCallback = onColorChanged
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        panel.isContinuous = false
        Self.colorPanelTarget.owner = self
        panel.setTarget(Self.colorPanelTarget)
        panel.setAction(#selector(ColorPanelTarget.changeColor(_:)))
        syncColor(component.color(in: style.wrappedValue))
        panel.orderFront(nil)
    }

    func showColorPanel(initial: NSColor, onChoose: @escaping (NSColor) -> Void) {
        colorStyle = nil
        colorComponent = nil
        colorChosenCallback = onChoose
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        panel.isContinuous = false
        Self.colorPanelTarget.owner = self
        panel.setTarget(Self.colorPanelTarget)
        panel.setAction(#selector(ColorPanelTarget.changeColor(_:)))
        syncColor(initial)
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
        fontPickedCallback = nil
        colorStyle = nil
        colorComponent = nil
        colorChosenCallback = nil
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
            let converted = sender.convert(style.font)
            style.font = converted
            fontStyle.wrappedValue = style
            fontPickedCallback?(converted.fontName)
        }
    }

    @objc private func changeColor(_ sender: NSColorPanel) {
        guard !syncingColor else { return }
        if let colorChosenCallback, colorStyle == nil {
            colorChosenCallback(sender.color)
            return
        }
        if let colorChosenCallback {
            colorChosenCallback(sender.color)
            return
        }
        guard let colorComponent, let colorStyle else { return }
        var style = colorStyle.wrappedValue
        switch colorComponent {
        case .text: style.textColor = sender.color
        case .fill: style.fill = sender.color
        }
        colorStyle.wrappedValue = style
    }
}
