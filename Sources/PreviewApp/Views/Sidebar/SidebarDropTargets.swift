import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum WorkspaceFileDrop {
    nonisolated static func resolveDroppedFileURL(from item: NSSecureCoding?) -> URL? {
        let rawURL: URL?
        if let url = item as? URL {
            rawURL = url
        } else if let data = item as? Data {
            rawURL = URL(dataRepresentation: data, relativeTo: nil)
        } else if let string = item as? String {
            rawURL = URL(string: string)
        } else {
            rawURL = nil
        }
        guard let rawURL else { return nil }
        return ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
    }

    nonisolated static func loadDroppedFileURL(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (URL?, String?) -> Void
    ) {
        if provider.canLoadObject(ofClass: URL.self) {
            nonisolated(unsafe) let fallbackProvider = provider
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let url {
                    let normalized = ((url as NSURL).filePathURL ?? url).standardizedFileURL
                    completion(normalized, nil)
                } else {
                    fallbackProvider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, itemError in
                        let resolved = resolveDroppedFileURL(from: item)
                        completion(resolved, itemError?.localizedDescription ?? error?.localizedDescription)
                    }
                }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            completion(resolveDroppedFileURL(from: item), error?.localizedDescription)
        }
    }

    static func accept(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController,
        folder: URL? = nil, openInTab: Bool = false, targetPaneID: UUID? = nil
    ) -> Bool {
        let workspaceID = session.workspace.id
        let workspaceRoot = session.workspace.rootURL
        let groupID = session.activeGroup?.id
        let type = UTType.fileURL.identifier
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        for provider in fileProviders {
            loadDroppedFileURL(from: provider) { url, errorDescription in
                Task { @MainActor in
                    guard session.workspace.id == workspaceID,
                          session.workspace.rootURL == workspaceRoot,
                          session.activeGroup?.id == groupID else { return }
                    if let url {
                        session.receiveDroppedFile(url, into: folder, openInTab: openInTab, targetPaneID: targetPaneID)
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
