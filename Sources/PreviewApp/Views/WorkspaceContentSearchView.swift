import AppKit
import PreviewCore
import SwiftUI

struct WorkspaceContentSearchView: View {
    @Bindable var session: WorkspaceSessionController
    @State private var query = ""
    @State private var kind: DocumentKind?
    @State private var results: [WorkspaceContentMatch] = []
    @State private var selected = 0
    @State private var searching = false
    @State private var invalidPattern = false
    @State private var focusRequest = 0
    @State private var copiedID: UUID?
    @State private var searchesMac = false

    private struct SearchRequest: Hashable {
        let query: String
        let options: DocumentFindOptions
        let kind: DocumentKind?
        let workspace: UUID
        let group: UUID?
        let searchesMac: Bool
    }

    private var scopeName: String {
        if searchesMac { return "Mac" }
        if let group = session.activeGroup { return group.name }
        return session.workspace.rootURL == nil ? "Open Tabs" : session.workspace.name
    }

    /// Patterns can't be looked up in Spotlight, and one letter is in every file.
    private var macSearchProblem: String? {
        guard searchesMac else { return nil }
        if session.findOptions.regularExpression { return "Turn off .* to search this Mac." }
        return query.trimmingCharacters(in: .whitespaces).count < 2 ? "Type at least two letters to search this Mac." : nil
    }

    var body: some View {
        let request = SearchRequest(query: query, options: session.findOptions, kind: kind,
                                    workspace: session.workspace.id, group: session.activeGroup?.id, searchesMac: searchesMac)
        SearchPaletteOverlay(onDismiss: dismiss) {
            VStack(spacing: 0) {
                searchBar
                Divider().opacity(0.45)
                if results.isEmpty { emptyState } else { resultList }
                Divider().opacity(0.45)
                footer
            }
        }
        .task(id: request) { await search(request) }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedID = nil }
        }
        .onExitCommand(perform: dismiss)
    }

    private var searchBar: some View {
        let color = searchesMac ? Color.accentColor : session.headerColor.swiftUIColor
        return HStack(spacing: 10) {
            Button(action: toggleMacSearch) {
                Label(scopeName, systemImage: searchesMac ? "laptopcomputer" : "text.magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 130)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(color.opacity(0.20), in: Capsule())
                    .overlay(Capsule().strokeBorder(color.opacity(0.85), lineWidth: 1.25))
            }
            .buttonStyle(.plain)
            .help(searchesMac ? "Press ⌫ on empty query or click to return to workspace search" : "Press ⌫ on empty query or click to search this Mac")
            QuickOpenSearchField(
                text: $query, placeholder: searchesMac ? "Search text on this Mac…" : "Search text in files (⌫ for Mac)…", focusRequest: focusRequest,
                isPresented: { session.isWorkspaceContentSearchPresented },
                onStep: { delta in
                    guard !results.isEmpty else { return }
                    selected = (selected + delta + results.count) % results.count
                },
                onSubmit: { newTab in
                    if results.indices.contains(selected) { open(results[selected], newTab: newTab) }
                },
                onCancel: dismiss,
                onBackspaceOnEmpty: toggleMacSearch
            )
            .frame(maxWidth: .infinity)
            if searching { ProgressView().controlSize(.small) }
            FindOptionsControls(options: $session.findOptions)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var resultList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(results) { match in row(match).id(match.id) }
                }
                .padding(6)
            }
            .frame(height: SearchPaletteSurface.resultsHeight)
            .onChange(of: selected) { _, index in
                if results.indices.contains(index) { reader.scrollTo(results[index].id) }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if results.isEmpty {
                PaletteHint(keys: "↩", label: "Open")
            } else {
                PaletteHint(keys: "↑↓", label: "Select")
                PaletteHint(keys: "↩", label: "Open")
                PaletteHint(keys: "⌘↩", label: "New Tab")
            }
            if results.indices.contains(selected), results[selected].canCopy {
                let match = results[selected]
                Button { copy(match) } label: {
                    PaletteHint(keys: "⌃⌘C", label: copiedID == match.id ? "Copied" : "Copy")
                }
                .buttonStyle(.plain)
                .keyboardShortcut("c", modifiers: [.control, .command])
            }
            Button(action: toggleMacSearch) { PaletteHint(keys: "⌫", label: searchesMac ? "Workspace" : "Search Mac") }
                .buttonStyle(.plain)
            Spacer(minLength: 0)
            if !results.isEmpty {
                Text(results.count == WorkspaceContentSearch.limit ? "First \(results.count)" :
                        results.count == 1 ? "1 match" : "\(results.count) matches")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Menu {
                Picker("File type", selection: $kind) {
                    Text("All Files").tag(nil as DocumentKind?)
                    ForEach(DocumentKind.searchableKinds, id: \.self) { kind in
                        Text(kind.searchLabel).tag(Optional(kind))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 3) {
                    Text(kind?.searchLabel ?? "All Files")
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("File type")
            .onChange(of: kind) { focusRequest += 1 }
            Button(action: dismiss) { PaletteHint(keys: "⎋", label: "Close") }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func toggleMacSearch() {
        searchesMac.toggle()
        focusRequest += 1
    }

    private func dismiss() { session.isWorkspaceContentSearchPresented = false }

    private var emptyState: some View {
        let (symbol, message) = if invalidPattern {
            ("exclamationmark.triangle", "Invalid pattern. Turn off .* for a literal search.")
        } else if let macSearchProblem {
            ("laptopcomputer", macSearchProblem)
        } else if query.isEmpty {
            ("text.magnifyingglass", "Search file names and text in \(scopeName), including scanned pages.")
        } else if searching {
            ("magnifyingglass", "Searching…")
        } else {
            ("magnifyingglass", "No matches for “\(query)”")
        }
        return VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
    }

    private func row(_ match: WorkspaceContentMatch) -> some View {
        let isSelected = results.indices.contains(selected) && match.id == results[selected].id
        return Button {
            open(match, newTab: NSEvent.modifierFlags.contains(.command))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                FileTypeIconView(kind: match.file.kind, url: match.file.url, size: 13).frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        fileTitle(match).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Group {
                            switch match.location {
                            case .pdf(let page, _, _): Text("Page \(page + 1)")
                            case .epub(let chapter, _): Text("Chapter \(chapter + 1)")
                            case .markdown: Text("Line \(match.line ?? 1)")
                            case .filename: Text("File name")
                            case .image: Text("Image text")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    if match.line != nil {
                        match.highlightedSnippet.font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(isSelected ? session.headerColor.swiftUIColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Open in New Tab") { open(match, newTab: true) }
            if match.canCopy {
                Button("Copy with Source") { copy(match) }
            }
        }
        .background(MiddleClickAction { open(match, newTab: true) })
    }

    private func fileTitle(_ match: WorkspaceContentMatch) -> Text {
        let path = match.file.relativePath
        if case .filename = match.location, path.hasSuffix(match.snippet) {
            let folder = path.dropLast(match.snippet.count)
            return Text("\(folder)\(match.highlightedSnippet)")
        }
        return Text(path)
    }

    private func copy(_ match: WorkspaceContentMatch) {
        session.copyMarkdown(match.markdown(root: session.citationRoot, pods: session.pods))
        copiedID = match.id
    }

    private func open(_ match: WorkspaceContentMatch, newTab: Bool) {
        session.openWorkspaceContentMatch(match, query: query, inNewTab: newTab || session.panes.count <= 1)
        dismiss()
    }

    private func search(_ request: SearchRequest) async {
        results = []
        selected = 0
        invalidPattern = false
        searching = !request.query.isEmpty && macSearchProblem == nil
        guard searching else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            var (root, files, buffers) = session.workspaceContentSearchScope()
            var pods = session.pods, found: [WorkspaceSearchResult] = []
            if request.searchesMac {
                try await Task.sleep(for: .milliseconds(150))
                (root, files, pods) = (nil, [], [])
                found = try await MacContentSearch.files(
                    for: request.query, options: request.options,
                    kinds: request.kind.map { [$0] } ?? session.coordinator.appSettings.searchKinds
                )
            }
            let titles = Dictionary(uniqueKeysWithValues: session.tabs.filter(\.isUntitled).map { ($0.fileURL, $0.title) })
            let batches = AsyncThrowingStream<[WorkspaceContentMatch], Error> { continuation in
                let worker = Task.detached(priority: .userInitiated) { [root, files, pods, buffers, found] in
                    do {
                        _ = try WorkspaceContentSearch.search(
                            request.query, options: request.options, root: root, additionalFiles: files, foundFiles: found, pods: pods,
                            openMarkdown: buffers, kind: request.kind, untitledTitles: titles, readsScans: !request.searchesMac
                        ) { continuation.yield($0) }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in worker.cancel() }
            }
            for try await batch in batches {
                try Task.checkCancellation()
                results.append(contentsOf: batch)
            }
            try Task.checkCancellation()
            searching = false
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            invalidPattern = true
            searching = false
        }
    }
}
