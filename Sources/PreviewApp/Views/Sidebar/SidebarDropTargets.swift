import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum WorkspaceFileDrop {
    static func accept(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController,
        folder: URL? = nil, openInTab: Bool = false
    ) -> Bool {
        let workspaceID = session.workspace.id
        let workspaceRoot = session.workspace.rootURL
        let groupID = session.activeGroup?.id
        let type = UTType.fileURL.identifier
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, error in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                let errorDescription = error?.localizedDescription
                Task { @MainActor in
                    guard session.workspace.id == workspaceID,
                          session.workspace.rootURL == workspaceRoot,
                          session.activeGroup?.id == groupID else { return }
                    if let url {
                        session.receiveDroppedFile(url, into: folder, openInTab: openInTab)
                    } else {
                        session.showStatus(errorDescription ?? "Could not read the dropped file.", duration: 6)
                    }
                }
            }
        }
        return !fileProviders.isEmpty
    }
}

struct FolderDropTarget: ViewModifier {
    let session: WorkspaceSessionController
    let folder: URL?
    @State var targeted = false

    func body(content: Content) -> some View {
        if let folder, session.workspace.rootURL != nil, session.activeGroup == nil {
            content
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $targeted) {
                    WorkspaceFileDrop.accept($0, in: session, folder: folder)
                }
                .overlay {
                    if targeted { SidebarDropBorder() }
                }
        } else {
            content
        }
    }
}

struct SidebarDropBorder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { timeline in
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(reduceMotion || Int(timeline.date.timeIntervalSinceReferenceDate / 0.35).isMultiple(of: 2) ? 1 : 0.28)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
