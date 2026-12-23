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
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
        .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }

    func pdfPagePill(currentPage: Int, totalPages: Int, zoomScale: Double, usesDarkPages: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                session.stepPDFPage(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage <= 0)

            Text("Page \(currentPage + 1) of \(max(1, totalPages))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Button {
                session.stepPDFPage(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .disabled(currentPage + 1 >= totalPages)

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
