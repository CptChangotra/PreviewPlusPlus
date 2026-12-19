import AppKit
import PreviewCore
import SwiftUI

struct WorkspaceContentSearchView: View {
    @Bindable var session: WorkspaceSessionController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var kind: DocumentKind?
    @State private var results: [WorkspaceContentMatch] = []
    @State private var selected = 0
    @State private var searching = false
    @State private var invalidPattern = false
    @State private var focusRequest = 0
    @State private var copiedID: UUID?

    private struct SearchRequest: Hashable {
        let query: String
        let options: DocumentFindOptions
        let kind: DocumentKind?
        let workspace: UUID
        let group: UUID?
    }

    private var scopeName: String {
        if let group = session.activeGroup { return group.name }
        return session.workspace.rootURL == nil ? "Open Tabs" : session.workspace.name
    }

    var body: some View {
        let request = SearchRequest(query: query, options: session.findOptions, kind: kind,
                                    workspace: session.workspace.id, group: session.activeGroup?.id)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                QuickOpenSearchField(
                    text: $query, placeholder: "Search \(scopeName)…", focusRequest: focusRequest,
                    isPresented: { session.isWorkspaceContentSearchPresented },
                    onStep: { delta in
                        selected = max(0, min(results.count - 1, selected + delta))
                    },
                    onSubmit: { newTab in
                        if results.indices.contains(selected) { open(results[selected], newTab: newTab) }
                    },
                    onCancel: { dismiss() }
                )
                FindOptionsControls(options: $session.findOptions)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()
            if results.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    List(results) { match in
                        row(match)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 4))
                    }
                    .listStyle(.plain)
                    .onChange(of: selected) { _, index in
                        if results.indices.contains(index) { reader.scrollTo(results[index].id) }
                    }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Picker("File type", selection: $kind) {
                    Text("All Files").tag(nil as DocumentKind?)
                    ForEach(DocumentKind.searchableKinds, id: \.self) { kind in
                        Text(kind.searchLabel).tag(Optional(kind))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: kind) { focusRequest += 1 }
                if searching { ProgressView().controlSize(.small) }
                if !results.isEmpty {
                    Text(results.count == WorkspaceContentSearch.limit ? "First \(results.count) matches" :
                            results.count == 1 ? "1 match" : "\(results.count) matches")
                        .monospacedDigit()
                }
                Spacer()
                if results.indices.contains(selected), results[selected].canCopy {
                    let match = results[selected]
                    Button {
                        copy(match)
                    } label: {
                        Label(copiedID == match.id ? "Copied" : "Copy with Source",
                              systemImage: copiedID == match.id ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("c", modifiers: [.control, .command])
                    .help("Copy with Source (⌃⌘C)")
                    Divider().frame(height: 12)
                }
                Text("↑↓ Select    ↩ Open    ⌘↩ New Tab")
            }
            .foregroundStyle(.secondary)
            .font(.caption)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 420, idealHeight: 480)
        .task(id: request) { await search(request) }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copiedID = nil }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if invalidPattern {
            ContentUnavailableView("Invalid Regular Expression", systemImage: "exclamationmark.triangle",
                                   description: Text("Check the pattern or turn off .* for a literal search."))
        } else if query.isEmpty {
            ContentUnavailableView("Find in \(scopeName)", systemImage: "text.magnifyingglass",
                                   description: Text("Search file names and text, including scanned pages."))
        } else if searching {
            Text("Searching…").foregroundStyle(.secondary)
        } else {
            ContentUnavailableView.search(text: query)
        }
    }

    private func row(_ match: WorkspaceContentMatch) -> some View {
        let isSelected = results.indices.contains(selected) && match.id == results[selected].id
        return Button {
            open(match, newTab: NSEvent.modifierFlags.contains(.command))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: match.file.kind.systemImage).foregroundStyle(.secondary).frame(width: 16)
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
            .padding(9)
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 7))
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
        session.copyMarkdown(match.markdown(root: session.citationRoot))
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
        searching = !request.query.isEmpty
        guard searching else { return }
        do {
            try await Task.sleep(for: .milliseconds(180))
            let (root, files, buffers) = session.workspaceContentSearchScope()
            let titles = Dictionary(uniqueKeysWithValues: session.tabs.filter(\.isUntitled).map { ($0.fileURL, $0.title) })
            let batches = AsyncThrowingStream<[WorkspaceContentMatch], Error> { continuation in
                let worker = Task.detached(priority: .userInitiated) {
                    do {
                        _ = try WorkspaceContentSearch.search(
                            request.query, options: request.options, root: root, additionalFiles: files,
                            openMarkdown: buffers, kind: request.kind, untitledTitles: titles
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
