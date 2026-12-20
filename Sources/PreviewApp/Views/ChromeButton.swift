import PDFKit
import PreviewCore
import SwiftUI

extension EnvironmentValues {
    /// The workspace colour. Every selected control in a window uses it, so none of them stand out on their own.
    @Entry var chromeTint: Color = .accentColor
}

/// The one button used for every choice in the side panels: status tags, undo and redo, view modes and filters.
struct ChromeButton: View {
    static let cornerRadius: CGFloat = 6
    static let selectedFillOpacity = 0.20

    let title: String
    var symbol: String?
    var isSelected = false
    /// Status tags bring their own colour. Everything else uses the workspace colour.
    var tint: Color?
    let action: () -> Void

    @Environment(\.chromeTint) private var chromeTint
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let tint = tint ?? chromeTint
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10))
                }
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? tint.opacity(Self.selectedFillOpacity)
                            : (isHovered && isEnabled ? AppSurfaceColors.sidebarButtonHoverFill : AppSurfaceColors.sidebarButtonFill)
                    )
            )
            .foregroundStyle(isSelected ? tint.readableLabel : AppSurfaceColors.sidebarLabel)
            .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension Color {
    /// Moves a tint towards the text colour, so a label on its own tinted fill stays readable in light and dark.
    var readableLabel: Color { mix(with: .primary, by: 0.35) }
}

/// Icons shared by the toolbar and the inspector, so one choice looks the same in both.
extension MarkdownViewMode {
    var symbolName: String {
        switch self {
        case .edit: "pencil"
        case .readOnly: "eye"
        }
    }
}

extension PDFDisplayMode {
    var symbolName: String {
        switch self {
        case .singlePage: "rectangle.portrait"
        case .twoUp: "rectangle.portrait.split.2x1"
        case .twoUpContinuous: "square.grid.2x2"
        default: "rectangle.grid.1x2"
        }
    }
}

extension MarkdownContentWidth {
    var symbolName: String {
        switch self {
        case .readable: "arrow.right.and.line.vertical.and.arrow.left"
        case .fullWidth: "arrow.left.and.right"
        }
    }
}

/// Mutually exclusive choices inside a glass toolbar capsule.
struct PillSegments<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    var isCompact = false
    let title: (Option) -> String
    let symbol: (Option) -> String
    let help: (Option) -> String
    let select: (Option) -> Void

    @Environment(\.chromeTint) private var chromeTint

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    select(option)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: symbol(option))
                            .font(.system(size: 10.5, weight: .medium))
                        if !isCompact {
                            Text(title(option))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, isCompact ? 7 : 9)
                    .frame(height: 22)
                    .foregroundStyle(isSelected ? chromeTint.readableLabel : Color.primary.opacity(0.7))
                    .background(Capsule().fill(isSelected ? chromeTint.opacity(ChromeButton.selectedFillOpacity) : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(help(option))
            }
        }
        .fixedSize()
    }
}
