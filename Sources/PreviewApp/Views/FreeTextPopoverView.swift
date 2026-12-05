import AppKit
import PreviewPDF
import SwiftUI

/// Live floating mini-pane bulging out from the right side to edit FreeText annotations
/// (text, font family, size, bold/italic, alignment, color, and background fill) in real time.
struct FreeTextInspectorMiniPane: View {
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        if let editing = session.activeFreeTextSession {
            let textBinding = Binding<String>(
                get: { session.activeFreeTextSession?.text ?? editing.text },
                set: { session.updateActiveFreeText(text: $0) }
            )
            let styleBinding = Binding<PDFFreeTextStyle>(
                get: { session.activeFreeTextSession?.style ?? editing.style },
                set: { session.updateActiveFreeText(style: $0) }
            )

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Text Box", systemImage: "textbox")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button {
                        session.deleteActiveFreeText()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Delete Text Box")

                    Button("Done") {
                        session.activeFreeTextSession = nil
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                TextEditor(text: textBinding)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )

                // Font family & size
                HStack(spacing: 8) {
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
                    .frame(width: 94)

                    Spacer()

                    HStack(spacing: 4) {
                        Button {
                            var next = styleBinding.wrappedValue
                            next.fontSize = max(9, next.fontSize - 1)
                            styleBinding.wrappedValue = next
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Text("\(Int(styleBinding.wrappedValue.fontSize)) pt")
                            .font(.caption.monospacedDigit())
                            .frame(width: 38)

                        Button {
                            var next = styleBinding.wrappedValue
                            next.fontSize = min(64, next.fontSize + 1)
                            styleBinding.wrappedValue = next
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                // Bold, Italic, Alignment
                HStack(spacing: 6) {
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

                    Divider().frame(height: 16)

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

                    Spacer()

                    formatToggleButton(
                        icon: "rectangle.fill",
                        isSelected: styleBinding.wrappedValue.hasBackgroundFill
                    ) {
                        var next = styleBinding.wrappedValue
                        next.hasBackgroundFill.toggle()
                        styleBinding.wrappedValue = next
                    }
                    .help("Toggle Paper Background Fill")
                }

                // Text colors
                HStack(spacing: 8) {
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
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(isSelected ? 0.9 : 0.15), lineWidth: isSelected ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(colorOption.displayName)
                    }
                    Spacer()
                }
            }
            .padding(14)
            .frame(width: 268)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 18, x: -4, y: 6)
        }
    }

    private func formatToggleButton(icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
    }
}
