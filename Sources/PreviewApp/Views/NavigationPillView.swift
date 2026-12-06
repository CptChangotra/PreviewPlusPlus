import PreviewCore
import SwiftUI

/// Small floating Liquid Glass navigation capsule placed between the tab strip and document canvas.
struct NavigationPillView: View {
    @Bindable var session: WorkspaceSessionController

    private var zoomLabelText: String {
        guard session.canZoomActiveDocument else { return "100%" }
        if session.activeZoomMode.isFitMode {
            return "Fit · \(session.activeZoomPercent)%"
        }
        return "\(session.activeZoomPercent)%"
    }

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                Button {
                    session.navigateBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 24, height: 22)
                        .foregroundStyle(session.canGoBack ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!session.canGoBack)
                .accessibilityLabel("Navigate Back")
                .accessibilityHint("Go back within the active tab")
                .help("Back (⌘← / ⌘Ö)")

                Button {
                    session.navigateForward()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(width: 24, height: 22)
                        .foregroundStyle(session.canGoForward ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!session.canGoForward)
                .accessibilityLabel("Navigate Forward")
                .accessibilityHint("Go forward within the active tab")
                .help("Forward (⌘→ / ⌘Ä)")

                Divider()
                    .frame(height: 12)
                    .padding(.horizontal, 2)

                Menu {
                    Button {
                        session.zoomToFitWidth()
                    } label: {
                        Label("Fit Width", systemImage: session.activeZoomMode == .fitWidth ? "checkmark" : "arrow.left.and.right")
                    }
                    .keyboardShortcut("0", modifiers: .command)

                    Button {
                        session.zoomToFitHeight()
                    } label: {
                        Label("Fit Page", systemImage: session.activeZoomMode == .fitPage ? "checkmark" : "arrow.up.left.and.arrow.down.right")
                    }
                    .keyboardShortcut("0", modifiers: [.command, .option])

                    Divider()

                    Button {
                        session.zoomActiveDocument(by: nil, reset: true)
                    } label: {
                        Label("100% (Actual Size)", systemImage: "1.magnifyingglass")
                    }
                    .keyboardShortcut("1", modifiers: [.command, .option])

                    Button {
                        session.zoomActiveDocument(by: 0.25)
                    } label: {
                        Label("Zoom In", systemImage: "plus.magnifyingglass")
                    }
                    .keyboardShortcut("+", modifiers: .command)

                    Button {
                        session.zoomActiveDocument(by: -0.25)
                    } label: {
                        Label("Zoom Out", systemImage: "minus.magnifyingglass")
                    }
                    .keyboardShortcut("-", modifiers: .command)
                } label: {
                    HStack(spacing: 3) {
                        Text(zoomLabelText)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .foregroundStyle(session.canZoomActiveDocument ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!session.canZoomActiveDocument)
                .accessibilityLabel(
                    session.canZoomActiveDocument
                        ? "Zoom level \(zoomLabelText)"
                        : "Zoom level unavailable"
                )
                .accessibilityHint("Opens zoom menu")
                .help("Zoom Options")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }
}
