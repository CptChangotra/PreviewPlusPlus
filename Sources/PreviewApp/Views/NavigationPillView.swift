import PreviewCore
import PreviewMarkdown
import SwiftUI

/// Small floating Liquid Glass navigation capsule placed between the tab strip and document canvas.
struct NavigationPillView: View {
    @Bindable var session: WorkspaceSessionController

    /// Notes zoom by text size, which lives in UserDefaults. Reading it here keeps the label live.
    @AppStorage(MarkdownStyle.sizeKey) private var markdownTextSize = MarkdownStyle.defaultSize

    private var isMarkdown: Bool { session.activeTab?.kind == .markdown }

    private var zoomLabelText: String {
        if isMarkdown { return "\(MarkdownStyle.zoomPercent(forSize: markdownTextSize))%" }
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
                .hoverLabel("Back", shortcut: "⌘← / ⌘Ö")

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
                .hoverLabel("Forward", shortcut: "⌘→ / ⌘Ä")

                if session.canZoomActiveDocument {
                    Divider()
                        .frame(height: 12)
                        .padding(.horizontal, 2)

                    Menu {
                        if !isMarkdown {
                            Button {
                                session.zoomToFitWidth()
                            } label: {
                                Label("Fit Width", systemImage: session.activeZoomMode == .fitWidth ? "checkmark" : "arrow.left.and.right")
                            }
                            .keyboardShortcut("0", modifiers: .command)

                            Button {
                                session.zoomToFitHeight()
                            } label: {
                                let mode = session.activeZoomMode
                                Label("Fit Height", systemImage: mode == .fitPage || mode == .fitHeight ? "checkmark" : "arrow.up.and.down")
                            }
                            .keyboardShortcut("0", modifiers: [.command, .option])

                            Divider()
                        }

                        Button {
                            session.zoomActiveDocument(by: nil, reset: true)
                        } label: {
                            Label("100% (Actual Size)", systemImage: "1.magnifyingglass")
                        }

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
                        Text(zoomLabelText)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .foregroundStyle(.primary)
                        .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Zoom level \(zoomLabelText)")
                    .accessibilityHint("Opens zoom menu")
                    .help("Zoom Options")
                }
            }
            .padding(.horizontal, 6)
            .modifier(ToolbarGlassPill())
        }
    }
}
