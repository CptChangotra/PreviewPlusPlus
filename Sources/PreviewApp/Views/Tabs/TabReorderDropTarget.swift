import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

struct TabReorderDrag: Codable, Sendable {
    static let contentType = UTType(exportedAs: "com.previewplusplus.tab-reorder", conformingTo: .data)

    let tabID: UUID
    let sessionID: UUID

    static func provider(for tabID: UUID, in sessionID: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        let drag = Self(tabID: tabID, sessionID: sessionID)
        guard let data = try? JSONEncoder().encode(drag) else { return provider }
        provider.registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

struct TabReorderDropTarget: ViewModifier {
    let tab: TabState
    let session: WorkspaceSessionController
    let axis: Axis

    @State var size: CGSize = .zero
    @State private var dropAfter: Bool?

    func body(content: Content) -> some View {
        let indicatorAlignment: Alignment = switch (axis, dropAfter == true) {
        case (.horizontal, false): .leading
        case (.horizontal, true): .trailing
        case (.vertical, false): .top
        case (.vertical, true): .bottom
        }

        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onDrop(of: [TabReorderDrag.contentType], delegate: TabReorderDropDelegate(
                targetID: tab.id, session: session, axis: axis, size: size, dropAfter: $dropAfter
            ))
            .overlay(alignment: indicatorAlignment) {
                if dropAfter != nil {
                    if tab.splitGroupID != nil {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
                            .allowsHitTesting(false)
                    } else {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: axis == .horizontal ? 2 : nil, height: axis == .vertical ? 2 : nil)
                            .padding(.horizontal, axis == .horizontal ? 7 : 6)
                            .padding(.vertical, axis == .horizontal ? 5 : 0)
                            .allowsHitTesting(false)
                    }
                }
            }
    }
}

private struct TabReorderDropDelegate: DropDelegate {
    let targetID: UUID
    let session: WorkspaceSessionController
    let axis: Axis
    let size: CGSize
    @Binding var dropAfter: Bool?

    func dropEntered(info: DropInfo) {
        dropAfter = isAfter(info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        dropAfter = isAfter(info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        dropAfter = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        dropAfter = nil
        guard let provider = info.itemProviders(for: [TabReorderDrag.contentType]).first else { return false }
        let after = isAfter(info.location)
        provider.loadDataRepresentation(forTypeIdentifier: TabReorderDrag.contentType.identifier) { [weak session] data, _ in
            guard let data, let drag = try? JSONDecoder().decode(TabReorderDrag.self, from: data) else { return }
            Task { @MainActor in
                guard let session else { return }
                if drag.sessionID == session.tabDragSessionID {
                    session.reorderTab(drag.tabID, relativeTo: targetID, after: after)
                } else if let source = session.coordinator.sessions.values.first(where: { $0.tabDragSessionID == drag.sessionID }),
                          let index = session.tabs.firstIndex(where: { $0.id == targetID }) {
                    session.coordinator.moveTab(drag.tabID, from: source, to: .window(session, index: index + (after ? 1 : 0)))
                }
            }
        }
        return true
    }

    private func isAfter(_ location: CGPoint) -> Bool {
        switch axis {
        case .horizontal: location.x >= size.width / 2
        case .vertical: location.y >= size.height / 2
        }
    }
}
