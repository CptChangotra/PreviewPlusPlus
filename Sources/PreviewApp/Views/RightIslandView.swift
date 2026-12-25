import PreviewCore
import SwiftUI

/// What the right island holds: its title, and the tools or the terminal below them.
struct RightIslandView: View {
    let session: WorkspaceSessionController
    let place: TerminalPlace
    let windowSize: CGSize
    let onRequestSlideInSheet: () -> Void
    let onRequestSignaturePad: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            if session.rightIslandShowsTerminal {
                TerminalPanelView(session: session, place: place, windowSize: windowSize)
            } else {
                RightInspectorView(
                    session: session,
                    onRequestSlideInSheet: onRequestSlideInSheet,
                    onRequestSignaturePad: onRequestSignaturePad
                )
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var header: some View {
        let label = session.isRightIslandOpen ? "Hide Right Island" : "Keep Right Island Open"
        return HStack(spacing: 6) {
            Text(session.rightIslandShowsTerminal ? "Terminal" : "Tools")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                session.toggleRightInspector()
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(label)
            .hoverLabel(label, shortcut: "⌘⌥B")
            .registerTitleBarRegion(.control)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: AppGlassLayout.headerHeight)
        .contentShape(Rectangle())
        .registerTitleBarRegion(.bar)
    }
}
