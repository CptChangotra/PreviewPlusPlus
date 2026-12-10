import AppKit
import PreviewPDF
import SwiftUI

/// Live floating mini-pane bulging out from the right side to edit FreeText annotations
/// (text, font family, size, bold/italic, alignment, color, and background fill) in real time.
struct FreeTextInspectorMiniPane: View {
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        if let editing = session.activeFreeTextSession {
            let styleBinding = Binding<PDFFreeTextStyle>(
                get: { session.activeFreeTextSession?.style ?? editing.style },
                set: { session.updateActiveFreeText(style: $0) }
            )
            let panelShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "textformat")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 27, height: 27)
                        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Text Format")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Appearance")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 2)
                    TextBoxPresetMenu(style: styleBinding)
                    Button {
                        session.deleteActiveFreeText()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AppSurfaceColors.sidebarLabel)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help("Delete Text Box")

                    Button("Done") {
                        session.finishFreeTextEditing()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("FONT")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Picker("Font", selection: Binding(
                            get: { styleBinding.wrappedValue.fontFamily },
                            set: {
                                var next = styleBinding.wrappedValue
                                next.fontFamily = $0
                                styleBinding.wrappedValue = next
                            }
                        )) {
                            ForEach(PDFFontFamily.allCases) { family in
                                Text(family.displayName).tag(family)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 1, height: 34)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("SIZE")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 3) {
                            Button {
                                var next = styleBinding.wrappedValue
                                next.fontSize = max(9, next.fontSize - 1)
                                styleBinding.wrappedValue = next
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 19, height: 20)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .accessibilityLabel("Decrease font size")

                            Text("\(Int(styleBinding.wrappedValue.fontSize)) pt")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .frame(width: 36)

                            Button {
                                var next = styleBinding.wrappedValue
                                next.fontSize = min(64, next.fontSize + 1)
                                styleBinding.wrappedValue = next
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 19, height: 20)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .accessibilityLabel("Increase font size")
                        }
                    }
                }

                HStack(spacing: 5) {
                    formatToggleButton(
                        icon: "bold",
                        isSelected: styleBinding.wrappedValue.isBold
                    ) {
                        var next = styleBinding.wrappedValue
                        next.isBold.toggle()
                        styleBinding.wrappedValue = next
                    }

                    formatToggleButton(
                        icon: "italic",
                        isSelected: styleBinding.wrappedValue.isItalic
                    ) {
                        var next = styleBinding.wrappedValue
                        next.isItalic.toggle()
                        styleBinding.wrappedValue = next
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(0.15))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)

                    formatToggleButton(
                        icon: "text.alignleft",
                        isSelected: styleBinding.wrappedValue.alignment == .left
                    ) {
                        var next = styleBinding.wrappedValue
                        next.alignment = .left
                        styleBinding.wrappedValue = next
                    }
                    formatToggleButton(
                        icon: "text.aligncenter",
                        isSelected: styleBinding.wrappedValue.alignment == .center
                    ) {
                        var next = styleBinding.wrappedValue
                        next.alignment = .center
                        styleBinding.wrappedValue = next
                    }
                    formatToggleButton(
                        icon: "text.alignright",
                        isSelected: styleBinding.wrappedValue.alignment == .right
                    ) {
                        var next = styleBinding.wrappedValue
                        next.alignment = .right
                        styleBinding.wrappedValue = next
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(0.15))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)

                    formatToggleButton(
                        icon: "rectangle.fill",
                        isSelected: styleBinding.wrappedValue.hasBackgroundFill
                    ) {
                        var next = styleBinding.wrappedValue
                        next.hasBackgroundFill.toggle()
                        styleBinding.wrappedValue = next
                    }
                    .help("Toggle paper background fill")
                }
                .padding(4)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular, in: Capsule())

                HStack(spacing: 8) {
                    Label("Text", systemImage: "a")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    ForEach(PDFTextColorOption.allCases) { colorOption in
                        let isSelected = styleBinding.wrappedValue.textColor == colorOption
                        Button {
                            var next = styleBinding.wrappedValue
                            next.textColor = colorOption
                            styleBinding.wrappedValue = next
                        } label: {
                            Circle()
                                .fill(Color(nsColor: colorOption.nsColor))
                                .frame(width: 16, height: 16)
                                .overlay {
                                    if isSelected {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(0.85), lineWidth: 1.5)
                                            .padding(-3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help(colorOption.displayName)
                        .accessibilityLabel("\(colorOption.displayName) text color")
                    }
                }
            }
            .foregroundStyle(AppSurfaceColors.sidebarLabel)
            .padding(13)
            .frame(width: 298)
            .overlay {
                panelShape
                    .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .clipShape(panelShape)
            .glassEffect(.regular, in: panelShape)
            .shadow(color: .black.opacity(0.18), radius: 16, x: -3, y: 7)
        }
    }

    private func formatToggleButton(icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor.opacity(0.76) : AppSurfaceColors.sidebarLabel)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.17) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
