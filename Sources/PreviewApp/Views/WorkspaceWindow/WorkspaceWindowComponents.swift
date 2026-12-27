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
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var pdfPageAppearance = PDFPageAppearance.defaultAppearance

    let session: WorkspaceSessionController
    /// Icons only, for narrow windows and the full-screen bar.
    var isCompact = false

    var body: some View {
        HStack(spacing: 8) {
            if let tab = session.activeTab, tab.kind == .markdown {
                markdownModePill(for: tab)
                markdownWidthPill(for: tab)
            }

            HStack(spacing: 2) {
                if session.activeTab?.kind == .pdf {
                    let dark = session.usesDarkPDFPages(for: session.activeTab, default: pdfPageAppearance, systemIsDark: colorScheme == .dark)
                    iconButton(
                        dark ? "sun.max" : "moon",
                        label: dark ? "Use Light Pages in This Tab" : "Use Dark Pages in This Tab",
                        shortcut: "⌃⌘⇧D"
                    ) {
                        session.setActivePDFDarkPages(!dark)
                    }

                    iconButton("magnifyingglass", label: "Find in PDF", shortcut: "⌘F", isOn: session.isFindPresented) {
                        if session.isFindPresented {
                            session.isFindPresented = false
                        } else {
                            session.openFind()
                        }
                    }
                }

                iconButton("rectangle.split.2x1", label: "Split Pane with Another Open Tab", shortcut: "⌘\\", isOn: session.panes.count > 1, isEnabled: session.canSplitFocusedPane) {
                    session.splitFocusedPane()
                }

                iconButton("pip.enter", label: "Picture in Picture", shortcut: "⌃⌘P", isOn: session.isActiveDocumentInPicture, isEnabled: session.canShowPictureInPicture) {
                    session.togglePictureInPicture()
                }
            }
            .padding(.horizontal, 3)
            .modifier(ToolbarGlassPill())

            // What the right side can open: the tools and the terminal. Ask opens the browser.
            HStack(spacing: 2) {
                iconButton("pencil", label: "Annotation Tools", isOn: session.areToolsVisible) {
                    session.toggleTools()
                }
                iconButton("terminal", label: "Terminal", shortcut: session.terminalPanel.placement.shortcut, isOn: session.isTerminalVisible) {
                    session.toggleTerminal()
                }
                .contextMenu { TerminalPlacementPicker(session: session).pickerStyle(.inline).labelsHidden() }
                if session.canTranslatePDF {
                    iconButton("translate", label: "Translate PDF") { session.translateActivePDF() }
                }
                if session.canShowAsk, coordinator.showsAsk {
                    AskButton(session: session)
                }
            }
            .padding(.horizontal, 3)
            .modifier(ToolbarGlassPill())
        }
    }

    private func iconButton(
        _ symbol: String,
        label: String,
        shortcut: String? = nil,
        isOn: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? session.headerColor.swiftUIColor.readableLabel : Color.primary.opacity(0.8))
                .frame(width: 28, height: 24)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        // Outside `disabled`, so a dimmed button is named too.
        .hoverLabel(label, shortcut: shortcut)
    }

    private func markdownModePill(for tab: TabState) -> some View {
        PillSegments(
            options: MarkdownViewMode.allCases,
            selection: session.markdownViewMode(for: tab.id),
            isCompact: isCompact,
            title: \.displayName,
            symbol: \.symbolName,
            shortcut: "⌘⌥↑/↓",
            select: { session.setMarkdownViewMode($0, for: tab.id) }
        )
        .padding(.horizontal, 3)
        .modifier(ToolbarGlassPill())
        .fixedSize()
    }

    private func markdownWidthPill(for tab: TabState) -> some View {
        let width = session.markdownContentWidth(for: tab.id)
        return Button {
            session.toggleActiveMarkdownContentWidth()
        } label: {
            pillLabel(
                width.displayName,
                symbol: width.symbolName
            )
            .padding(.horizontal, isCompact ? 8 : 11)
            .foregroundStyle(Color.primary.opacity(0.8))
            .modifier(ToolbarGlassPill())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Content Width")
        .accessibilityValue(width.displayName)
        .hoverLabel("Toggle Content Width: Readable / Full Width", shortcut: "⌃⌘W")
    }

    private func pillLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
            if !isCompact {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
        }
    }
}

struct PDFThumbnailImage: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PDFPageAppearance.defaultsKey) private var appearance = PDFPageAppearance.defaultAppearance

    @State private var image: NSImage?
    let session: WorkspaceSessionController
    let tab: TabState
    let page: PDFPage
    let document: PDFDocument
    let size: CGSize
    let revision: Int

    var body: some View {
        let isDark = session.usesDarkPDFPages(for: tab, default: appearance, systemIsDark: colorScheme == .dark)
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

/// The row Vim's keys are on.
struct SidebarCursor: View {
    let isShown: Bool
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(isShown ? color.opacity(0.34) : .clear)
    }
}

/// A scrolling list in the left pane whose rows can be walked through with Vim's keys.
struct SidebarKeyList<ID: Hashable, Rows: View>: View {
    let session: WorkspaceSessionController
    let ids: [ID]
    let onOpen: (ID) -> Void
    @ViewBuilder let rows: (ID?) -> Rows
    @State private var cursor: ID?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView { rows(session.isSidebarFocused ? cursor : nil) }
                .onChange(of: session.sidebarKeyPress) { _, press in
                    guard let press else { return }
                    if let next = SidebarKey.step(press.key, from: cursor, in: ids) {
                        cursor = next
                        reader.scrollTo(next)
                    } else if press.key != .collapse, let cursor, ids.contains(cursor) {
                        onOpen(cursor)
                        session.focusDocument()
                    }
                }
        }
    }
}

/// The thin coloured line at the top of the pane that has the keyboard.
struct FocusedPaneLine: View {
    let color: Color

    var body: some View {
        color.opacity(0.65)
            .frame(height: 1.5)
            .allowsHitTesting(false)
    }
}

/// Shows where a dragged tab would open, and carries its name beside the pointer.
///
/// It alone reads the pointer position, so moving the pointer never redraws the documents.
/// The tab's name under the pointer. Solid like the tab it stands for. Glass here melts into the pills it passes over.
struct TabDragCapsule: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color(nsColor: AppSurfaceColors.contentIslandBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(AppSurfaceColors.tabOutlineStroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
    }
}

struct TabDropPreview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TabStripDragController
    let accent: Color

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .named("workspaceWindow")).origin
            if let drop = controller.canvasDrop {
                ZStack(alignment: .topLeading) {
                    if let rect = drop.zone?.rect {
                        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        shape.fill(accent.opacity(0.18))
                            .overlay(shape.strokeBorder(accent.opacity(0.75), lineWidth: 1.5))
                            .padding(6)
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX - origin.x, y: rect.minY - origin.y)
                            .transition(.opacity)
                    }
                    TabDragCapsule(title: drop.label, symbol: drop.symbol)
                    .position(
                        x: min(max(drop.point.x - origin.x, 90), max(90, geometry.size.width - 90)),
                        y: min(drop.point.y - origin.y + 30, geometry.size.height - 24)
                    )
                    .transaction { $0.animation = nil }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: drop.zone)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
