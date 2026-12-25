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
    var shortcut: String?
    var detail: ((Option) -> String)?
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
                .hoverLabel(title(option), shortcut: shortcut, detail: detail?(option))
            }
        }
        .fixedSize()
    }
}

// MARK: - Hover labels

/// The name and shortcut of an icon button, readable at a glance. The text of a macOS tooltip can't be made larger.
struct HoverLabel: View {
    /// How long the pointer rests on a button before its name shows, so passing over the buttons shows nothing.
    static let delay: Duration = .seconds(1.5)

    let title: String
    var shortcut: String?
    var detail: String?
    var isHighContrast = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous)
        let secondary = isHighContrast ? Color.primary : AppSurfaceColors.sidebarLabel
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .fontWeight(.semibold)
                if let shortcut {
                    Text(verbatim: shortcut)
                        .foregroundStyle(secondary)
                        .fixedSize()
                }
            }
            .font(.system(size: 13))
            if let detail {
                Text(verbatim: detail)
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: AppSurfaceColors.sidePanelBackground), in: shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(isHighContrast ? 0.6 : 0.2), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
    }
}

/// Names what the pointer is over once it has stayed there for `HoverLabel.delay`.
struct HoverLabelDelay<Target: Equatable>: ViewModifier {
    let hovered: Target?
    @Binding var named: Target?

    func body(content: Content) -> some View {
        content
            .onChange(of: hovered) { named = nil }
            .task(id: hovered) {
                guard let hovered, (try? await Task.sleep(for: HoverLabel.delay)) != nil else { return }
                named = hovered
            }
    }
}

/// Tells the window which button to name. The bars clip what they hold, so the window draws the label.
struct HoverLabelSource: ViewModifier {
    let title: String
    let shortcut: String?
    let detail: String?
    @State private var hovered: String?
    @State var named: String?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hovered = $0 ? title : nil }
            // A click often opens something right where the label is.
            .simultaneousGesture(TapGesture().onEnded { hovered = nil })
            .modifier(HoverLabelDelay(hovered: hovered, named: $named))
            .anchorPreference(key: HoverLabelKey.self, value: .bounds) { bounds in
                named != nil ? HoverLabelRequest(title: title, shortcut: shortcut, detail: detail, button: bounds) : nil
            }
            .accessibilityHint(Text(verbatim: [shortcut, detail].compactMap { $0 }.joined(separator: ". ")))
    }
}

struct HoverLabelRequest {
    let title: String
    let shortcut: String?
    let detail: String?
    let button: Anchor<CGRect>
}

struct HoverLabelKey: PreferenceKey {
    static var defaultValue: HoverLabelRequest? { nil }

    static func reduce(value: inout HoverLabelRequest?, nextValue: () -> HoverLabelRequest?) {
        value = value ?? nextValue()
    }
}

/// Puts the label under its button, or above it at the bottom of the window, and keeps it inside the window.
struct HoverLabelLayout: Layout {
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8
    static let maxWidth: CGFloat = 340

    let button: CGRect

    static func origin(of label: CGSize, for button: CGRect, in window: CGSize) -> CGPoint {
        let below = button.maxY + gap
        let fitsBelow = below + label.height + margin <= window.height
        return CGPoint(
            x: max(margin, min(button.midX - label.width / 2, window.width - margin - label.width)),
            y: fitsBelow ? below : button.minY - gap - label.height
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let room = ProposedViewSize(width: min(Self.maxWidth, bounds.width - 2 * Self.margin), height: nil)
        for subview in subviews {
            let origin = Self.origin(of: subview.sizeThatFits(room), for: button, in: bounds.size)
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: room)
        }
    }
}

private struct HoverLabelHost: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(HoverLabelKey.self) { request in
            if let request {
                GeometryReader { window in
                    HoverLabelLayout(button: window[request.button]) {
                        HoverLabel(
                            title: request.title,
                            shortcut: request.shortcut,
                            detail: request.detail,
                            isHighContrast: contrast == .increased
                        )
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// Names an icon button when the pointer rests on it. Apply it outside `disabled`.
    func hoverLabel(_ title: String, shortcut: String? = nil, detail: String? = nil) -> some View {
        modifier(HoverLabelSource(title: title, shortcut: shortcut, detail: detail))
    }

    /// Draws the labels of the icon buttons inside this view.
    func showsHoverLabels() -> some View {
        modifier(HoverLabelHost())
    }
}
