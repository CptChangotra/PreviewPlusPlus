import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Space 2: PDF Pages Grid View (Drag & Drop from Other PDFs + Reorder)

struct PDFPagesGridSpaceView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController

    @State private var draggedPageIndex: Int?
    @State private var dropTargetedPageIndex: Int?
    @State private var isDropZoneTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PDF Pages")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if let (_, doc) = session.activePDFDocument() {
                    Text("\(doc.pageCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                }
                Button {
                    session.isSlideInSheetPresented = true
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 12))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                }
                .buttonStyle(.borderless)
                .disabled(session.activeTab?.kind != .pdf)
                .help("Slide In Pages from PDF (⌘⌥S)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.45)

            if let (tab, doc) = session.activePDFDocument() {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                        ForEach(0..<doc.pageCount, id: \.self) { index in
                            pageGridCard(tab: tab, doc: doc, index: index)
                        }
                    }
                    .padding(10)

                    // Bottom drop target to append another PDF
                    dropAppendZone(doc: doc)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                }
            } else {
                ContentUnavailableView(
                    "No Active PDF",
                    systemImage: "doc.richtext",
                    description: Text("Open a PDF to view pages in a grid and drag-and-drop pages from other PDFs.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func pageGridCard(tab: TabState, doc: PDFDocument, index: Int) -> some View {
        let isCurrent = tab.pdfPageIndex == index
        let isDropTarget = dropTargetedPageIndex == index
        let thumb = coordinator.pdfEngine.thumbnail(for: doc, pageIndex: index, size: CGSize(width: 110, height: 145))

        return Button {
            session.goToPDFPage(index)
        } label: {
            VStack(spacing: 4) {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(
                                    isDropTarget
                                        ? Color.accentColor
                                        : (isCurrent ? session.workspace.color.swiftUIColor : Color.primary.opacity(0.12)),
                                    lineWidth: isDropTarget || isCurrent ? 2 : 1
                                )
                        )
                } else {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.secondary.opacity(0.1))
                        .frame(width: 78, height: 104)
                }

                Text("Page \(index + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
            }
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isCurrent ? session.workspace.color.swiftUIColor.opacity(0.13) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onDrag {
            draggedPageIndex = index
            return NSItemProvider(object: "previewpp-page:\(index)" as NSString)
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: Binding(
            get: { dropTargetedPageIndex == index },
            set: { targeted in
                dropTargetedPageIndex = targeted ? index : (dropTargetedPageIndex == index ? nil : dropTargetedPageIndex)
            }
        )) { providers in
            handleDrop(providers: providers, insertAt: index + 1, reorderTargetIndex: index)
        }
        .contextMenu {
            Button("Go to Page \(index + 1)") {
                session.goToPDFPage(index)
            }
            Divider()
            Button("Add Blank Page After") {
                session.goToPDFPage(index)
                session.addStyledPage(.blank)
            }
            Button("Add Ruled Page After") {
                session.goToPDFPage(index)
                session.addStyledPage(.ruled)
            }
            Divider()
            Button("Rotate Left") {
                session.goToPDFPage(index)
                session.rotateCurrentPDFPage(by: -90)
            }
            Button("Rotate Right") {
                session.goToPDFPage(index)
                session.rotateCurrentPDFPage(by: 90)
            }
            if doc.pageCount > 1 {
                Divider()
                Button("Delete Page", role: .destructive) {
                    session.goToPDFPage(index)
                    session.deleteCurrentPDFPage()
                }
            }
        }
    }

    private func dropAppendZone(doc: PDFDocument) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "plus.rectangle.on.rectangle")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
            Text("Drop a PDF here to slide in pages")
                .font(.caption2)
                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
                .foregroundStyle(isDropZoneTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropZoneTargeted) { providers in
            handleDrop(providers: providers, insertAt: doc.pageCount, reorderTargetIndex: nil)
        }
    }

    private func handleDrop(providers: [NSItemProvider], insertAt: Int, reorderTargetIndex: Int?) -> Bool {
        if let sourceIdx = draggedPageIndex, let targetIdx = reorderTargetIndex {
            draggedPageIndex = nil
            if sourceIdx != targetIdx {
                session.movePDFPage(from: sourceIdx, to: targetIdx)
                return true
            }
        }

        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    session.slideInPDFFromURL(url, at: insertAt)
                }
            }
        }
        return accepted
    }
}
