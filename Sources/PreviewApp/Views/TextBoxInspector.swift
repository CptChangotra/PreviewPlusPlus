import PreviewPDF
import SwiftUI

struct TextBoxInspector: View {
    @Bindable var session: WorkspaceSessionController

    var body: some View {
        if let currentStyle = session.inspectorTextBoxStyle {
            let style = Binding(
                get: { session.inspectorTextBoxStyle ?? currentStyle },
                set: { session.updateInspectorTextBoxStyle($0) }
            )
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Text Box")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    if session.activeFreeTextSession != nil {
                        Button("Done") { session.finishFreeTextEditing() }
                            .controlSize(.small)
                    }
                }

                Divider()

                ScrollView {
                    TextBoxFormatControls(style: style, onApplyFormat: session.applyInspectorTextBoxFormat)
                        .padding(8)
                }
                .frame(maxHeight: 320)
            }
            .controlSize(.small)
            .padding(10)
            .frame(width: 260)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
