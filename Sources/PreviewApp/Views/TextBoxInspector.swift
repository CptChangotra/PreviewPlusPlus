import PreviewPDF
import SwiftUI

struct TextBoxInspector: View {
    @Bindable var session: WorkspaceSessionController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        if session.isTextBoxPanelVisible, let currentStyle = session.inspectorTextBoxStyle {
            let inspection = session.textBoxInspectionState
            let style = Binding(
                get: { session.inspectorTextBoxStyle ?? currentStyle },
                set: { session.updateInspectorTextBoxStyle($0) }
            )
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(headerTitle(for: inspection))
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    if session.activeFreeTextSession != nil {
                        Button("Done") { session.finishFreeTextEditing() }
                            .controlSize(.small)
                            .accessibilityLabel("Done Editing Text Box")
                    }
                }

                Divider()

                ScrollView {
                    TextBoxFormatControls(
                        style: style,
                        inspection: inspection,
                        conflictNotice: session.textBoxConflictNotice,
                        onApplyFormat: session.applyInspectorTextBoxFormat,
                        onSetTextColor: { color in session.applyTextBoxTextColor(color) },
                        onSetFillColor: { color in session.applyTextBoxFillColor(color) },
                        onApplyPreset: { preset in session.applyTextBoxPreset(preset) },
                        onDismissNotice: { session.textBoxConflictNotice = nil },
                        onHoldBegin: { session.beginTextBoxHoldFormat() },
                        onHoldStep: { delta, isBorder in
                            if isBorder {
                                session.stepTextBoxBorderWidthHold(delta: delta)
                            } else {
                                session.stepTextBoxSizeHold(delta: delta)
                            }
                        },
                        onHoldEnd: { actionName in session.endTextBoxHoldFormat(actionName: actionName) }
                    )
                    .padding(8)
                }
                .frame(maxHeight: 480)
            }
            .controlSize(.small)
            .padding(10)
            .frame(width: 278)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        colorSchemeContrast == .increased ? Color.primary.opacity(0.45) : Color.primary.opacity(0.12),
                        lineWidth: colorSchemeContrast == .increased ? 1.5 : 0.5
                    )
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: session.textBoxConflictNotice)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Text Box Formatting Panel")
        }
    }

    private func headerTitle(for inspection: WorkspaceSessionController.TextBoxInspectionState) -> String {
        if session.activeFreeTextSession != nil { return "Text Box" }
        if inspection.selectionCount > 1 { return "Text Boxes (\(inspection.selectionCount))" }
        if inspection.selectionCount == 1 { return "Text Box" }
        return "Next Text Box"
    }
}
