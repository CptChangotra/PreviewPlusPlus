import AppKit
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
        guard let rawURL, rawURL.isFileURL else { return nil }
        return ((rawURL as NSURL).filePathURL ?? rawURL).standardizedFileURL
    }

    nonisolated static func loadDroppedFileURL(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (URL?, String?) -> Void
    ) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
            completion(resolveDroppedFileURL(from: item), error?.localizedDescription)
        }
    }

    static func accept(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController,
        openInTab: Bool = false, targetPaneID: UUID? = nil
    ) -> Bool {
        accept(providers, in: session) { url in
            session.receiveDroppedFile(url, openInTab: openInTab, targetPaneID: targetPaneID)
        }
    }

    static func acceptInDirectory(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController, folder: URL? = nil
    ) -> Bool {
        accept(providers, in: session) { url in
            await session.receiveDirectoryDrop(url, into: folder)
        }
    }

    private static func accept(
        _ providers: [NSItemProvider], in session: WorkspaceSessionController,
        receive: @escaping @MainActor (URL) async -> Void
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
                        await receive(url)
                    } else {
                        session.showStatus(errorDescription ?? "Could not read the dropped file.", duration: 6)
                    }
                }
            }
        }
        return !fileProviders.isEmpty
    }
}

/// Makes a sidebar row part of a folder's drop area. A folder's own row and every row below it share it.
struct SidebarFolderDropTile: ViewModifier {
    /// Where a file dropped on this row goes. Nil adds no area, which leaves the drop to the workspace root.
    let folder: URL?
    let frames: DropTargetFramesBox
    let isInScrollView: Bool
    /// The folder's own row draws the border. The rows below it are only tinted.
    var isFolderRow = true
    /// The workspace root, which has its own border around the sidebar and tints no rows.
    var root: URL?
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if let folder {
            content
                .background {
                    SidebarDropRegion(frames: frames, kind: .folder(folder, inScrollView: isInScrollView))
                        // Rows are 2 points apart, so each covers half the gap.
                        .padding(.vertical, isInScrollView ? -1 : 0)
                }
                .background {
                    if isTinted(folder) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(contrast == .increased ? 0.24 : 0.12))
                    }
                }
                .overlay {
                    if isFolderRow, frames.highlightedDirectoryTarget == .folder(folder) {
                        SidebarDropHighlight()
                    }
                }
        } else {
            content
        }
    }

    private func isTinted(_ folder: URL) -> Bool {
        guard case .folder(let target) = frames.highlightedDirectoryTarget, target != root else { return false }
        if folder == target { return !isFolderRow }
        return folder.path.hasPrefix(target.path + "/")
    }
}

struct LeftSidebarFileDropTarget: ViewModifier {
    let session: WorkspaceSessionController
    let frames: DropTargetFramesBox
    @State private var targeted = false

    func body(content: Content) -> some View {
        if session.visibleSidebarSpace == .directory {
            content
                .background {
                    SidebarDropRegion(frames: frames, kind: .island)
                }
                .overlay {
                    if frames.highlightedDirectoryTarget == .workspace {
                        SidebarDropHighlight(cornerRadius: 12)
                    }
                }
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], delegate: WorkspaceWindowFileDropDelegate(
                    session: session, dropTargetFrames: frames, surface: .sidebar
                ))
                .onDisappear { frames.endDirectoryDrag() }
        } else {
            content
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    targeted = false
                    return PDFPageDropSupport.acceptLeftSidebarDrop(providers: providers, session: session)
                }
                .overlay {
                    if targeted { SidebarDropHighlight(cornerRadius: 12) }
                }
        }
    }
}

// DropInfo points belong to whichever SwiftUI drop target received the event. Use
// native window coordinates for the sidebar, its scroll viewport, and its folder tiles.
struct SidebarDropRegion: NSViewRepresentable {
    let frames: DropTargetFramesBox
    let kind: SidebarDropRegionView.Kind

    func makeNSView(context: Context) -> SidebarDropRegionView {
        let view = SidebarDropRegionView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: SidebarDropRegionView, context: Context) {
        view.kind = kind
        if view.frames !== frames {
            view.frames?.sidebarRegions.remove(view)
            view.frames = frames
            frames.sidebarRegions.add(view)
        }
    }

    static func dismantleNSView(_ view: SidebarDropRegionView, coordinator: ()) {
        view.frames?.sidebarRegions.remove(view)
    }
}

final class SidebarDropRegionView: NSView {
    enum Kind: Equatable {
        case island
        case viewport
        case folder(URL, inScrollView: Bool)
    }

    var kind = Kind.island
    weak var frames: DropTargetFramesBox?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func contains(_ point: CGPoint, in window: NSWindow) -> Bool {
        guard self.window === window, !isHiddenOrHasHiddenAncestor else { return false }
        let local = convert(point, from: nil)
        return bounds.contains(local) && visibleRect.contains(local)
    }
}

struct SidebarDropHighlight: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    var cornerRadius: CGFloat = 5

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { timeline in
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(Color.accentColor, lineWidth: contrast == .increased ? 3 : 2)
                .opacity(reduceMotion || Int(timeline.date.timeIntervalSinceReferenceDate / 0.35).isMultiple(of: 2) ? 1 : 0.28)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
