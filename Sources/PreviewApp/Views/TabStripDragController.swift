import AppKit
import PreviewCore
import SwiftUI

enum TabBarEntry: Identifiable, Equatable {
    case singleTab(TabState)
    case splitCluster(UUID, [TabState])

    var id: String {
        switch self {
        case .singleTab(let tab): "tab-\(tab.id.uuidString)"
        case .splitCluster(let groupID, _): "split-\(groupID.uuidString)"
        }
    }

    var isPinned: Bool {
        switch self {
        case .singleTab(let tab): tab.isPinned
        case .splitCluster: false
        }
    }

    var primaryTabID: UUID {
        switch self {
        case .singleTab(let tab): tab.id
        case .splitCluster(_, let members): members.first?.id ?? UUID()
        }
    }

    var tabIDs: [UUID] {
        switch self {
        case .singleTab(let tab): [tab.id]
        case .splitCluster(_, let members): members.map(\.id)
        }
    }

    @MainActor
    func width(tabWidth: CGFloat) -> CGFloat {
        guard case .splitCluster(_, let members) = self else { return tabWidth }
        let count = CGFloat(members.count)
        let minimumWidth = 72 * count
            + TopTabBarView.splitSlotInnerGap * (count - 1)
            + 2 * TopTabBarView.splitSlotInnerPadding
        return max(tabWidth * widthShare, minimumWidth)
    }

    /// How many tabs wide the entry is while there is room. The names in a split stay readable that way.
    var widthShare: CGFloat {
        guard case .splitCluster(_, let members) = self else { return 1 }
        return max(1, CGFloat(members.count) * 0.65)
    }

    static func build(from tabs: [TabState]) -> [TabBarEntry] {
        let groups = Dictionary(grouping: tabs.filter { $0.splitGroupID != nil }) { $0.splitGroupID }
        var seen: Set<UUID> = []
        return tabs.compactMap { tab in
            guard let groupID = tab.splitGroupID, let members = groups[groupID], members.count > 1 else {
                return .singleTab(tab)
            }
            return seen.insert(groupID).inserted ? .splitCluster(groupID, members) : nil
        }
    }
}

/// Pure geometric helpers for live tab reordering, midpoint swaps, and gap hit-testing.
enum TabStripDragMath {
    struct Slot: Equatable {
        let id: String
        let minX: CGFloat
        let width: CGFloat

        var maxX: CGFloat { minX + width }
        var centerX: CGFloat { minX + width * 0.5 }
    }

    static func buildSlots(widths: [(id: String, width: CGFloat)], spacing: CGFloat) -> [Slot] {
        var slots: [Slot] = []
        slots.reserveCapacity(widths.count)
        var cursor: CGFloat = 0
        for item in widths {
            slots.append(Slot(id: item.id, minX: cursor, width: item.width))
            cursor += item.width + spacing
        }
        return slots
    }

    /// Returns the target index if the dragged item's visual bounds crossed a neighbor's midpoint.
    static func nextSwapIndex(
        currentIndex: Int,
        visualMinX: CGFloat,
        visualWidth: CGFloat,
        slots: [Slot]
    ) -> Int? {
        guard slots.indices.contains(currentIndex) else { return nil }
        let visualMaxX = visualMinX + visualWidth

        if currentIndex + 1 < slots.count {
            let rightNeighbor = slots[currentIndex + 1]
            if visualMaxX > rightNeighbor.centerX {
                return currentIndex + 1
            }
        }
        if currentIndex - 1 >= 0 {
            let leftNeighbor = slots[currentIndex - 1]
            if visualMinX < leftNeighbor.centerX {
                return currentIndex - 1
            }
        }
        return nil
    }

    /// The side of a pane a tab would open on, or nil over the middle of it, where a drop does nothing.
    static func splitZone(at point: CGPoint, panes: [(id: UUID, frame: CGRect)]) -> PaneDropZone? {
        guard let pane = panes.first(where: { $0.frame.contains(point) }) else { return nil }
        let edge = pane.frame.width * 0.35
        guard point.x < pane.frame.minX + edge || point.x > pane.frame.maxX - edge else { return nil }
        let (left, right) = pane.frame.divided(atDistance: pane.frame.width / 2, from: .minXEdge)
        let after = point.x > pane.frame.midX
        return PaneDropZone(paneID: pane.id, after: after, rect: after ? right : left)
    }

    /// Resolves a title-bar click inside an entry or the small horizontal gap between adjacent entries.
    static func hitEntryID(
        at point: CGPoint,
        entryFrames: [(id: String, frame: CGRect)],
        maxGap: CGFloat
    ) -> String? {
        if let direct = entryFrames.first(where: { $0.frame.contains(point) }) {
            return direct.id
        }
        let sorted = entryFrames.sorted { $0.frame.minX < $1.frame.minX }
        for index in 0..<max(0, sorted.count - 1) {
            let left = sorted[index]
            let right = sorted[index + 1]
            let yRange = min(left.frame.minY, right.frame.minY)...max(left.frame.maxY, right.frame.maxY)
            guard yRange.contains(point.y) else { continue }
            let gap = right.frame.minX - left.frame.maxX
            guard gap >= 0, gap <= maxGap + 2,
                  point.x >= left.frame.maxX, point.x <= right.frame.minX else { continue }
            let distLeft = abs(point.x - left.frame.maxX)
            let distRight = abs(right.frame.minX - point.x)
            return distLeft <= distRight ? left.id : right.id
        }
        return nil
    }
}

struct PaneDropZone: Equatable {
    let paneID: UUID
    let after: Bool
    /// In window coordinates, measured from the top left.
    let rect: CGRect
}

/// A tab held over the documents.
struct TabCanvasDrop: Equatable {
    var point: CGPoint
    var label: String
    var symbol: String
    var zone: PaneDropZone?
}

/// Manages 60fps AppKit-driven live tab dragging, neighbor spring offsets, edge auto-scroll, and Esc cancel.
@MainActor
@Observable
final class TabStripDragController {
    enum DragTarget: Equatable {
        case entry(entryID: String)
        case subTab(tabID: UUID, groupID: UUID)
    }

    private struct ActiveDragSession {
        var target: DragTarget
        let startScreenPoint: NSPoint
        let startWindowPointX: CGFloat
        var pointerOffsetInItem: CGFloat
        /// The tab that was pressed, even once its whole split group moves with it.
        let pressedTabID: UUID
        /// The tab shown while the pressed one is held over the documents, so that it can be dropped beside it.
        let partnerTabID: UUID?
        let initialTabs: [TabState]
        let initialActiveTabID: UUID?
        let initialFocusedPaneID: UUID?
        let frozenEntries: [TabBarEntry]
        let frozenTabWidth: CGFloat
        let frozenSlots: [TabStripDragMath.Slot]
        let initialStripOriginXInTitleBar: CGFloat
        let initialScrollOffsetX: CGFloat
        var lastWindowPointX: CGFloat
        var hasCrossedThreshold: Bool = false
        var cancelledByEsc: Bool = false
    }

    private(set) var isDragging = false
    private(set) var isSettling = false
    private(set) var activeTarget: DragTarget?
    private(set) var draggedOffsetX: CGFloat = 0
    private(set) var frozenEntries: [TabBarEntry]?
    private(set) var canvasDrop: TabCanvasDrop?
    private(set) var frozenTabWidth: CGFloat = TopTabBarView.standardTabWidth
    /// The dragged tab is held outside its window. Its slot fades.
    private(set) var isOutsideWindow = false
    /// Where a tab from another window would arrive, as a position among this strip's entries.
    private(set) var incomingEntry: Int?

    @ObservationIgnored var outsideDrag: OutsideTabDrag?
    @ObservationIgnored var dragLabel: NSPanel?
    @ObservationIgnored var isStripInteractive = false
    @ObservationIgnored var liveEntries: [TabBarEntry] = []
    @ObservationIgnored var liveTabWidth: CGFloat = TopTabBarView.standardTabWidth
    @ObservationIgnored var viewportFrameInTitleBar: CGRect = .zero
    /// The strip stays put while its tabs slide, so this is the only frame the view has to report.
    @ObservationIgnored var stripFrameInTitleBar: CGRect = .zero
    @ObservationIgnored weak var scrollView: NSScrollView?
    @ObservationIgnored weak var dropFrames: DropTargetFramesBox?

    @ObservationIgnored private var dragSession: ActiveDragSession?
    @ObservationIgnored private var autoScrollTimer: Timer?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private weak var activeWindow: NSWindow?
    @ObservationIgnored private weak var activeSession: WorkspaceSessionController?

    private static let dragThreshold: CGFloat = 4.0
    /// How far below the strip a tab must be pulled, so that a crooked drag along the strip stays a reorder.
    private static let canvasMargin: CGFloat = 36
    private static let autoScrollMargin: CGFloat = 34.0
    private static let settleDuration: TimeInterval = 0.20

    var isTrackingMouse: Bool {
        dragSession != nil
    }

    func updateLayout(
        entries: [TabBarEntry],
        tabWidth: CGFloat,
        isInteractive: Bool
    ) {
        self.liveEntries = entries
        self.liveTabWidth = tabWidth
        self.isStripInteractive = isInteractive
    }

    /// Where the entries rest in the title bar. Worked out from their order and widths, because the frames
    /// the tabs report are wrong while they slide, and can stay wrong after a slide is cut short.
    func restingEntryFrames() -> [(id: String, frame: CGRect)] {
        let slots = slots(for: liveEntries, tabWidth: liveTabWidth)
        let originX = stripOriginXInTitleBar()
        return slots.map { slot in
            (slot.id, CGRect(x: originX + slot.minX, y: stripFrameInTitleBar.minY,
                             width: slot.width, height: stripFrameInTitleBar.height))
        }
    }

    /// Where the tabs of a split rest inside its entry.
    func restingSubTabFrames(of members: [TabState], in entryFrame: CGRect) -> [(id: UUID, frame: CGRect)] {
        let width = TopTabBarView.splitSubTabWidth(forPaneCount: members.count, slotWidth: entryFrame.width)
        let height = TopTabBarView.splitSubTabHeight
        return members.enumerated().map { index, member in
            (member.id, CGRect(
                x: entryFrame.minX + TopTabBarView.splitSlotInnerPadding + CGFloat(index) * (width + TopTabBarView.splitSlotInnerGap),
                y: entryFrame.midY - TopTabBarView.contentLift - height / 2,
                width: width, height: height
            ))
        }
    }

    func isDraggedEntry(_ entryID: String) -> Bool {
        (isDragging || isSettling) && activeTarget == .entry(entryID: entryID)
    }

    func isDraggedSubTab(_ tabID: UUID) -> Bool {
        guard isDragging || isSettling else { return false }
        if case .subTab(let draggedID, _) = activeTarget {
            return draggedID == tabID
        }
        return false
    }

    func neighborOffsetX(for entry: TabBarEntry, liveEntries: [TabBarEntry], tabWidth: CGFloat) -> CGFloat {
        guard (isDragging || isSettling),
              let frozenEntries,
              !isDraggedEntry(entry.id),
              let frozenIndex = frozenEntries.firstIndex(where: { $0.id == entry.id }),
              let liveIndex = liveEntries.firstIndex(where: { $0.id == entry.id }) else {
            return 0
        }
        let frozenSlots = slots(for: frozenEntries, tabWidth: frozenTabWidth)
        let liveSlots = slots(for: liveEntries, tabWidth: tabWidth)
        guard frozenSlots.indices.contains(frozenIndex), liveSlots.indices.contains(liveIndex) else {
            return 0
        }
        return liveSlots[liveIndex].minX - frozenSlots[frozenIndex].minX
    }

    func subTabOffsetX(
        for subTab: TabState,
        inGroup groupID: UUID,
        liveMembers: [TabState],
        subWidth: CGFloat
    ) -> CGFloat {
        if isDraggedSubTab(subTab.id) {
            return draggedOffsetX
        }
        guard (isDragging || isSettling),
              case .subTab(_, let activeGroupID) = activeTarget,
              activeGroupID == groupID,
              let frozenCluster = frozenEntries?.first(where: {
                  if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                  return false
              }),
              case .splitCluster(_, let frozenMembers) = frozenCluster,
              let frozenIndex = frozenMembers.firstIndex(where: { $0.id == subTab.id }),
              let liveIndex = liveMembers.firstIndex(where: { $0.id == subTab.id }) else {
            return 0
        }
        let step = subWidth + TopTabBarView.splitSlotInnerGap
        return CGFloat(liveIndex - frozenIndex) * step
    }

    func handleMouseDown(
        atTitleBarPoint point: CGPoint,
        screenPoint: NSPoint,
        window: NSWindow,
        session: WorkspaceSessionController
    ) -> Bool {
        // With nothing docked, the strip's last known place is empty air unless the bar is open.
        guard !session.hidesChrome || (!session.isFullScreen && session.showsFocusBar) else { return false }
        guard isStripInteractive,
              !liveEntries.isEmpty,
              !isOverCloseButton(point) else {
            return false
        }

        // Resolve sub-tab first (inside split clusters), then entry or gap between entries.
        let hit = resolveHitTarget(at: point)
        guard let (target, selectedTabID) = hit else { return false }

        // Clean up any prior settle before starting a new interaction.
        cancelSettleImmediately()

        let previousTabID = session.activeTab?.id
        // Focus immediately on mouseDown (standard browser tab feel, before drag threshold).
        session.selectTab(selectedTabID)
        // A tab already in the split moves within it. Any other joins what was open before it was pressed.
        let partnerID: UUID? = if case .subTab = target {
            nil
        } else if let previousTabID, previousTabID != selectedTabID {
            previousTabID
        } else {
            session.orderedTabsForSwitcher.first { $0.id != selectedTabID }?.id
        }

        let frozenSlots = slots(for: liveEntries, tabWidth: liveTabWidth)
        let currentScrollX = scrollView?.contentView.bounds.origin.x ?? 0
        let stripOriginX = stripOriginXInTitleBar()

        let pointerOffset: CGFloat
        switch target {
        case .entry(let entryID):
            if let slot = frozenSlots.first(where: { $0.id == entryID }) {
                let pointerInStrip = point.x - stripOriginX
                pointerOffset = min(max(0, pointerInStrip - slot.minX), slot.width)
            } else {
                pointerOffset = liveTabWidth * 0.5
            }
        case .subTab(let tabID, let groupID):
            if let entryFrame = restingEntryFrames().first(where: { $0.id == "split-\(groupID.uuidString)" })?.frame,
               let subFrame = restingSubTabFrames(of: session.splitTabs(in: groupID), in: entryFrame)
                   .first(where: { $0.id == tabID })?.frame {
                pointerOffset = min(max(0, point.x - subFrame.minX), subFrame.width)
            } else {
                pointerOffset = 44
            }
        }

        activeWindow = window
        activeSession = session
        dragSession = ActiveDragSession(
            target: target,
            startScreenPoint: screenPoint,
            startWindowPointX: point.x,
            pointerOffsetInItem: pointerOffset,
            pressedTabID: selectedTabID,
            partnerTabID: partnerID,
            initialTabs: session.tabs,
            initialActiveTabID: session.uiState.activeTabID,
            initialFocusedPaneID: session.uiState.focusedPaneID,
            frozenEntries: liveEntries,
            frozenTabWidth: liveTabWidth,
            frozenSlots: frozenSlots,
            initialStripOriginXInTitleBar: stripOriginX,
            initialScrollOffsetX: currentScrollX,
            lastWindowPointX: point.x
        )
        return true
    }

    func handleMouseDragged(
        screenPoint: NSPoint,
        window: NSWindow,
        session: WorkspaceSessionController
    ) {
        guard var current = dragSession, !current.cancelledByEsc else { return }

        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        current.lastWindowPointX = windowPoint.x

        if !current.hasCrossedThreshold {
            let dx = screenPoint.x - current.startScreenPoint.x
            let dy = screenPoint.y - current.startScreenPoint.y
            guard hypot(dx, dy) >= Self.dragThreshold else {
                dragSession = current
                return
            }
            current.hasCrossedThreshold = true
            dragSession = current
            frozenEntries = current.frozenEntries
            frozenTabWidth = current.frozenTabWidth
            activeTarget = current.target
            isDragging = true
            startAutoScrollTimer()
        } else {
            dragSession = current
        }

        if let tab = session.tabs.first(where: { $0.id == current.pressedTabID }),
           updateOutsideDrag(screenPoint: screenPoint, window: window, session: session, tab: tab) {
            leaveStrip(for: tab, session: session)
            return
        }
        if isOutsideWindow {
            isOutsideWindow = false
            startAutoScrollTimer()
        }

        let point = CGPoint(x: windowPoint.x, y: window.frame.height - windowPoint.y)
        if updateCanvasDrop(at: point, session: session) { return }
        updateDragPosition(windowPointX: windowPoint.x, session: session)
    }

    /// The tab waits in its slot while it is held outside the window.
    private func leaveStrip(for tab: TabState, session: WorkspaceSessionController) {
        guard !isOutsideWindow, let current = dragSession else { return }
        isOutsideWindow = true
        stopAutoScrollTimer()
        if canvasDrop != nil {
            canvasDrop = nil
            if tab.splitGroupID == nil { session.activateTab(tab.id) }
        }
        withAnimation(.snappy(duration: Self.settleDuration)) {
            draggedOffsetX = restingOffsetX(of: current)
        }
    }

    func setIncomingEntry(_ entry: Int?) {
        if incomingEntry != entry { incomingEntry = entry }
    }

    /// Cancels a drag whose window is going away.
    func abandonDrag() {
        stopAutoScrollTimer()
        endOutsideDrag()
        dragSession = nil
    }

    /// Returns true while the tab is held over the documents, where it no longer moves along the strip.
    private func updateCanvasDrop(at point: CGPoint, session: WorkspaceSessionController) -> Bool {
        guard let current = dragSession, let dropFrames,
              let pressed = session.tabs.first(where: { $0.id == current.pressedTabID }) else { return false }
        var area = dropFrames.canvasFrame
        // In Focus Mode the canvas starts at the top of the window, under the strip.
        let top = max(area.minY, viewportFrameInTitleBar.maxY) + Self.canvasMargin
        area.size.height = area.maxY - top
        area.origin.y = top
        let isMember = pressed.splitGroupID != nil
        guard area.contains(point) else {
            if canvasDrop != nil {
                canvasDrop = nil
                if !isMember { session.activateTab(pressed.id) }
            }
            return false
        }
        if canvasDrop == nil, !isMember, let partner = current.partnerTabID {
            session.activateTab(partner)
        }
        var drop = TabCanvasDrop(point: point, label: pressed.title, symbol: pressed.kind.systemImage)
        if !isMember, current.partnerTabID == nil {
            drop.label = "Open another file to split"
        } else if !isMember, session.panes.count >= session.maxVisiblePaneCount {
            drop.label = "No room for another pane"
            drop.symbol = "rectangle.split.3x1"
        } else {
            let frames = session.resolvedSplitLayout.visiblePanes.compactMap { pane in
                dropFrames.paneFrames[pane.id].map { (id: pane.id, frame: $0) }
            }
            drop.zone = TabStripDragMath.splitZone(at: point, panes: frames.filter { $0.id != pressed.id })
        }
        if canvasDrop != drop { canvasDrop = drop }
        return true
    }

    func handleMouseUp(session: WorkspaceSessionController) {
        stopAutoScrollTimer()
        guard let current = dragSession else { return }
        dragSession = nil

        if current.cancelledByEsc || !current.hasCrossedThreshold {
            return
        }

        if let outside = outsideDrag {
            endOutsideDrag()
            isOutsideWindow = false
            // The strip shows the live tabs again before one of them leaves.
            finishSettleImmediately()
            let destination: TabMoveDestination? = switch outside.destination {
            case .source: nil
            case .window: outside.target.map { .window($0, index: outside.index) }
            case .newWindow: .newWindow(at: outside.point)
            }
            if let destination, session.coordinator.moveTab(current.pressedTabID, from: session, to: destination) { return }
            session.persistTabsAndUI()
            return
        }

        if let drop = canvasDrop {
            canvasDrop = nil
            let pressedID = current.pressedTabID
            if let zone = drop.zone, session.splitTab(pressedID, beside: zone.paneID, after: zone.after) {
                finishSettleImmediately()
                return
            }
            session.activateTab(pressedID)
        }

        session.persistTabsAndUI()
        // Animate dragged item smoothly into its live resting slot.
        beginSettle(to: restingOffsetX(of: current))
    }

    @discardableResult
    func cancelDrag(session: WorkspaceSessionController) -> Bool {
        guard var current = dragSession else { return false }
        stopAutoScrollTimer()
        endOutsideDrag()
        isOutsideWindow = false
        if canvasDrop != nil {
            canvasDrop = nil
            session.activateTab(current.pressedTabID)
        }
        current.cancelledByEsc = true
        dragSession = current

        if !current.hasCrossedThreshold {
            dragSession = nil
            return false
        }

        withAnimation(.snappy(duration: Self.settleDuration)) {
            session.restoreTabOrderSnapshot(
                current.initialTabs,
                activeTabID: current.initialActiveTabID,
                focusedPaneID: current.initialFocusedPaneID
            )
            draggedOffsetX = 0
        }
        isDragging = false
        isSettling = true
        scheduleSettleCompletion()
        return true
    }

    // MARK: - Private Drag Mechanics

    private func updateDragPosition(windowPointX: CGFloat, session: WorkspaceSessionController) {
        guard var current = dragSession, current.hasCrossedThreshold, !current.cancelledByEsc else { return }

        let currentScrollX = scrollView?.contentView.bounds.origin.x ?? 0
        let stripOriginX = current.initialStripOriginXInTitleBar - (currentScrollX - current.initialScrollOffsetX)
        let pointerInStrip = windowPointX - stripOriginX

        switch current.target {
        case .entry(let entryID):
            guard let frozenIdx = current.frozenEntries.firstIndex(where: { $0.id == entryID }),
                  current.frozenSlots.indices.contains(frozenIdx) else { return }
            let frozenSlot = current.frozenSlots[frozenIdx]
            let totalWidth = current.frozenSlots.last?.maxX ?? frozenSlot.width
            let minBound: CGFloat = -6
            let maxBound: CGFloat = max(minBound, totalWidth - frozenSlot.width + 6)
            let desiredVisualMinX = min(max(pointerInStrip - current.pointerOffsetInItem, minBound), maxBound)
            draggedOffsetX = desiredVisualMinX - frozenSlot.minX

            // Perform all crossed midpoint swaps in order (supports fast flicks across 10+ tabs).
            var currentEntries = TabBarEntry.build(from: session.tabs)
            var currentSlots = slots(for: currentEntries, tabWidth: current.frozenTabWidth)
            while let liveIdx = currentEntries.firstIndex(where: { $0.id == entryID }),
                  let swapIdx = TabStripDragMath.nextSwapIndex(
                      currentIndex: liveIdx,
                      visualMinX: desiredVisualMinX,
                      visualWidth: frozenSlot.width,
                      slots: currentSlots
                  ),
                  currentEntries[swapIdx].isPinned == currentEntries[liveIdx].isPinned {
                let sourceTabID = currentEntries[liveIdx].primaryTabID
                let targetTabID = currentEntries[swapIdx].primaryTabID
                let after = swapIdx > liveIdx
                withAnimation(.snappy(duration: 0.20)) {
                    session.reorderTab(sourceTabID, relativeTo: targetTabID, after: after, persist: false)
                }
                currentEntries = TabBarEntry.build(from: session.tabs)
                currentSlots = slots(for: currentEntries, tabWidth: current.frozenTabWidth)
            }

        case .subTab(let tabID, let groupID):
            let clusterID = "split-\(groupID.uuidString)"
            guard let frozenClusterIdx = current.frozenEntries.firstIndex(where: { $0.id == clusterID }),
                  case .splitCluster(_, let frozenMembers) = current.frozenEntries[frozenClusterIdx],
                  let frozenSubIdx = frozenMembers.firstIndex(where: { $0.id == tabID }),
                  current.frozenSlots.indices.contains(frozenClusterIdx) else { return }

            let clusterSlot = current.frozenSlots[frozenClusterIdx]
            let subWidth = TopTabBarView.splitSubTabWidth(forPaneCount: frozenMembers.count, slotWidth: clusterSlot.width)
            let subSlots = TabStripDragMath.buildSlots(
                widths: frozenMembers.map { ($0.id.uuidString, subWidth) },
                spacing: TopTabBarView.splitSlotInnerGap
            )
            guard subSlots.indices.contains(frozenSubIdx) else { return }

            let clusterContentStartX = clusterSlot.minX + TopTabBarView.splitSlotInnerPadding
            let frozenSubMinX = clusterContentStartX + subSlots[frozenSubIdx].minX
            let desiredSubVisualMinX = pointerInStrip - current.pointerOffsetInItem

            // If dragged well past the split cluster edge and other top-level entries exist, promote to whole-cluster drag.
            let clusterExitMargin: CGFloat = 18
            if current.frozenEntries.count > 1,
               (desiredSubVisualMinX < clusterSlot.minX - clusterExitMargin
                || desiredSubVisualMinX + subWidth > clusterSlot.maxX + clusterExitMargin) {
                let promotedOffset = min(max(0, pointerInStrip - clusterSlot.minX), clusterSlot.width)
                current.target = .entry(entryID: clusterID)
                current.pointerOffsetInItem = promotedOffset
                dragSession = current
                activeTarget = current.target
                updateDragPosition(windowPointX: windowPointX, session: session)
                return
            }

            let minSubBound = clusterContentStartX - 2
            let maxSubBound = clusterSlot.maxX - TopTabBarView.splitSlotInnerPadding - subWidth + 2
            let clampedSubMinX = min(max(desiredSubVisualMinX, minSubBound), maxSubBound)
            draggedOffsetX = clampedSubMinX - frozenSubMinX

            let relativeSubMinX = clampedSubMinX - clusterContentStartX
            var liveMembers = session.splitTabs(in: groupID)
            var currentSubSlots = TabStripDragMath.buildSlots(
                widths: liveMembers.map { ($0.id.uuidString, subWidth) },
                spacing: TopTabBarView.splitSlotInnerGap
            )
            while let liveSubIdx = liveMembers.firstIndex(where: { $0.id == tabID }),
                  let swapIdx = TabStripDragMath.nextSwapIndex(
                      currentIndex: liveSubIdx,
                      visualMinX: relativeSubMinX,
                      visualWidth: subWidth,
                      slots: currentSubSlots
                  ) {
                let targetID = liveMembers[swapIdx].id
                let after = swapIdx > liveSubIdx
                withAnimation(.snappy(duration: 0.20)) {
                    session.reorderTab(tabID, relativeTo: targetID, after: after, persist: false)
                }
                liveMembers = session.splitTabs(in: groupID)
                currentSubSlots = TabStripDragMath.buildSlots(
                    widths: liveMembers.map { ($0.id.uuidString, subWidth) },
                    spacing: TopTabBarView.splitSlotInnerGap
                )
            }
        }
    }

    /// How far the dragged item is from where it started to where it now rests.
    private func restingOffsetX(of current: ActiveDragSession) -> CGFloat {
        let targetOffsetX: CGFloat
        switch current.target {
        case .entry(let entryID):
            let liveSlots = slots(for: liveEntries, tabWidth: liveTabWidth)
            if let frozenIdx = current.frozenEntries.firstIndex(where: { $0.id == entryID }),
               let liveIdx = liveEntries.firstIndex(where: { $0.id == entryID }),
               current.frozenSlots.indices.contains(frozenIdx),
               liveSlots.indices.contains(liveIdx) {
                targetOffsetX = liveSlots[liveIdx].minX - current.frozenSlots[frozenIdx].minX
            } else {
                targetOffsetX = 0
            }
        case .subTab(let tabID, let groupID):
            if let frozenCluster = current.frozenEntries.first(where: {
                if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                return false
            }),
               case .splitCluster(_, let frozenMembers) = frozenCluster,
               let liveCluster = liveEntries.first(where: {
                   if case .splitCluster(let gid, _) = $0 { return gid == groupID }
                   return false
               }),
               case .splitCluster(_, let liveMembers) = liveCluster,
               let frozenIdx = frozenMembers.firstIndex(where: { $0.id == tabID }),
               let liveIdx = liveMembers.firstIndex(where: { $0.id == tabID }) {
                let clusterWidth = liveCluster.width(tabWidth: liveTabWidth)
                let subWidth = TopTabBarView.splitSubTabWidth(forPaneCount: liveMembers.count, slotWidth: clusterWidth)
                let step = subWidth + TopTabBarView.splitSlotInnerGap
                targetOffsetX = CGFloat(liveIdx - frozenIdx) * step
            } else {
                targetOffsetX = 0
            }
        }
        return targetOffsetX
    }

    private func beginSettle(to targetOffsetX: CGFloat) {
        isDragging = false
        isSettling = true
        withAnimation(.snappy(duration: Self.settleDuration)) {
            draggedOffsetX = targetOffsetX
        }
        scheduleSettleCompletion()
    }

    private func scheduleSettleCompletion() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled else { return }
            self.finishSettleImmediately()
        }
    }

    private func finishSettleImmediately() {
        settleTask?.cancel()
        settleTask = nil
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            isDragging = false
            isSettling = false
            activeTarget = nil
            draggedOffsetX = 0
            frozenEntries = nil
        }
    }

    private func cancelSettleImmediately() {
        guard isSettling || settleTask != nil else { return }
        finishSettleImmediately()
    }

    private func isOverCloseButton(_ point: CGPoint) -> Bool {
        func hits(_ button: (size: CGFloat, trailing: CGFloat), in tab: CGRect, lift: CGFloat) -> Bool {
            CGRect(
                x: tab.maxX - button.trailing - button.size, y: tab.midY - lift - button.size / 2,
                width: button.size, height: button.size
            ).insetBy(dx: -2, dy: -2).contains(point)
        }
        return zip(liveEntries, restingEntryFrames()).contains { entry, resting in
            switch entry {
            case .singleTab:
                hits(TopTabBarView.closeButton, in: resting.frame, lift: TopTabBarView.contentLift)
            case .splitCluster(_, let members):
                restingSubTabFrames(of: members, in: resting.frame).contains {
                    hits(TopTabBarView.splitCloseButton, in: $0.frame, lift: 0)
                }
            }
        }
    }

    private func resolveHitTarget(at point: CGPoint) -> (DragTarget, UUID)? {
        let entryFrames = restingEntryFrames()
        // Check sub-tabs inside split clusters first.
        for (entry, resting) in zip(liveEntries, entryFrames) {
            guard case .splitCluster(let groupID, let members) = entry else { continue }
            if let hitSubID = TabStripDragMath.hitEntryID(
                at: point,
                entryFrames: restingSubTabFrames(of: members, in: resting.frame).map { ($0.id.uuidString, $0.frame) },
                maxGap: TopTabBarView.splitSlotInnerGap
            ), let uuid = UUID(uuidString: hitSubID) {
                return (.subTab(tabID: uuid, groupID: groupID), uuid)
            }
        }

        if let hitEntryID = TabStripDragMath.hitEntryID(
            at: point,
            entryFrames: entryFrames,
            maxGap: TopTabBarView.tabSpacing
        ), let entry = liveEntries.first(where: { $0.id == hitEntryID }) {
            return (.entry(entryID: entry.id), entry.primaryTabID)
        }
        return nil
    }

    private func slots(for entries: [TabBarEntry], tabWidth: CGFloat) -> [TabStripDragMath.Slot] {
        TabStripDragMath.buildSlots(
            widths: entries.map { ($0.id, $0.width(tabWidth: tabWidth)) },
            spacing: TopTabBarView.tabSpacing
        )
    }

    private func stripOriginXInTitleBar() -> CGFloat {
        if stripFrameInTitleBar != .zero {
            return stripFrameInTitleBar.minX
        }
        let scrollX = scrollView?.contentView.bounds.origin.x ?? 0
        return viewportFrameInTitleBar.minX + 4 - scrollX
    }

    // MARK: - Edge Auto-Scroll

    private func startAutoScrollTimer() {
        stopAutoScrollTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepAutoScroll()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimer = timer
    }

    private func stopAutoScrollTimer() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func stepAutoScroll() {
        guard let current = dragSession,
              current.hasCrossedThreshold,
              !current.cancelledByEsc,
              canvasDrop == nil,
              let scrollView,
              let documentView = scrollView.documentView,
              let session = activeSession,
              viewportFrameInTitleBar.width > 0 else {
            return
        }

        let clipView = scrollView.contentView
        let maxScrollX = max(0, documentView.frame.width - clipView.bounds.width)
        guard maxScrollX > 0.5 else { return }

        let x = current.lastWindowPointX
        let leftEdge = viewportFrameInTitleBar.minX + Self.autoScrollMargin
        let rightEdge = viewportFrameInTitleBar.maxX - Self.autoScrollMargin

        var deltaX: CGFloat = 0
        if x < leftEdge {
            let ratio = min(1.5, max(0.15, (leftEdge - x) / Self.autoScrollMargin))
            deltaX = -9.0 * ratio
        } else if x > rightEdge {
            let ratio = min(1.5, max(0.15, (x - rightEdge) / Self.autoScrollMargin))
            deltaX = 9.0 * ratio
        }

        guard deltaX != 0 else { return }
        let currentOrigin = clipView.bounds.origin
        let nextX = min(max(0, currentOrigin.x + deltaX), maxScrollX)
        guard abs(nextX - currentOrigin.x) > 0.05 else { return }

        clipView.setBoundsOrigin(NSPoint(x: nextX, y: currentOrigin.y))
        scrollView.reflectScrolledClipView(clipView)
        updateDragPosition(windowPointX: x, session: session)
    }
}

/// Captures the enclosing NSScrollView of the horizontal tab strip for 60fps edge auto-scrolling.
struct TabStripScrollViewProbe: NSViewRepresentable {
    let dragController: TabStripDragController

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onScrollViewFound = { [weak dragController] scrollView in
            dragController?.scrollView = scrollView
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onScrollViewFound = { [weak dragController] scrollView in
            dragController?.scrollView = scrollView
        }
        nsView.reportScrollView()
    }

    final class ProbeNSView: NSView {
        var onScrollViewFound: ((NSScrollView?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportScrollView()
        }

        func reportScrollView() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onScrollViewFound?(self.enclosingScrollView)
            }
        }
    }
}
