import AppKit
import PDFKit
import PreviewCore

extension PDFCanvasView.Coordinator {
    func updateSearch(in pdfView: PDFView) {
        let documentID = parent.document.map(ObjectIdentifier.init)
        if lastSearchQuery != parent.searchQuery
            || lastSearchOptions != parent.searchOptions
            || lastSearchDocumentID != documentID
            || lastRecognizedPages != parent.recognizedPages {
            lastSearchQuery = parent.searchQuery
            lastSearchOptions = parent.searchOptions
            lastSearchDocumentID = documentID
            lastRecognizedPages = parent.recognizedPages
            lastSearchMatchIndex = parent.activeSearchMatchIndex
            let matches: [SearchMatch]
            if let doc = parent.document, let pattern = try? DocumentSearchPattern(parent.searchQuery, options: parent.searchOptions) {
                matches = (0..<doc.pageCount).flatMap { index -> [SearchMatch] in
                    guard let page = doc.page(at: index) else { return [] }
                    if let lines = parent.recognizedPages[index] {
                        let text = lines.map(\.text).joined(separator: "\n")
                        return pattern.ranges(in: text).compactMap { range in
                            DocumentTextRecognition.bounds(for: range, in: lines).map { .recognized(page, $0) }
                        }
                    }
                    guard let string = page.string else { return [] }
                    return pattern.ranges(in: string).compactMap { page.selection(for: $0).map(SearchMatch.native) }
                }
            } else {
                matches = []
            }
            cachedSearchMatches = matches
            pdfView.highlightedSelections = matches.compactMap {
                if case .native(let selection) = $0 { return selection }
                return nil
            }
            let onMatchCountChanged = parent.onSearchMatchCountChanged
            DispatchQueue.main.async { onMatchCountChanged?(matches.count) }
            revealMatch(in: pdfView, index: parent.activeSearchMatchIndex)
        } else if lastSearchMatchIndex != parent.activeSearchMatchIndex {
            lastSearchMatchIndex = parent.activeSearchMatchIndex
            revealMatch(in: pdfView, index: parent.activeSearchMatchIndex)
        }
    }

    private func revealMatch(in view: PDFView, index: Int) {
        guard cachedSearchMatches.indices.contains(index) else { return }
        switch cachedSearchMatches[index] {
        case .native(let match):
            view.setCurrentSelection(match, animate: true)
            view.go(to: match)
        case .recognized(let page, let bounds):
            view.go(to: bounds, on: page)
        }
        updatePageOverlays()
    }
}
