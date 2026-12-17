import PreviewCore
import SwiftUI

/// `Aa` appearance and theme popover for EPUB reading controls.
public struct EPUBAppearancePanelView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding public var settings: EPUBAppearanceSettings
    @Binding public var hoverPreviewTheme: EPUBTheme?
    public let isFixedLayout: Bool
    public let onReset: () -> Void

    public init(
        settings: Binding<EPUBAppearanceSettings>,
        hoverPreviewTheme: Binding<EPUBTheme?>,
        isFixedLayout: Bool,
        onReset: @escaping () -> Void
    ) {
        self._settings = settings
        self._hoverPreviewTheme = hoverPreviewTheme
        self.isFixedLayout = isFixedLayout
        self.onReset = onReset
    }

    private var isSystemDark: Bool {
        colorScheme == .dark
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Appearance")
                        .font(.headline)
                    Spacer()
                    Button("Reset to defaults") {
                        hoverPreviewTheme = nil
                        onReset()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // 9-theme swatch grid with live hover preview
                VStack(alignment: .leading, spacing: 6) {
                    Text("Theme")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(EPUBTheme.allCases) { theme in
                            themeSwatchButton(theme)
                        }
                    }
                }

                Divider()

                Group {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Font")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Font", selection: $settings.fontFamily) {
                            ForEach(EPUBFontFamily.allCases) { font in
                                Text(font.displayName).tag(font)
                            }
                        }
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Font Size")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(settings.fontSizePoints.rounded())) pt")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Button {
                                settings.fontSizePoints = max(9, settings.fontSizePoints - 1)
                            } label: {
                                Text("A")
                                    .font(.system(size: 11, weight: .medium))
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("Decrease Font Size")

                            Slider(value: $settings.fontSizePoints, in: 9...36, step: 1)

                            Button {
                                settings.fontSizePoints = min(36, settings.fontSizePoints + 1)
                            } label: {
                                Text("A")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("Increase Font Size")
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Line Spacing")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.2fx", settings.lineSpacing))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            ForEach(EPUBLineSpacingPreset.allCases) { preset in
                                Button(preset.displayName) {
                                    settings.lineSpacing = preset.value
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(abs(settings.lineSpacing - preset.value) < 0.08 ? .accentColor : .secondary)
                            }
                        }
                        Slider(value: $settings.lineSpacing, in: 1.15...2.4, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Margins")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Margins", selection: $settings.marginPreset) {
                            ForEach(EPUBMarginPreset.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    Divider()

                    Toggle("Justification", isOn: $settings.justified)
                    Toggle("Hyphenation", isOn: $settings.hyphenation)
                    Toggle("Use book styles", isOn: $settings.useBookStyles)
                    Toggle("Show cover alone", isOn: $settings.showCoverAlone)
                }
                .disabled(isFixedLayout)
                .opacity(isFixedLayout ? 0.5 : 1)

                if isFixedLayout {
                    Text("Fixed-layout book: only background theme is adjustable.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
        .frame(width: 296, height: 520)
    }

    private func themeSwatchButton(_ theme: EPUBTheme) -> some View {
        let palette = theme.palette(isSystemDark: isSystemDark)
        let isSelected = settings.theme == theme
        let isHighContrast = contrast == .increased
        let borderWidth: CGFloat = isSelected ? (isHighContrast ? 2.5 : 2) : (isHighContrast ? 1.5 : 1)

        return Button {
            if reduceMotion {
                hoverPreviewTheme = nil
                settings.selectTheme(theme)
            } else {
                withAnimation(.easeOut(duration: 0.14)) {
                    hoverPreviewTheme = nil
                    settings.selectTheme(theme)
                }
            }
        } label: {
            VStack(spacing: 3) {
                if theme == .auto {
                    HStack(spacing: 0) {
                        Color.white
                        Color(epubHex: "#0E0E10")
                    }
                    .frame(height: 22)
                    .overlay(
                        Text("Aa")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(epubHex: palette.swatchColorHex))
                        .frame(height: 22)
                        .overlay(
                            Text("Aa")
                                .font(.system(size: 12, weight: palette.usesBoldWeight ? .bold : .medium))
                                .foregroundStyle(Color(epubHex: palette.textHex))
                        )
                }
                Text(theme.displayName)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isSelected ? 0.08 : 0.0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color.primary.opacity(isHighContrast ? 0.45 : 0.16),
                        lineWidth: borderWidth
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoverPreviewTheme = hovering ? theme : (hoverPreviewTheme == theme ? nil : hoverPreviewTheme)
        }
        .accessibilityLabel("\(theme.displayName) theme")
    }
}

private extension Color {
    init(epubHex: String) {
        let cleaned = epubHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}
