import PreviewCore
import SwiftUI

/// Arc-style floating command/address bar (`Cmd+T`) searching files scoped strictly to the current workspace.
struct QuickOpenAddressBar: View {
    @Bindable var session: WorkspaceSessionController
    var onDismiss: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var isMacWideSearch: Bool = false
    @State private var macSearchResults: [WorkspaceSearchResult] = []
    @State private var blockedMacFolders: [URL] = []
    @State private var activeMetadataQuery: NSMetadataQuery?
    @FocusState private var isSearchFocused: Bool

    private var results: [WorkspaceSearchResult] {
        if isMacWideSearch {
            return macSearchResults
        }
        return session.searchCurrentWorkspaceFiles(query: query)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    let wsColor = session.headerColor.swiftUIColor
                    if isMacWideSearch {
                        Button {
                            isMacWideSearch = false
                            stopMacSpotlightQuery()
                        } label: {
                            HStack(alignment: .center, spacing: 5) {
                                Image(systemName: "laptopcomputer")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Mac (PDF & MD)")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 1.25)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Press ⌫ on empty query or click to return to workspace search")
                    } else {
                        HStack(alignment: .center, spacing: 5) {
                            if session.activeGroup == nil {
                                Text("📚")
                                    .font(.system(size: 11))
                            } else {
                                Image(systemName: "t.square")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .frame(width: 13, height: 13, alignment: .center)
                            }
                            Text(session.headerTitle)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(wsColor.opacity(0.20), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(wsColor.opacity(0.85), lineWidth: 1.25)
                        )
                    }

                    TextField(
                        isMacWideSearch
                            ? "Search any PDF or Markdown on Mac…"
                            : "Search files in \(session.headerTitle) (⌫ for Mac)…",
                        text: $query
                    )
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            openSelected(inSplit: false)
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider().opacity(0.45)

                if isMacWideSearch && !blockedMacFolders.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("Access needed for \(blockedMacFolders.map(\.lastPathComponent).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Grant Access…") {
                            if let first = blockedMacFolders.first {
                                _ = LocationPermissionPrompter.shared.promptWithOpenPanel(for: first, isDirectory: true)
                                runMacSearch()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.08))
                    Divider().opacity(0.45)
                }

                if results.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text(
                            session.workspace.rootURL == nil && session.tabs.isEmpty && session.activeGroup == nil
                                ? "Open files or link an optional workspace folder (⌘⇧O) to search."
                                : "No matching files in \(session.headerTitle)"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .padding(.horizontal, 20)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                    resultRow(item, isSelected: index == selectedIndex)
                                        .id(index)
                                        .onTapGesture {
                                            selectedIndex = index
                                            openSelected(inSplit: false, inNewTab: true)
                                        }
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 320)
                        .onChange(of: selectedIndex) { _, newIdx in
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }

                    Divider().opacity(0.45)

                    HStack(spacing: 14) {
                        hint("↑↓", "Select")
                        hint("↩", "New Tab")
                        Button {
                            openSelected(inSplit: true)
                        } label: {
                            hint("⌘↩", "Open in Split")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                        hint("⌫", isMacWideSearch ? "Workspace" : "Search Mac")
                        Spacer()
                        hint("⎋", "Close")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
            }
            .frame(width: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.24), radius: 28, y: 12)
            .padding(.top, 76)
        }
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
        }
        .onDisappear {
            stopMacSpotlightQuery()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
            if isMacWideSearch {
                runMacSearch()
            }
        }
        .onKeyPress(.delete) {
            guard query.isEmpty else { return .ignored }
            isMacWideSearch.toggle()
            selectedIndex = 0
            if isMacWideSearch {
                runMacSearch()
            } else {
                stopMacSpotlightQuery()
            }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                selectedIndex = (selectedIndex + 1) % results.count
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = (selectedIndex - 1 + results.count) % results.count
            }
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private func resultRow(_ item: WorkspaceSearchResult, isSelected: Bool) -> some View {
        let tag = session.tag(for: item.url.path)
        return HStack(spacing: 10) {
            FileTypeIconView(kind: item.kind, url: item.url, size: 13)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if item.relativePath != item.fileName {
                    Text(item.relativePath)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer()

            if tag != .none {
                Text(tag.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tag.swiftUIColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(tag.swiftUIColor)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? session.workspace.color.swiftUIColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption2.monospaced().weight(.medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func openSelected(inSplit: Bool, inNewTab: Bool = true) {
        let list = results
        guard !list.isEmpty else { return }
        let safeIndex = min(max(0, selectedIndex), list.count - 1)
        let target = list[safeIndex]
        onDismiss()
        if inSplit {
            session.openFileInSplitPane(target.url)
        } else {
            session.openFile(target.url, inNewTab: inNewTab)
        }
    }

    private func runMacSearch() {
        stopMacSpotlightQuery()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaultRoots = [
            home.appendingPathComponent("Documents", isDirectory: true),
            home.appendingPathComponent("Desktop", isDirectory: true),
            home.appendingPathComponent("Downloads", isDirectory: true)
        ]
        let fs = FileSystemService()
        blockedMacFolders = defaultRoots.filter { url in
            FileManager.default.fileExists(atPath: url.path) && !fs.checkDirectoryAccess(at: url)
        }
        // Immediate local fallback results so the UI is instant
        macSearchResults = fs.searchPDFAndMarkdownFiles(query: trimmed, in: defaultRoots, limit: 36)

        // Native Spotlight query across the entire Mac
        let mdQuery = NSMetadataQuery()
        mdQuery.searchScopes = [NSMetadataQueryLocalComputerScope]
        let typePredicate = NSPredicate(
            format: "(kMDItemContentType == %@ OR kMDItemFSName ENDSWITH[cd] %@ OR kMDItemFSName ENDSWITH[cd] %@ OR kMDItemFSName ENDSWITH[cd] %@ OR kMDItemFSName ENDSWITH[cd] %@)",
            "com.adobe.pdf", ".pdf", ".md", ".markdown", ".mdown"
        )
        if trimmed.isEmpty {
            mdQuery.predicate = typePredicate
        } else {
            let namePredicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", trimmed)
            mdQuery.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [typePredicate, namePredicate])
        }
        mdQuery.sortDescriptors = [NSSortDescriptor(key: kMDItemContentModificationDate as String, ascending: false)]

        NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: mdQuery,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                applySpotlightResults()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: mdQuery,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                applySpotlightResults()
            }
        }
        activeMetadataQuery = mdQuery
        mdQuery.start()
    }

    private func applySpotlightResults() {
        guard isMacWideSearch, let mdQuery = activeMetadataQuery else { return }
        mdQuery.disableUpdates()
        defer { mdQuery.enableUpdates() }

        var collected: [WorkspaceSearchResult] = []
        var seen = Set<String>()
        let maxCount = min(mdQuery.resultCount, 40)
        for idx in 0..<maxCount {
            guard let item = mdQuery.result(at: idx) as? NSMetadataItem,
                  let path = item.value(forAttribute: kMDItemPath as String) as? String else { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let kind = DocumentKind.detect(for: url)
            guard kind == .pdf || kind == .markdown else { continue }
            guard seen.insert(url.path).inserted else { continue }
            let parent = url.deletingLastPathComponent().lastPathComponent
            collected.append(
                WorkspaceSearchResult(
                    url: url,
                    relativePath: parent + "/" + url.lastPathComponent,
                    kind: kind
                )
            )
        }
        if !collected.isEmpty {
            macSearchResults = collected
        }
    }

    private func stopMacSpotlightQuery() {
        if let q = activeMetadataQuery {
            q.stop()
            NotificationCenter.default.removeObserver(self, name: nil, object: q)
            activeMetadataQuery = nil
        }
    }
}
