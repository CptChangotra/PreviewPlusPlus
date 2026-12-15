import AppKit
import PreviewCore
import SwiftUI

/// Floating Quick Open panel for workspace, group, and Mac-wide file searches.
struct QuickOpenAddressBar: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Bindable var session: WorkspaceSessionController
    var onDismiss: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var isMacWideSearch: Bool = false
    @State private var macRunner = MacSpotlightSearchRunner()
    @FocusState private var isSearchFocused: Bool

    private var hasWorkspaceScope: Bool {
        session.workspace.rootURL != nil || session.activeGroup != nil || !session.externalFilePaths.isEmpty
    }

    private var searchKinds: Set<DocumentKind> { coordinator.appSettings.searchKinds }

    private var emptyResultsMessage: String {
        if searchKinds.isEmpty { return "Enable a file format in Settings → Search." }
        if isMacWideSearch { return "No matching files on this Mac." }
        if let scopedFolder = session.scopedSearchFolderURL {
            return "No matching files in \(scopedFolder.lastPathComponent)"
        }
        if !hasWorkspaceScope && session.tabs.isEmpty {
            return "Open files or link a workspace folder (⌘⇧O) to search."
        }
        return "No matching files in \(session.headerTitle)"
    }

    private var results: [WorkspaceSearchResult] {
        if isMacWideSearch {
            return macRunner.results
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
                            toggleMacWideSearch()
                        } label: {
                            HStack(alignment: .center, spacing: 5) {
                                Image(systemName: "laptopcomputer")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Mac")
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
                    } else if let scopedFolder = session.scopedSearchFolderURL {
                        Button {
                            session.scopedSearchFolderURL = nil
                            selectedIndex = 0
                        } label: {
                            HStack(alignment: .center, spacing: 5) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(scopedFolder.lastPathComponent)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .opacity(0.75)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(wsColor.opacity(0.20), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(wsColor.opacity(0.85), lineWidth: 1.25)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Click or press ⌫ on empty query to search the whole workspace")
                    } else {
                        Button {
                            toggleMacWideSearch()
                        } label: {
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
                        .buttonStyle(.plain)
                        .help("Press ⌫ on empty query or click to search files on this Mac")
                    }

                    TextField(
                        isMacWideSearch
                            ? "Search files on this Mac…"
                            : (session.scopedSearchFolderURL.map { "Search in \($0.lastPathComponent) (⌫ for Workspace)…" }
                                ?? "Search files in \(session.headerTitle) (⌫ for Mac)…"),
                        text: $query
                    )
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            let shouldOpenInNewTab = session.panes.count > 1
                                ? NSEvent.modifierFlags.contains(.command)
                                : true
                            openSelected(inSplit: false, inNewTab: shouldOpenInNewTab)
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

                if isMacWideSearch && !macRunner.blockedFolders.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("Access needed for \(macRunner.blockedFolders.map(\.lastPathComponent).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Grant Access…") {
                            if let first = macRunner.blockedFolders.first {
                                _ = LocationPermissionPrompter.shared.promptWithOpenPanel(for: first, isDirectory: true)
                                macRunner.search(query: query, kinds: searchKinds)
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
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text(emptyResultsMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        if searchKinds.isEmpty {
                            SettingsLink {
                                Label("Open Search Settings…", systemImage: "gearshape")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .padding(.horizontal, 20)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                    resultRow(item, isSelected: index == selectedIndex)
                                        .id(item.id)
                                        .onTapGesture {
                                            selectedIndex = index
                                            let shouldOpenInNewTab = session.panes.count > 1
                                                ? NSEvent.modifierFlags.contains(.command)
                                                : true
                                            openSelected(inSplit: false, inNewTab: shouldOpenInNewTab)
                                        }
                                        .background(
                                            MiddleClickAction {
                                                selectedIndex = index
                                                openSelected(inSplit: false, inNewTab: true)
                                            }
                                        )
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 320)
                        .onChange(of: selectedIndex) { _, newIdx in
                            let list = results
                            guard list.indices.contains(newIdx) else { return }
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(list[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }

                Divider().opacity(0.45)

                HStack(spacing: 14) {
                    if !results.isEmpty {
                        hint("↑↓", "Select")
                        hint("↩", "New Tab")
                        Button {
                            openSelected(inSplit: true)
                        } label: {
                            hint("⌘↩", "Open in Split")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                    }
                    if hasWorkspaceScope || !session.tabs.isEmpty {
                        Button {
                            handleBackspaceScopeStep()
                        } label: {
                            let label = isMacWideSearch
                                ? (hasWorkspaceScope ? "Workspace" : "Open Tabs")
                                : (session.scopedSearchFolderURL != nil ? "Workspace" : "Search Mac")
                            hint("⌫", label)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    hint("⎋", "Close")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            .frame(width: 560)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.24), radius: 28, y: 12)
            .padding(.top, 76)
        }
        .background(
            QuickOpenKeyMonitor(
                canToggleMacSearch: { query.isEmpty },
                onBackspaceOnEmpty: {
                    handleBackspaceScopeStep()
                }
            )
            .frame(width: 0, height: 0)
        )
        .onAppear {
            selectedIndex = 0
            isSearchFocused = true
            if !hasWorkspaceScope && session.scopedSearchFolderURL == nil {
                isMacWideSearch = true
                macRunner.search(query: query, kinds: searchKinds)
            }
        }
        .onDisappear {
            macRunner.stop()
            session.scopedSearchFolderURL = nil
        }
        .onChange(of: query) { _, newValue in
            selectedIndex = 0
            if isMacWideSearch {
                macRunner.search(query: newValue, kinds: searchKinds)
            }
        }
        .onChange(of: searchKinds) {
            selectedIndex = 0
            if isMacWideSearch { macRunner.search(query: query, kinds: searchKinds) }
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
        .onKeyPress(keys: [.return]) { press in
            let shouldOpenInNewTab = session.panes.count > 1
                ? press.modifiers.contains(.command)
                : true
            openSelected(inSplit: false, inNewTab: shouldOpenInNewTab)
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

    private func handleBackspaceScopeStep() {
        if !isMacWideSearch, session.scopedSearchFolderURL != nil {
            session.scopedSearchFolderURL = nil
            selectedIndex = 0
            return
        }
        toggleMacWideSearch()
    }

    private func toggleMacWideSearch() {
        isMacWideSearch.toggle()
        selectedIndex = 0
        if isMacWideSearch {
            macRunner.search(query: query, kinds: searchKinds)
        } else {
            macRunner.stop()
        }
    }
}

/// Intercepts Backspace (`keyCode 51`) when the Quick Open text field is empty, before `NSTextView` consumes it.
private struct QuickOpenKeyMonitor: NSViewRepresentable {
    var canToggleMacSearch: () -> Bool
    var onBackspaceOnEmpty: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(canToggleMacSearch: canToggleMacSearch, onBackspaceOnEmpty: onBackspaceOnEmpty)
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        context.coordinator.canToggleMacSearch = canToggleMacSearch
        context.coordinator.onBackspaceOnEmpty = onBackspaceOnEmpty
        context.coordinator.attach(to: nsView.window)
    }

    final class MonitorView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator {
        var canToggleMacSearch: () -> Bool
        var onBackspaceOnEmpty: () -> Void
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var monitor: Any?

        init(canToggleMacSearch: @escaping () -> Bool, onBackspaceOnEmpty: @escaping () -> Void) {
            self.canToggleMacSearch = canToggleMacSearch
            self.onBackspaceOnEmpty = onBackspaceOnEmpty
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        func attach(to window: NSWindow?) {
            guard let window, observedWindow !== window else { return }
            observedWindow = window
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self,
                          let win = self.observedWindow,
                          event.window === win else {
                        return event
                    }
                    let modifiers = event.modifierFlags
                        .intersection(.deviceIndependentFlagsMask)
                        .intersection([.command, .option, .control, .shift])
                    if event.keyCode == 51 && modifiers.isEmpty && self.canToggleMacSearch() {
                        self.onBackspaceOnEmpty()
                        return nil
                    }
                    return event
                }
            }
        }
    }
}

/// Searches user folders shallowly and pairs with a home-scoped Spotlight query that never crawls deep system trees.
@MainActor
@Observable
private final class MacSpotlightSearchRunner {
    var results: [WorkspaceSearchResult] = []
    var blockedFolders: [URL] = []

    @ObservationIgnored nonisolated(unsafe) private var activeQuery: NSMetadataQuery?
    @ObservationIgnored nonisolated(unsafe) private var observerTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var localResults: [WorkspaceSearchResult] = []

    deinit {
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        activeQuery?.stop()
    }

    func stop() {
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens.removeAll()
        activeQuery?.stop()
        activeQuery = nil
    }

    func search(query: String, kinds: Set<DocumentKind>) {
        stop()
        localResults = []
        results = []
        blockedFolders = []
        guard !kinds.isEmpty else { return }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let primaryRoots = [
            home.appendingPathComponent("Documents", isDirectory: true),
            home.appendingPathComponent("Desktop", isDirectory: true),
            home.appendingPathComponent("Downloads", isDirectory: true)
        ]

        let fs = FileSystemService()
        blockedFolders = primaryRoots.filter { url in
            FileManager.default.fileExists(atPath: url.path) && !fs.checkDirectoryAccess(at: url)
        }

        // Also include accessible top-level user folders (e.g. ~/Projects, ~/Study) skipping Library/hidden/build dirs.
        var searchRoots = primaryRoots
        if let topChildren = try? FileManager.default.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            for child in topChildren {
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                let name = child.lastPathComponent
                guard !FileSystemService.skippedSearchFolderNames.contains(name),
                      !searchRoots.contains(where: { $0.standardizedFileURL.path == child.standardizedFileURL.path }) else {
                    continue
                }
                searchRoots.append(child)
            }
        }

        let accessibleRoots = searchRoots.filter {
            FileManager.default.fileExists(atPath: $0.path) && fs.checkDirectoryAccess(at: $0)
        }

        localResults = fs.searchFiles(query: trimmed, in: accessibleRoots, kinds: kinds, limit: 36, maxDepth: 4)
        results = localResults

        guard !accessibleRoots.isEmpty else { return }
        let mdQuery = NSMetadataQuery()
        mdQuery.searchScopes = accessibleRoots.map(\.path)
        let enabledKinds = DocumentKind.searchableKinds.filter(kinds.contains)
        var typeFilters = enabledKinds.flatMap { kind in
            kind.filenameExtensions.map { NSPredicate(format: "kMDItemFSName ENDSWITH[cd] %@", "." + $0) }
        }
        for (kind, identifier) in [(DocumentKind.pdf, "com.adobe.pdf"), (.epub, "org.idpf.epub-container"), (.image, "public.image")] where kinds.contains(kind) {
            typeFilters.append(NSPredicate(format: "kMDItemContentTypeTree == %@", identifier))
        }
        let typePredicate = NSCompoundPredicate(orPredicateWithSubpredicates: typeFilters)
        if trimmed.isEmpty {
            mdQuery.predicate = typePredicate
        } else {
            let namePredicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", trimmed)
            mdQuery.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [typePredicate, namePredicate])
        }
        mdQuery.sortDescriptors = [NSSortDescriptor(key: kMDItemContentModificationDate as String, ascending: false)]
        let queryID = ObjectIdentifier(mdQuery)

        let finishToken = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: mdQuery,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applySpotlightResults(queryID: queryID, home: home, query: trimmed, kinds: kinds)
            }
        }
        let updateToken = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: mdQuery,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applySpotlightResults(queryID: queryID, home: home, query: trimmed, kinds: kinds)
            }
        }
        observerTokens = [finishToken, updateToken]
        activeQuery = mdQuery
        mdQuery.start()
    }

    private func applySpotlightResults(queryID: ObjectIdentifier, home: URL, query trimmed: String, kinds: Set<DocumentKind>) {
        guard let mdQuery = activeQuery, ObjectIdentifier(mdQuery) == queryID else { return }
        mdQuery.disableUpdates()
        defer { mdQuery.enableUpdates() }

        var spotlightMatches: [WorkspaceSearchResult] = []
        var spotlightSeen = Set<String>()
        let scanCap = min(mdQuery.resultCount, 500)

        for idx in 0..<scanCap {
            guard spotlightMatches.count < 60 else { break }
            guard let item = mdQuery.result(at: idx) as? NSMetadataItem,
                  let path = item.value(forAttribute: kMDItemPath as String) as? String else { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let kind = DocumentKind.detect(for: url)
            guard kind != .unsupported, kinds.contains(kind) else { continue }
            guard !FileSystemService.shouldSkipSearchPath(url, relativeTo: home, maxDepth: 4) else { continue }
            guard spotlightSeen.insert(url.path).inserted else { continue }

            let parent = url.deletingLastPathComponent().lastPathComponent
            spotlightMatches.append(
                WorkspaceSearchResult(
                    url: url,
                    relativePath: parent + "/" + url.lastPathComponent,
                    kind: kind
                )
            )
        }

        if trimmed.isEmpty {
            // Preserve Spotlight's most-recently-modified ordering first, then backfill from local scan.
            var combined = spotlightMatches
            var combinedSeen = spotlightSeen
            for item in localResults where combined.count < 36 {
                let path = item.url.standardizedFileURL.path
                if combinedSeen.insert(path).inserted {
                    combined.append(item)
                }
            }
            results = Array(combined.prefix(36)).sorted(by: WorkspaceSearchResult.orderedByName)
        } else {
            var merged = localResults
            var mergedSeen = Set(localResults.map { $0.url.standardizedFileURL.path })
            for item in spotlightMatches where merged.count < 60 {
                let path = item.url.standardizedFileURL.path
                if mergedSeen.insert(path).inserted {
                    merged.append(item)
                }
            }
            let lowerQ = trimmed.lowercased()
            results = Array(
                merged.sorted { lhs, rhs in
                    let lScore = relevanceScore(for: lhs, query: lowerQ)
                    let rScore = relevanceScore(for: rhs, query: lowerQ)
                    if lScore != rScore { return lScore > rScore }
                    return WorkspaceSearchResult.orderedByName(lhs, rhs)
                }
                .prefix(36)
            ).sorted(by: WorkspaceSearchResult.orderedByName)
        }
    }

    private func relevanceScore(for item: WorkspaceSearchResult, query lowerQ: String) -> Int {
        let name = item.fileName.lowercased()
        let rel = item.relativePath.lowercased()
        if name.hasPrefix(lowerQ) { return 300 - name.count }
        if name.contains(lowerQ) { return 200 - name.count }
        if rel.contains(lowerQ) { return 120 - rel.count }
        return 50 - name.count
    }
}
