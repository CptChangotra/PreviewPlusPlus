import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

struct TableOfSectionsSpaceView: View {
    @Bindable var session: WorkspaceSessionController
    @State private var collapsedSectionIDsByTab: [UUID: Set<String>] = [:]

    private struct SectionNode: Identifiable {
        let id: String
        let title: String
        let level: Int
        let pageIndex: Int?
        let chapterIndex: Int?
        var children: [SectionNode] = []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let activeTab = session.activeTab
            let roots = activeTab.map { buildSectionTree(for: $0) } ?? []
            let hasNestedBranches = roots.contains(where: { !$0.children.isEmpty })

            HStack {
                Label("Table of Sections", systemImage: "pin")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AppSurfaceColors.sidebarLabel)
                Spacer()
                if let activeTab, hasNestedBranches {
                    let branchIDs = collectBranchIDs(roots)
                    let collapsed = collapsedSectionIDsByTab[activeTab.id] ?? []
                    let allCollapsed = !branchIDs.isEmpty && branchIDs.isSubset(of: collapsed)
                    Button {
                        if allCollapsed {
                            collapsedSectionIDsByTab[activeTab.id] = []
                        } else {
                            collapsedSectionIDsByTab[activeTab.id] = branchIDs
                        }
                    } label: {
                        Image(systemName: allCollapsed ? "chevron.down.square" : "chevron.up.square")
                            .font(.system(size: 11))
                            .foregroundStyle(AppSurfaceColors.sidebarLabel)
                            .frame(width: 20, height: 20, alignment: .center)
                    }
                    .buttonStyle(.borderless)
                    .help(allCollapsed ? "Expand All Sections" : "Collapse All Sections")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            if let tab = activeTab {
                if roots.isEmpty {
                    ContentUnavailableView(
                        "No Sections",
                        systemImage: "pin",
                        description: Text("Headings, PDF outline items, or EPUB chapters appear here.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(roots) { node in
                                sectionRowTree(node: node, depth: 0, in: tab)
                            }
                        }
                        .padding(6)
                        .persistVerticalScrollOffset(
                            contextKey: "left:\(session.workspace.id.uuidString):outline:\(tab.id.uuidString)",
                            storedOffsetY: session.uiState.leftScrollOffsetY,
                            onScrollOffsetChanged: { session.updateLeftSidebarScrollOffset($0) }
                        )
                    }
                }
            } else {
                ContentUnavailableView(
                    "Nothing Open",
                    systemImage: "pin",
                    description: Text("Open a PDF, Markdown note, or EPUB to browse its sections.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(AppSurfaceColors.sidebarLabel)
    }

    private func isCollapsed(_ sectionID: String, in tabID: UUID) -> Bool {
        collapsedSectionIDsByTab[tabID]?.contains(sectionID) ?? false
    }

    private func toggleCollapsed(_ sectionID: String, in tabID: UUID) {
        var set = collapsedSectionIDsByTab[tabID] ?? []
        if set.contains(sectionID) {
            set.remove(sectionID)
        } else {
            set.insert(sectionID)
        }
        collapsedSectionIDsByTab[tabID] = set
    }

    private func sectionRowTree(node: SectionNode, depth: Int, in tab: TabState) -> AnyView {
        let hasChildren = !node.children.isEmpty
        let collapsed = isCollapsed(node.id, in: tab.id)

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if depth > 0 {
                        Spacer().frame(width: CGFloat(min(depth, 5) * 12))
                    }
                    if hasChildren {
                        Button {
                            toggleCollapsed(node.id, in: tab.id)
                        } label: {
                            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                                .frame(width: 14, height: 18, alignment: .center)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 14)
                    }

                    Button {
                        jump(to: node, in: tab)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: depth == 0 ? "pin.fill" : "circle.fill")
                                .font(.system(size: depth == 0 ? 8.5 : 4.5))
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                            Text(node.title)
                                .font(.system(size: 12, weight: depth == 0 ? .medium : .regular))
                                .lineLimit(1)
                            Spacer()
                            if let pageIndex = node.pageIndex {
                                Text("p.\(pageIndex + 1)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppSurfaceColors.sidebarMetadata)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

                if hasChildren && !collapsed {
                    ForEach(node.children) { child in
                        sectionRowTree(node: child, depth: depth + 1, in: tab)
                    }
                }
            }
        )
    }

    private func collectBranchIDs(_ nodes: [SectionNode]) -> Set<String> {
        var ids: Set<String> = []
        for node in nodes where !node.children.isEmpty {
            ids.insert(node.id)
            ids.formUnion(collectBranchIDs(node.children))
        }
        return ids
    }

    private func buildSectionTree(for tab: TabState) -> [SectionNode] {
        switch tab.kind {
        case .pdf:
            guard let doc = session.pdfDocuments[tab.id] else { return [] }
            if let root = doc.outlineRoot, root.numberOfChildren > 0 {
                func buildChildren(from outline: PDFOutline, prefix: String, level: Int) -> [SectionNode] {
                    var result: [SectionNode] = []
                    for i in 0..<outline.numberOfChildren {
                        guard let child = outline.child(at: i) else { continue }
                        let pageIdx = child.destination?.page.map { doc.index(for: $0) }
                        let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let nodePrefix = "\(prefix)/\(i)"
                        let nested = buildChildren(from: child, prefix: nodePrefix, level: level + 1)
                        if !label.isEmpty {
                            result.append(SectionNode(
                                id: "\(nodePrefix):\(label)",
                                title: label,
                                level: level,
                                pageIndex: pageIdx,
                                chapterIndex: nil,
                                children: nested
                            ))
                        } else {
                            result.append(contentsOf: nested)
                        }
                    }
                    return result
                }
                let outlineNodes = buildChildren(from: root, prefix: "pdf", level: 0)
                if !outlineNodes.isEmpty { return outlineNodes }
            }
            return (0..<doc.pageCount).map { idx in
                SectionNode(id: "page-\(idx)", title: "Page \(idx + 1)", level: 0, pageIndex: idx, chapterIndex: nil)
            }

        case .markdown:
            let text = session.markdownTexts[tab.id] ?? ""
            var flatHeadings: [(index: Int, level: Int, title: String)] = []
            for (lineIndex, line) in text.components(separatedBy: .newlines).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") {
                    let hashes = trimmed.prefix(while: { $0 == "#" })
                    let level = max(1, min(6, hashes.count))
                    let title = String(trimmed.dropFirst(hashes.count)).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty {
                        flatHeadings.append((lineIndex, level, title))
                    }
                }
            }
            return buildMarkdownHeadingTree(flatHeadings)

        case .epub:
            guard let epub = session.epubDocuments[tab.id] else { return [] }
            return epub.chapters.enumerated().map { idx, ch in
                SectionNode(id: "epub-\(idx):\(ch.title)", title: ch.title, level: 0, pageIndex: nil, chapterIndex: idx)
            }

        case .image, .graph, .unsupported:
            return []
        }
    }

    private func buildMarkdownHeadingTree(_ headings: [(index: Int, level: Int, title: String)]) -> [SectionNode] {
        // Recursive construction using slice ranges keeps tree building immutable and clean.
        func buildRange(_ start: Int, _ end: Int, minLevel: Int) -> [SectionNode] {
            var nodes: [SectionNode] = []
            var i = start
            while i < end {
                let current = headings[i]
                var childEnd = i + 1
                while childEnd < end, headings[childEnd].level > current.level {
                    childEnd += 1
                }
                let children = buildRange(i + 1, childEnd, minLevel: current.level + 1)
                nodes.append(SectionNode(
                    id: "md-\(current.index):\(current.level):\(current.title)",
                    title: current.title,
                    level: current.level,
                    pageIndex: nil,
                    chapterIndex: nil,
                    children: children
                ))
                i = childEnd
            }
            return nodes
        }
        return buildRange(0, headings.count, minLevel: 1)
    }

    private func jump(to item: SectionNode, in tab: TabState) {
        if let pageIndex = item.pageIndex, let idx = session.tabs.firstIndex(where: { $0.id == tab.id }) {
            if session.activeFreeTextSession?.tabID == tab.id {
                session.finishFreeTextEditing()
            }
            session.updateTabPDFPosition(
                tabID: tab.id,
                pageIndex: pageIndex,
                zoomScale: session.tabs[idx].zoomScale,
                recordHistoryJump: true
            )
        } else if let chapterIndex = item.chapterIndex {
            session.setEPUBChapter(chapterIndex, for: tab.id)
        } else if tab.kind == .markdown, let textView = session.markdownController(for: tab.id).textView {
            let nsString = textView.string as NSString
            let range = nsString.range(of: item.title)
            if range.location != NSNotFound {
                session.jumpToMarkdownLocation(range.location, in: tab.id)
            }
        }
    }
}
