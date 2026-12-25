import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct VerticalTabsSpaceView: View {
    private static let headerHeight: CGFloat = 36
    private static let rowHeight: CGFloat = 38
    private static let rowSpacing: CGFloat = 2
    private static let listPadding: CGFloat = 6
    private static let footerHeight: CGFloat = 32

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: WorkspaceSessionController
    let availableHeight: CGFloat
    @State private var hoveredTabID: UUID?
    @State private var currentPage = 0

    static func rowsPerPage(availableHeight: CGFloat, tabCount: Int) -> Int {
        let rowStride = rowHeight + rowSpacing
        let listHeight = availableHeight - headerHeight - 1 - 2 * listPadding + rowSpacing
        let visibleRows = max(1, Int(listHeight / rowStride))
        if tabCount <= visibleRows { return visibleRows }
        // Make room for the page controls only when the full list cannot fit.
        return max(1, Int((listHeight - footerHeight) / rowStride))
    }

    var body: some View {
        let rowsPerPage = Self.rowsPerPage(availableHeight: availableHeight, tabCount: session.tabs.count)
        let pageCount = max(1, (session.tabs.count + rowsPerPage - 1) / rowsPerPage)
        let page = min(currentPage, pageCount - 1)
        let start = page * rowsPerPage
        let end = min(start + rowsPerPage, session.tabs.count)
        let fullPageHeight = CGFloat(rowsPerPage) * (Self.rowHeight + Self.rowSpacing)
            - Self.rowSpacing + 2 * Self.listPadding
        let activePage = session.tabs.firstIndex { $0.id == session.uiState.activeTabID }
            .map { $0 / rowsPerPage }

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Open Tabs", systemImage: "rectangle.stack")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.activeGroup == nil {
                    Button {
                        session.requestNewGroup()
                    } label: {
                        Image(systemName: "t.square")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20, alignment: .center)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("New Group")
                    .hoverLabel("New Group")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Self.headerHeight)

            Divider().opacity(0.45).frame(height: 1)

            if session.tabs.isEmpty {
                ContentUnavailableView(
                    "No Open Tabs",
                    systemImage: "rectangle.stack",
                    description: Text("Open files from the workspace or press ⌘T to start.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(Array(zip(start..<end, session.tabs[start..<end])), id: \.1.id) { index, tab in
                        verticalTabRow(tab: tab, index: index)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity,
                                    removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                                )
                            )
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.20), value: session.tabs.map(\.id))
                .padding(Self.listPadding)
                .frame(height: pageCount > 1 ? fullPageHeight : nil, alignment: .top)

                if pageCount > 1 {
                    pageControls(page: page, pageCount: pageCount)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: !session.tabs.isEmpty)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            WorkspaceFileDrop.accept(providers, in: session, openInTab: true)
        }
        .onChange(of: pageCount) { _, count in
            currentPage = min(currentPage, count - 1)
        }
        .onChange(of: activePage, initial: true) { _, activePage in
            if let activePage { currentPage = activePage }
        }
    }

    private func pageControls(page: Int, pageCount: Int) -> some View {
        HStack {
            Button("Previous Page", systemImage: "chevron.left") {
                currentPage = page - 1
            }
            .disabled(page == 0)
            Spacer()
            Text("\(page + 1) of \(pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button("Next Page", systemImage: "chevron.right") {
                currentPage = page + 1
            }
            .disabled(page + 1 == pageCount)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: Self.footerHeight)
    }

    private func verticalTabRow(tab: TabState, index: Int) -> some View {
        let isDirty = session.markdownDirtyTabs.contains(tab.id) || session.pdfDirtyTabs.contains(tab.id)
        let isHovered = hoveredTabID == tab.id
        let tag = session.tag(for: tab.filePath)

        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text((tab.title as NSString).deletingPathExtension)
                        .font(.system(size: 12.5))
                        .foregroundStyle(isHovered ? AppSurfaceColors.sidebarLabelHovered : AppSurfaceColors.sidebarLabel)
                        .lineLimit(1)
                    if isDirty {
                        Circle()
                            .fill(session.headerColor.swiftUIColor)
                            .frame(width: 5, height: 5)
                    }
                }
                Text(tab.fileURL.deletingLastPathComponent().lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if tab.splitGroupID != nil {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .help("Part of a split group")
            }
            if tag != .none {
                Circle()
                    .fill(tag.swiftUIColor)
                    .frame(width: 7, height: 7)
                    .help(tag.displayName)
            }

            FileExtensionBadgeView(url: tab.fileURL)
            if index < 9 && !isHovered {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.quaternary)
            }

            if isHovered {
                Button {
                    session.requestCloseTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Tab (⌘W)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(MiddleClickAction { session.requestCloseTab(tab.id) })
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? AppSurfaceColors.sidebarButtonFill : Color.clear)
        )
        .contentShape(Rectangle())
        .help(tab.title)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                if hovering || hoveredTabID == tab.id {
                    hoveredTabID = hovering ? tab.id : nil
                }
            }
        }
        .onTapGesture {
            session.selectTab(tab.id)
        }
        .onDrag { TabReorderDrag.provider(for: tab.id, in: session.tabDragSessionID) }
        .modifier(TabReorderDropTarget(tab: tab, session: session, axis: .vertical))
        .contextMenu {
            TabContextMenu(session: session, tab: tab)
        }
    }
}
