import AppKit
import Combine
import PDFKit
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

/// What decides the match a text shows when a search begins or changes.
struct MarkdownFindRequest: Equatable {
    var isActive: Bool
    var query: String
    var options: DocumentFindOptions
}

extension WorkspaceWindowView {
    func showMarkdownFindMatch(_ matches: [NSRange], in tabID: UUID) {
        guard !matches.isEmpty else { return }
        let index = min(session.findMatchIndex, matches.count - 1)
        session.markdownController(for: tabID).revealTextMatch(matches[index])
    }

    var documentFindBar: some View {
        let showsReplace = session.isReplacePresented && session.canReplaceInActiveDocument
        // A capsule's round ends would cut into two rows.
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            findRow
            if showsReplace { replaceRow }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: shape)
        .overlay(shape.strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }

    private var replaceRow: some View {
        HStack(spacing: 8) {
            TextField("Replace with…", text: $session.replacementText)
                .focused($isReplaceFieldFocused)
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(width: 180)
                .onSubmit {
                    session.replaceMatches(all: false)
                    isReplaceFieldFocused = true
                }
                .padding(.leading, 20)
            Button("Replace") { session.replaceMatches(all: false) }
                .help("Replace this match and go to the next (↩)")
            Button("Replace All") { session.replaceMatches(all: true) }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .disabled(session.findMatchCount == 0)
    }

    private var findRow: some View {
        HStack(spacing: 8) {
            if session.canReplaceInActiveDocument {
                Button {
                    session.isReplacePresented.toggle()
                } label: {
                    Image(systemName: session.isReplacePresented ? "chevron.down" : "chevron.right")
                        .font(.caption)
                        .frame(width: 12)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(session.isReplacePresented ? "Hide Replace" : "Show Replace")
                .help(session.isReplacePresented ? "Hide Replace" : "Replace… (⌥⌘F)")
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            TextField("Find in Document…", text: $session.findQuery)
                .focused($isFindFieldFocused)
                .onChange(of: session.findFocusRequest, initial: true) { _, _ in
                    isFindFieldFocused = true
                }
                .textFieldStyle(.plain)
                .font(.callout)
                .frame(width: 180)
                .onSubmit {
                    session.submitFind()
                }
            FindOptionsControls(options: $session.findOptions)
            if session.findExpressionInvalid {
                Image(systemName: "exclamationmark.triangle").help("Invalid regular expression")
            } else if !session.findQuery.isEmpty {
                if session.findMatchCount == 0, let tab = session.activeTab,
                   let scan = session.searchScan(for: tab, focused: true),
                   session.pdfSearchResult?.request != scan {
                    Text("Scanning…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Checking scanned pages for text")
                } else if session.findMatchCount == 0, let tab = session.activeTab,
                          let scan = session.epubFindScan(for: tab, focused: true),
                          session.epubFindResult?.scan != scan {
                    Text("Searching…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(
                        session.findMatchCount == 0
                            ? "0 matches"
                            : "\(session.findMatchIndex + 1) / \(session.findMatchCount)"
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            Button {
                session.findPrevious()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(session.findMatchCount == 0)

            Button {
                session.findNext()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(session.findMatchCount == 0)

            Button {
                session.closeFind()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    func pdfPagePill(paneID: UUID, tabID: UUID, currentPage: Int, totalPages: Int, zoomScale: Double, usesDarkPages: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                session.stepPDFPage(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage <= 0)

            PDFPageNumberField(
                currentPage: currentPage, totalPages: totalPages, request: session.goToPageRequest,
                takesRequests: session.uiState.focusedPaneID == paneID,
                onEnd: { session.focusDocument() }
            ) { name in
                session.focusPane(paneID)
                return session.goToPDFPage(named: name)
            }

            Button {
                session.stepPDFPage(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage + 1 >= totalPages)

            if session.pdfDocuments[tabID]?.canBeAnnotated == true {
                let isBookmarked = session.isPDFPageBookmarked(currentPage, in: tabID)
                Button {
                    session.focusPane(paneID)
                    session.toggleBookmarkOnCurrentPDFPage()
                } label: {
                    Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isBookmarked ? "Remove Bookmark" : "Add Bookmark")
                .help(isBookmarked ? "Remove Bookmark (⌃⇧⌘B)" : "Bookmark This Page (⌃⇧⌘B)")
            }

            Text("• \(Int((zoomScale * 100).rounded()))%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)

            if session.pdfInteractionMode != .browse {
                Circle()
                    .fill(Color(nsColor: session.annotationIndicatorColor(usesDarkPages: usesDarkPages)))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.45), lineWidth: 0.75))
                Text("• \(session.pdfInteractionMode.displayLabel)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(session.headerColor.swiftUIColor.readableLabel)
                Text("• Esc exit • ⌥↑/↓ color")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11)
        .modifier(ToolbarGlassPill())
    }
}

/// "Page 3 of 20". A click, or Go to Page in the menu, turns the number into a field to type another in.
struct PDFPageNumberField: View {
    let currentPage: Int
    let totalPages: Int
    let request: Int
    /// Only the pane in use answers the menu.
    let takesRequests: Bool
    let onEnd: () -> Void
    /// Returns whether there is such a page.
    let onGo: (String) -> Bool
    @State private var typed: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text("Page")
            if typed != nil {
                TextField("", text: Binding(get: { typed ?? "" }, set: { typed = $0 }))
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .frame(width: 34)
                    .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    .focused($isFocused)
                    .onSubmit { if onGo(typed ?? "") { end() } }
                    .onExitCommand(perform: end)
                    .onChange(of: isFocused) { _, focused in if !focused { typed = nil } }
                    .accessibilityLabel("Page number")
            } else {
                Text("\(currentPage + 1)")
            }
            Text("of \(max(1, totalPages))")
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
        .onTapGesture(perform: edit)
        .help("Go to Page… (⌃G)")
        .accessibilityAddTraits(.isButton)
        .onChange(of: request) { _, _ in if takesRequests { edit() } }
    }

    private func end() {
        typed = nil
        onEnd()
    }

    private func edit() {
        guard typed == nil else { return }
        typed = ""
        // The field takes the keyboard once it is on screen.
        Task { isFocused = true }
    }
}
