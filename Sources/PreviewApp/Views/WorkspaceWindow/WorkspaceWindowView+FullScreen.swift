import AppKit
import PreviewCore
import SwiftUI

/// Decides when the bar of a full-screen window is open.
///
/// It is separate from the window's own state so that opening the bar redraws the bar alone,
/// not the document and every glass surface beside it.
@MainActor
@Observable
final class FullScreenNavigationModel {
    private(set) var isOpen = false

    @ObservationIgnored private var region: CGRect?
    @ObservationIgnored private var isPointerAtTop = false
    @ObservationIgnored private var hovered: Set<String> = []
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var removeMonitors: (() -> Void)?

    /// `region` is the part of the screen the open bar covers, menu bar included.
    func track(_ window: NSWindow, region: CGRect) {
        self.region = region
        if removeMonitors == nil {
            let acceptedMouseMoves = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            let local = NSEvent.addLocalMonitorForEvents(matching: movement) { [weak self] event in
                self?.pointerMoved(to: NSEvent.mouseLocation)
                return event
            }
            // The native menu bar can receive pointer events outside the hosting window.
            let global = NSEvent.addGlobalMonitorForEvents(matching: movement) { [weak self] _ in
                Task { @MainActor in self?.pointerMoved(to: NSEvent.mouseLocation) }
            }
            removeMonitors = { [weak window] in
                if let local { NSEvent.removeMonitor(local) }
                if let global { NSEvent.removeMonitor(global) }
                window?.acceptsMouseMovedEvents = acceptedMouseMoves
            }
        }
        pointerMoved(to: NSEvent.mouseLocation)
    }

    func stop() {
        region = nil
        removeMonitors?()
        removeMonitors = nil
        isPointerAtTop = false
        update()
    }

    func pointerMoved(to point: CGPoint) {
        guard let region else { return }
        let atTop = point.x >= region.minX && point.x < region.maxX
            && point.y >= region.minY && point.y <= region.maxY
        guard atTop != isPointerAtTop else { return }
        isPointerAtTop = atTop
        update()
    }

    func setHovering(_ hovering: Bool, over part: String) {
        let changed = hovering ? hovered.insert(part).inserted : hovered.remove(part) != nil
        if changed { update() }
    }

    private var isPointerInside: Bool { isPointerAtTop || !hovered.isEmpty }

    private func update() {
        closing?.cancel()
        closing = nil
        if isPointerInside {
            if !isOpen { isOpen = true }
        } else if isOpen {
            // Allow time to cross the seam between the toolbar and the vertical list.
            closing = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self, !isPointerInside else { return }
                isOpen = false
            }
        }
    }
}

/// One sheet of glass from the screen's edge to the bottom of the bar, so both parts have the same colour.
private struct FullScreenBarGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: AppSurfaceColors.tabStripTrackBackground))
        } else {
            content.glassEffect(.regular, in: Rectangle())
        }
    }
}

/// The toolbar and tab list that slide in from the top of a full-screen window.
struct FullScreenNavigationView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: WorkspaceSessionController
    let availableHeight: CGFloat
    let toolbarBottom: CGFloat
    let onRequestNewWorkspace: () -> Void

    @State private var model = FullScreenNavigationModel()

    var body: some View {
        let show = model.isOpen || session.isWorkspaceSwitcherPresented
        let tabPanelHeight = max(0, availableHeight - toolbarBottom - AppGlassLayout.windowPadding)
        return VStack(alignment: .leading, spacing: 0) {
            if show {
                VStack(alignment: .leading, spacing: 0) {
                    TopTabBarView(session: session, showHorizontalTabs: false, onRequestNewWorkspace: onRequestNewWorkspace)
                        .onHover { model.setHovering($0, over: "toolbar") }
                        .onDisappear { model.setHovering(false, over: "toolbar") }
                        .padding(.top, session.fullScreenTopInset)
                        .background(alignment: .top) {
                            // The bar shades its own part.
                            AppSurfaceColors.fullScreenBarShade.frame(height: session.fullScreenTopInset)
                        }
                        .modifier(FullScreenBarGlass())

                    if !session.tabs.isEmpty {
                        VerticalTabsSpaceView(session: session, availableHeight: tabPanelHeight)
                            .frame(width: 248)
                            .modifier(SidePanelSurface(shape: RoundedRectangle(cornerRadius: 12)))
                            .shadow(color: .black.opacity(0.20), radius: 14, x: 2, y: 6)
                            .padding(.leading, 8)
                            .onHover { model.setHovering($0, over: "tabs") }
                            .onDisappear { model.setHovering(false, over: "tabs") }
                    }
                }
                .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.22), value: show)
        .onAppear(perform: refreshTracking)
        .onDisappear(perform: model.stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification),
                   NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification))) { notification in
            guard let window = notification.object as? NSWindow,
                  window === coordinator.window(forSession: session) else { return }
            refreshTracking()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))) { _ in
            refreshTracking()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
            refreshTracking()
        }
        .onChange(of: toolbarBottom) { refreshTracking() }
    }

    private func refreshTracking() {
        guard session.isFullScreen, NSApp != nil && NSApp.isActive,
              let window = coordinator.window(forSession: session),
              window.isKeyWindow, window.isOnActiveSpace, let screen = window.screen else {
            model.stop()
            return
        }
        model.track(window, region: CGRect(x: screen.frame.minX, y: screen.frame.maxY - toolbarBottom,
                                           width: screen.frame.width, height: toolbarBottom))
    }
}
