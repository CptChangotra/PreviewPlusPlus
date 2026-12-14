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

extension WorkspaceWindowView {
    func fullScreenNavigation(availableHeight: CGFloat) -> some View {
        let show = isHoveringFullScreenTop || session.isWorkspaceSwitcherPresented
        let bottomPadding = AppGlassLayout.windowPadding
        let tabPanelHeight = max(0, availableHeight - fullScreenToolbarBottom - bottomPadding)
        return VStack(alignment: .leading, spacing: 0) {
            if show {
                VStack(alignment: .leading, spacing: 0) {
                    Color(nsColor: AppSurfaceColors.tabStripTrackBackground)
                        .frame(height: session.fullScreenTopInset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    TopTabBarView(session: session, showHorizontalTabs: false) {
                        showNewWorkspaceSheet = true
                    }
                    .onHover { isHoveringFullScreenToolbar = $0 }
                    .onDisappear { isHoveringFullScreenToolbar = false }

                    if !session.tabs.isEmpty {
                        VerticalTabsSpaceView(session: session, availableHeight: tabPanelHeight)
                            .frame(width: 248)
                            .modifier(SidePanelSurface(shape: RoundedRectangle(cornerRadius: 12)))
                            .shadow(color: .black.opacity(0.20), radius: 14, x: 2, y: 6)
                            .padding(.leading, 8)
                            .onHover { isHoveringFullScreenTabList = $0 }
                            .onDisappear { isHoveringFullScreenTabList = false }
                    }
                }
                .transition(reduceMotion ? .opacity : .offset(y: -8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.22), value: show)
        .onAppear(perform: refreshFullScreenPointerTracking)
        .onDisappear(perform: stopFullScreenPointerTracking)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification),
                   NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification))) { notification in
            guard let window = notification.object as? NSWindow,
                  window === coordinator.window(forSession: session) else { return }
            refreshFullScreenPointerTracking()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification),
                   NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))) { _ in
            refreshFullScreenPointerTracking()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
            refreshFullScreenPointerTracking()
        }
        .onChange(of: fullScreenToolbarBottom) {
            refreshFullScreenPointerTracking()
        }
    }

    private func refreshFullScreenPointerTracking() {
        guard session.isFullScreen, NSApp != nil && NSApp.isActive,
              let window = coordinator.window(forSession: session),
              window.isKeyWindow, window.isOnActiveSpace, let screen = window.screen else {
            stopFullScreenPointerTracking()
            return
        }
        let frame = screen.frame
        let region = CGRect(x: frame.minX, y: frame.maxY - fullScreenToolbarBottom,
                            width: frame.width, height: fullScreenToolbarBottom)
        fullScreenPointerRegion = region
        if removeFullScreenPointerMonitors == nil {
            let acceptedMouseMoves = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            let local = NSEvent.addLocalMonitorForEvents(matching: movement) { event in
                updateFullScreenTopEdge()
                return event
            }
            // The native menu bar can receive pointer events outside the hosting window.
            let global = NSEvent.addGlobalMonitorForEvents(matching: movement) { _ in
                Task { @MainActor in updateFullScreenTopEdge() }
            }
            removeFullScreenPointerMonitors = { [weak window] in
                if let local { NSEvent.removeMonitor(local) }
                if let global { NSEvent.removeMonitor(global) }
                window?.acceptsMouseMovedEvents = acceptedMouseMoves
            }
        }
        updateFullScreenTopEdge()
    }

    func stopFullScreenPointerTracking() {
        fullScreenPointerRegion = nil
        removeFullScreenPointerMonitors?()
        removeFullScreenPointerMonitors = nil
        isHoveringFullScreenEdge = false
    }

    private func updateFullScreenTopEdge() {
        guard let region = fullScreenPointerRegion else { return }
        let mouse = NSEvent.mouseLocation
        let atTop = mouse.x >= region.minX && mouse.x < region.maxX
            && mouse.y >= region.minY && mouse.y <= region.maxY
        if atTop != isHoveringFullScreenEdge {
            isHoveringFullScreenEdge = atTop
        }
    }

    func updateFullScreenTabsHover(_ hovering: Bool) {
        closeFullScreenTabsTask?.cancel()
        guard session.isFullScreen else { return }
        if hovering {
            isHoveringFullScreenTop = true
        } else {
            // Allow time to cross the seam between the trigger, toolbar and vertical list.
            closeFullScreenTabsTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
                if !isPointerInFullScreenNavigation { isHoveringFullScreenTop = false }
            }
        }
    }
}
