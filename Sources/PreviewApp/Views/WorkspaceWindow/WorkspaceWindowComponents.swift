import AppKit
import Combine
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct ActiveWorkspaceSessionKey: FocusedValueKey {
    typealias Value = WorkspaceSessionController
}

struct WorkspaceDocumentControls: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance = PDFPageAppearance.defaultAppearance

    let session: WorkspaceSessionController

    var body: some View {
        HStack(spacing: 4) {
            if session.activeTab?.kind == .pdf {
                let dark = pdfPageAppearance.usesDarkPages(systemIsDark: colorScheme == .dark)
                let appearanceAction = dark ? "Use Light PDF Pages" : "Use Dark PDF Pages"
                Button {
                    pdfPageAppearance = dark ? .alwaysLight : .alwaysDark
                } label: {
                    Image(systemName: dark ? "sun.max" : "moon")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(appearanceAction)
                .help("\(appearanceAction) (⌃⌘⇧D)")

                Button {
                    if session.isFindPresented {
                        session.isFindPresented = false
                    } else {
                        session.openFind()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(session.isFindPresented ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Find in PDF")
                .help("Find in PDF (⌘F)")
            }

            Button {
                session.splitFocusedPane()
            } label: {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 12.5))
                    .foregroundStyle(session.panes.count > 1 ? .primary : .secondary)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .disabled(!session.canSplitFocusedPane)
            .accessibilityLabel("Split Pane")
            .help(Text(verbatim: "Split Pane with Another Open Tab (⌘\\)"))
        }
    }
}

struct PDFThumbnailImage: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var appearance = PDFPageAppearance.defaultAppearance

    @State private var image: NSImage?
    let page: PDFPage
    let document: PDFDocument
    let size: CGSize
    let revision: Int

    var body: some View {
        let isDark = appearance.usesDarkPages(systemIsDark: colorScheme == .dark)
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.clear.aspectRatio(size, contentMode: .fit)
            }
        }
        .task(id: ThumbnailIdentity(page: ObjectIdentifier(page), rotation: page.rotation, revision: revision, isDark: isDark)) {
            let thumbnail = await coordinator.pdfEngine.readerThumbnail(
                for: page, in: document, size: size, usesDarkPages: isDark
            )
            if !Task.isCancelled { image = thumbnail }
        }
    }

    private struct ThumbnailIdentity: Equatable {
        let page: ObjectIdentifier
        let rotation: Int
        let revision: Int
        let isDark: Bool
    }
}

struct WelcomeShortcutButton: View {
    let keys: String
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                KeycapShortcutView(shortcut: keys, isActive: isHovered)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(isHovered ? .primary : .secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

extension FocusedValues {
    var activeWorkspaceSession: WorkspaceSessionController? {
        get { self[ActiveWorkspaceSessionKey.self] }
        set { self[ActiveWorkspaceSessionKey.self] = newValue }
    }
}

struct LockedPDFView: View {
    let document: PDFDocument
    let onUnlock: () -> Void
    @State private var password = ""
    @State private var rejected = false

    var body: some View {
        ContentUnavailableView {
            Label("Password Required", systemImage: "lock.doc")
        } description: {
            Text(rejected ? "Incorrect password. Try again." : "Enter the document password to view this PDF.")
        } actions: {
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 250)
                .onSubmit(unlock)
            Button("Unlock", action: unlock)
        }
    }

    private func unlock() {
        if document.unlock(withPassword: password) {
            password = ""
            onUnlock()
        } else {
            rejected = true
        }
    }
}

struct SidePanelSurface<PanelShape: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let shape: PanelShape

    private var border: some View {
        shape.stroke(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
            .allowsHitTesting(false)
    }

    func body(content: Content) -> some View {
        Group {
            content
                .overlay { border }
                .clipShape(shape)
                .glassEffect(.regular, in: shape)
        }
        .environment(\.colorScheme, colorScheme)
    }
}

@MainActor
enum WorkspaceSwitcherLayout {
    static func panelOffset(
        pillFrame: CGRect,
        isFullScreen: Bool,
        fullScreenTopInset: CGFloat
    ) -> CGPoint {
        let xOffset = max(12, pillFrame.width > 0 ? pillFrame.minX : 82)
        let toolbarBottom = TopTabBarView.barHeight + (isFullScreen ? max(24, fullScreenTopInset) : 0)
        let yOffset = max(0, pillFrame.height > 0 ? pillFrame.maxY + 1 : toolbarBottom - 3)
        return CGPoint(x: xOffset, y: yOffset)
    }
}

/// Non-hit-testing middle-mouse-click detector (button 2) that leaves left/right clicks and drags untouched.
struct MiddleClickAction: NSViewRepresentable {
    let onMiddleClick: () -> Void

    func makeNSView(context: Context) -> MiddleClickMonitorNSView {
        let view = MiddleClickMonitorNSView()
        view.onMiddleClick = onMiddleClick
        return view
    }

    func updateNSView(_ nsView: MiddleClickMonitorNSView, context: Context) {
        nsView.onMiddleClick = onMiddleClick
    }

    static func dismantleNSView(_ nsView: MiddleClickMonitorNSView, coordinator: ()) {
        nsView.stopMonitoring()
    }
}

@MainActor
final class MiddleClickMonitorNSView: NSView {
    var onMiddleClick: (() -> Void)?
    nonisolated(unsafe) private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopMonitoring()
        } else if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] event in
                guard let self,
                      event.buttonNumber == 2,
                      let window = self.window,
                      event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else { return event }
                let local = self.convert(event.locationInWindow, from: nil)
                if self.visibleRect.contains(local) {
                    self.onMiddleClick?()
                    return nil
                }
                return event
            }
        }
    }

    func stopMonitoring() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
