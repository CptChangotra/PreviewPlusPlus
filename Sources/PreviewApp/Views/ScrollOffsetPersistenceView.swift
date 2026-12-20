import AppKit
import SwiftUI

/// Attaches to an enclosing SwiftUI `ScrollView`'s `NSScrollView` to restore and persist
/// vertical scroll offset across restarts and workspace switches.
struct ScrollOffsetPersistenceView: NSViewRepresentable {
    let contextKey: String
    let storedOffsetY: Double
    let onScrollOffsetChanged: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScrollOffsetChanged: onScrollOffsetChanged)
    }

    func makeNSView(context: Context) -> ScrollObserverAnchorView {
        let view = ScrollObserverAnchorView(frame: .zero)
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: ScrollObserverAnchorView, context: Context) {
        context.coordinator.onScrollOffsetChanged = onScrollOffsetChanged
        nsView.coordinator = context.coordinator
        context.coordinator.attachIfNeeded(to: nsView, contextKey: contextKey, storedOffsetY: storedOffsetY)
    }

    @MainActor
    final class Coordinator: NSObject {
        var onScrollOffsetChanged: (Double) -> Void
        private weak var observedClipView: NSClipView?
        nonisolated(unsafe) private var boundsObserver: NSObjectProtocol?
        private var lastContextKey: String = ""
        private var restoredForCurrentKey = false
        private var isRestoring = false

        init(onScrollOffsetChanged: @escaping (Double) -> Void) {
            self.onScrollOffsetChanged = onScrollOffsetChanged
        }

        deinit {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }
        }

        func attachIfNeeded(to anchorView: NSView, contextKey: String, storedOffsetY: Double) {
            if lastContextKey != contextKey {
                lastContextKey = contextKey
                restoredForCurrentKey = false
            }

            if restoredForCurrentKey, let observedClipView,
               observedClipView === anchorView.enclosingScrollView?.contentView { return }
            DispatchQueue.main.async { [weak self, weak anchorView] in
                guard let self, let anchorView, self.lastContextKey == contextKey else { return }
                guard let scrollView = anchorView.enclosingScrollView else { return }
                let clipView = scrollView.contentView

                if self.observedClipView !== clipView {
                    if let boundsObserver = self.boundsObserver {
                        NotificationCenter.default.removeObserver(boundsObserver)
                        self.boundsObserver = nil
                    }
                    self.observedClipView = clipView
                    clipView.postsBoundsChangedNotifications = true
                    self.boundsObserver = NotificationCenter.default.addObserver(
                        forName: NSView.boundsDidChangeNotification,
                        object: clipView,
                        queue: .main
                    ) { [weak self, weak clipView] _ in
                        MainActor.assumeIsolated {
                            guard let self, let clipView, self.observedClipView === clipView else { return }
                            self.handleClipViewBoundsChanged(clipView)
                        }
                    }
                }

                if !self.restoredForCurrentKey {
                    self.restoreOffsetIfReady(storedOffsetY, in: scrollView, attempt: 0)
                }
            }
        }

        private func restoreOffsetIfReady(_ targetOffsetY: Double, in scrollView: NSScrollView, attempt: Int) {
            let clipView = scrollView.contentView
            guard let docView = scrollView.documentView else { return }

            let clampedTarget = max(0, targetOffsetY)
            if clampedTarget <= 0.5 {
                restoredForCurrentKey = true
                return
            }

            let maxScrollable = max(0.0, Double(docView.bounds.height - clipView.bounds.height))
            if maxScrollable < clampedTarget * 0.5, attempt < 4 {
                let key = lastContextKey
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(75)) { [weak self, weak scrollView] in
                    guard let self, let scrollView, self.lastContextKey == key, !self.restoredForCurrentKey else { return }
                    self.restoreOffsetIfReady(targetOffsetY, in: scrollView, attempt: attempt + 1)
                }
                return
            }

            restoredForCurrentKey = true
            let finalOffset = min(maxScrollable, clampedTarget)
            isRestoring = true
            let targetY: CGFloat = docView.isFlipped
                ? CGFloat(finalOffset)
                : CGFloat(max(0.0, Double(docView.bounds.height - clipView.bounds.height) - finalOffset))
            docView.scroll(NSPoint(x: clipView.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clipView)
            DispatchQueue.main.async { [weak self] in
                self?.isRestoring = false
            }
        }

        private func handleClipViewBoundsChanged(_ clipView: NSClipView) {
            guard restoredForCurrentKey, !isRestoring, let docView = clipView.documentView else { return }
            let offsetY: Double
            if docView.isFlipped {
                offsetY = max(0.0, Double(clipView.bounds.origin.y))
            } else {
                offsetY = max(0.0, Double(docView.bounds.height - clipView.bounds.height - clipView.bounds.origin.y))
            }
            onScrollOffsetChanged(offsetY)
        }
    }
}

final class ScrollObserverAnchorView: NSView {
    weak var coordinator: ScrollOffsetPersistenceView.Coordinator?

    override var isHidden: Bool {
        get { true }
        set { super.isHidden = true }
    }
}

extension View {
    func persistVerticalScrollOffset(
        contextKey: String,
        storedOffsetY: Double,
        onScrollOffsetChanged: @escaping (Double) -> Void
    ) -> some View {
        background(
            ScrollOffsetPersistenceView(
                contextKey: contextKey,
                storedOffsetY: storedOffsetY,
                onScrollOffsetChanged: onScrollOffsetChanged
            )
            .frame(width: 0, height: 0)
        )
    }
}
