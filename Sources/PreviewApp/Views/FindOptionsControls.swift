import PreviewCore
import SwiftUI

struct FindOptionsControls: View {
    @Environment(\.chromeTint) private var chromeTint
    @Binding var options: DocumentFindOptions

    var body: some View {
        HStack(spacing: 3) {
            option("Aa", "Match Case", key: "c", value: $options.matchCase)
            option("Ab", "Whole Word", key: "w", value: $options.wholeWord)
            option(".*", "Regular Expression", key: "r", value: $options.regularExpression)
            option("≈", "Relaxed Matching", key: "l", value: $options.relaxed)
        }
    }

    private func option(_ symbol: String, _ label: String, key: KeyEquivalent, value: Binding<Bool>) -> some View {
        Button {
            value.wrappedValue.toggle()
        } label: {
            Text(symbol)
                .font(.system(.caption, design: .monospaced))
                .frame(minWidth: 22, minHeight: 20)
        }
        .buttonStyle(.borderless)
        .background(value.wrappedValue ? chromeTint.opacity(0.23) : .clear, in: RoundedRectangle(cornerRadius: 4))
        .keyboardShortcut(key, modifiers: [.option, .command])
        .accessibilityLabel(label)
        .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
        .help("\(label) (⌥⌘\(String(key.character).uppercased()))")
    }
}
