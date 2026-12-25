import PreviewCore
import PreviewTerminal
import SwiftUI

/// Everywhere the one terminal view can be on screen.
enum TerminalPlace {
    case bottom, rightIsland, rightOverlay
}

/// The terminal: one row of shells, and the one in front below it.
/// Under the document it is an island of its own. On the right it fills the right island.
struct TerminalPanelView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Bindable var session: WorkspaceSessionController
    var place: TerminalPlace = .bottom
    let windowSize: CGSize

    @State private var dragStartHeight: CGFloat?
    @State private var hoveredID: UUID?

    private var maximumHeight: CGFloat { windowSize.height * 0.7 }

    /// Where the terminal belongs now. Another place can still be sliding out.
    private var currentPlace: TerminalPlace {
        if session.terminalPanel.placement == .bottom { return .bottom }
        return session.isFullScreen || !session.uiState.isRightInspectorVisible ? .rightOverlay : .rightIsland
    }

    private var height: CGFloat {
        min(max(TerminalPanelModel.minimumHeight, session.terminalPanel.height), max(TerminalPanelModel.minimumHeight, maximumHeight))
    }

    var body: some View {
        Group {
            if place == .bottom { bottomIsland } else { content }
        }
        .onDisappear { if place == currentPlace { session.terminalPanel.drag = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Terminal Panel")
    }

    private var bottomIsland: some View {
        content
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .modifier(SidePanelSurface(shape: AppGlassLayout.workspaceIslandShape))
            .overlay(alignment: .top) { resizeHandle }
            .onChange(of: height, initial: true) { session.terminalPanel.shownHeight = height }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            if let view = session.showActiveTerminal() {
                TerminalSurface(view: view, isCurrent: place == currentPlace)
                    // The view is shared by all shells. Tie it to this panel, not to the one in front.
                    .id(ObjectIdentifier(view))
                    .padding(.trailing, 4)
                    .overlay {
                        if let failure = session.activeTerminal?.session.failure {
                            ContentUnavailableView("No Terminal", systemImage: "terminal", description: Text(failure))
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground).opacity(reduceTransparency ? 1 : 0.45))
    }

    private var header: some View {
        HStack(spacing: 4) {
            // A scroll view keeps every click in its area, so it is only there once the tabs need it.
            ViewThatFits(in: .horizontal) {
                tabs
                ScrollView(.horizontal, showsIndicators: false) { tabs }
            }
            // Always leaves something to grab.
            Spacer(minLength: 28)
            headerButton("plus", label: "New Terminal", name: "New Terminal Tab", shortcut: "⌥⌘T") { session.addTerminal() }
            if place == .bottom {
                headerButton("chevron.down", label: "Hide Terminal", name: "Hide Terminal", shortcut: "⌘J", detail: "It keeps running.") { session.hideTerminal() }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(height: 32)
        .contentShape(Rectangle())
        .gesture(moveGesture)
        .contextMenu { TerminalPlacementPicker(session: session).pickerStyle(.inline).labelsHidden() }
        .help("Drag to the \(place == .bottom ? "right side" : "bottom"), or right-click to choose a place")
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(session.terminals) { item in
                tab(item.session)
            }
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("workspaceWindow"))
            .onChanged { drag in
                let panel = session.terminalPanel
                panel.drag = .init(location: drag.location, target: .dropTarget(
                    from: panel.placement, start: drag.startLocation, at: drag.location,
                    in: windowSize, rightWidth: session.rightTerminalWidth(panel.width, in: windowSize.width)
                ))
            }
            .onEnded { _ in
                let target = session.terminalPanel.drag?.target
                session.terminalPanel.drag = nil
                if let target { session.moveTerminal(to: target) }
            }
    }

    private func tab(_ terminal: TerminalSession) -> some View {
        let isActive = session.activeTerminal?.id == terminal.id
        let isHovered = hoveredID == terminal.id
        return HStack(spacing: 5) {
            Image(systemName: "terminal")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(terminal.title)
                .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 180)
                .fixedSize()
            Button {
                session.closeTerminal(terminal.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(isActive || isHovered ? 0.85 : 0)
            .accessibilityLabel("Close Terminal")
            .help("Close Terminal (⌘W)")
        }
        .opacity(isActive ? 1 : 0.65)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous)
                .fill(isActive ? AppSurfaceColors.sidebarButtonHoverFill : (isHovered ? AppSurfaceColors.sidebarButtonFill : .clear))
        )
        .contentShape(Rectangle())
        .onTapGesture { session.selectTerminal(terminal.id) }
        .onHover { hoveredID = $0 ? terminal.id : (hoveredID == terminal.id ? nil : hoveredID) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }

    private func headerButton(
        _ symbol: String,
        label: String,
        name: String,
        shortcut: String,
        detail: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .hoverLabel(name, shortcut: shortcut, detail: detail)
    }

    private var resizeHandle: some View {
        Color.clear
            .frame(height: 8)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: .top))
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStartHeight ?? height
                        dragStartHeight = start
                        session.terminalPanel.height = min(max(TerminalPanelModel.minimumHeight, start - drag.translation.height), maximumHeight)
                    }
                    .onEnded { _ in
                        dragStartHeight = nil
                        UserDefaults.standard.set(Double(session.terminalPanel.height), forKey: TerminalPanelModel.heightKey)
                    }
            )
            .offset(y: -4)
            .accessibilityHidden(true)
    }
}

/// Chooses where the terminal is docked, without dragging.
struct TerminalPlacementPicker: View {
    let session: WorkspaceSessionController?

    var body: some View {
        Picker("Terminal Position", selection: Binding(
            get: { session?.terminalPanel.placement ?? .bottom },
            set: { session?.moveTerminal(to: $0) }
        )) {
            ForEach(TerminalPlacement.choices, id: \.self) { Label($0.title, systemImage: $0.symbolName) }
        }
    }
}

/// Marks where the dragged terminal lands. It reads the drag itself, so a drag redraws nothing else.
struct TerminalDropHint: View {
    @Environment(\.chromeTint) private var chromeTint
    let session: WorkspaceSessionController
    let placement: TerminalPlacement
    let windowSize: CGSize

    var body: some View {
        let panel = session.terminalPanel
        let isTarget = panel.drag?.target == placement
        AppGlassLayout.workspaceIslandShape
            .fill(chromeTint.opacity(0.18))
            .strokeBorder(chromeTint.opacity(0.7), lineWidth: 2)
            .frame(
                width: placement == .right ? session.rightTerminalWidth(panel.width, in: windowSize.width) : nil,
                height: placement == .bottom ? min(panel.height, windowSize.height * 0.7) : nil
            )
            .opacity(isTarget ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: isTarget)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The terminal under the pointer while it is dragged.
struct TerminalDragChip: View {
    let session: WorkspaceSessionController

    var body: some View {
        if let drag = session.terminalPanel.drag {
            Label("Terminal", systemImage: "terminal")
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .glassEffect(.regular, in: Capsule())
                .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
                .position(drag.location)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
