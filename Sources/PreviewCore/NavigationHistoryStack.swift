import Foundation

/// Where a reader is within a chapter. A chapter reflows, so it takes more than a scroll offset to find the place again.
public struct EPUBSpot: Equatable, Sendable {
    public let cfi: String?
    public let scrollY: Double?
    public let scrollRatio: Double?

    public init(cfi: String? = nil, scrollY: Double? = nil, scrollRatio: Double? = nil) {
        self.cfi = cfi
        self.scrollY = scrollY
        self.scrollRatio = scrollRatio
    }
}

/// A point within a single tab's in-document navigation history.
public struct NavigationLocation: Equatable, Sendable {
    public let filePath: String?
    public let pageIndex: Int?
    public let chapterIndex: Int?
    public let epubSpot: EPUBSpot?
    public let cursorLocation: Int?
    public let headingAnchor: String?

    public init(
        filePath: String? = nil,
        pageIndex: Int? = nil,
        chapterIndex: Int? = nil,
        epubSpot: EPUBSpot? = nil,
        cursorLocation: Int? = nil,
        headingAnchor: String? = nil
    ) {
        self.filePath = filePath
        self.pageIndex = pageIndex
        self.chapterIndex = chapterIndex
        self.epubSpot = epubSpot
        self.cursorLocation = cursorLocation
        self.headingAnchor = headingAnchor
    }
}

/// Bounded back/forward stack scoped to a single tab (never switches tabs).
public struct NavigationHistoryStack: Equatable, Sendable {
    public private(set) var current: NavigationLocation?
    public private(set) var backStack: [NavigationLocation] = []
    public private(set) var forwardStack: [NavigationLocation] = []

    private let maxEntries: Int

    public init(initialLocation: NavigationLocation? = nil, maxEntries: Int = 100) {
        self.current = initialLocation
        self.maxEntries = max(1, maxEntries)
    }

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }

    /// Records a jump to a new location inside this tab, pushing `current` onto back history and clearing forward history.
    public mutating func visit(_ location: NavigationLocation) {
        if current == nil {
            current = location
            return
        }
        guard current != location else { return }
        if let current, backStack.last != current {
            backStack.append(current)
            if backStack.count > maxEntries {
                backStack.removeFirst(backStack.count - maxEntries)
            }
        }
        current = location
        forwardStack.removeAll()
    }

    /// Updates the current location in place without pushing history (used for continuous page scrolling).
    public mutating func updateCurrentInPlace(_ location: NavigationLocation) {
        current = location
    }

    @discardableResult
    public mutating func goBack() -> NavigationLocation? {
        guard let previous = backStack.popLast() else { return nil }
        if let current, forwardStack.last != current {
            forwardStack.append(current)
        }
        current = previous
        return previous
    }

    @discardableResult
    public mutating func goForward() -> NavigationLocation? {
        guard let next = forwardStack.popLast() else { return nil }
        if let current, backStack.last != current {
            backStack.append(current)
        }
        current = next
        return next
    }

    public mutating func reset(to location: NavigationLocation? = nil) {
        current = location
        backStack.removeAll()
        forwardStack.removeAll()
    }
}
