import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

struct TitleBarHitRegion: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case bar, control, tabViewport, tabStrip, tabItem }

    let kind: Kind
    let frame: CGRect

    static func isEmptySpace(at point: CGPoint, regions: [Self]) -> Bool {
        guard regions.contains(where: { $0.kind == .bar && $0.frame.contains(point) }),
              !regions.contains(where: { $0.kind == .control && $0.frame.contains(point) }) else { return false }
        let inTabViewport = regions.contains { $0.kind == .tabViewport && $0.frame.contains(point) }
        guard inTabViewport else { return true }
        if regions.contains(where: { ($0.kind == .tabItem || $0.kind == .tabStrip) && $0.frame.contains(point) }) {
            return false
        }
        // Treat small horizontal gaps between adjacent tab items as tab edge, not window drag.
        let tabItems = regions.filter { $0.kind == .tabItem }.sorted { $0.frame.minX < $1.frame.minX }
        for index in 0..<max(0, tabItems.count - 1) {
            let left = tabItems[index].frame
            let right = tabItems[index + 1].frame
            let yRange = min(left.minY, right.minY)...max(left.maxY, right.maxY)
            if yRange.contains(point.y),
               point.x >= left.maxX,
               point.x <= right.minX,
               (right.minX - left.maxX) <= 8 {
                return false
            }
        }
        return true
    }
}

struct TitleBarHitRegionKey: PreferenceKey {
    static let defaultValue: [TitleBarHitRegion] = []

    static func reduce(value: inout [TitleBarHitRegion], nextValue: () -> [TitleBarHitRegion]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func registerTitleBarRegion(_ kind: TitleBarHitRegion.Kind) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: TitleBarHitRegionKey.self, value: [
                        TitleBarHitRegion(kind: kind, frame: proxy.frame(in: .named("previewTitleBar")))
                    ])
                    .allowsHitTesting(false)
            }
        }
    }
}
