import PDFKit

/// Bookmarks are entries in the PDF's own table of contents, under one heading. They travel with the file, and every
/// other reader shows them too.
extension PDFDocumentEngine {
    private static let bookmarksLabel = "Bookmarks"

    /// The heading that holds the bookmarks: the last top-level one with this name.
    public static func bookmarksNode(in document: PDFDocument) -> PDFOutline? {
        guard let root = document.outlineRoot else { return nil }
        return (0..<root.numberOfChildren).reversed().lazy.compactMap { root.child(at: $0) }.first { $0.label == bookmarksLabel }
    }

    /// The bookmarked pages still in the document, in page order.
    public static func bookmarks(in document: PDFDocument) -> [(page: PDFPage, entry: PDFOutline)] {
        guard let node = bookmarksNode(in: document) else { return [] }
        return (0..<node.numberOfChildren)
            .compactMap { node.child(at: $0) }
            .compactMap { entry in entry.destination?.page.map { ($0, entry) } }
            .filter { $0.0.document === document && document.index(for: $0.0) != NSNotFound }
            .sorted { document.index(for: $0.0) < document.index(for: $1.0) }
    }

    public static func setBookmark(_ isOn: Bool, on page: PDFPage, in document: PDFDocument) {
        let existing = bookmarks(in: document)
        if !isOn {
            for bookmark in existing where bookmark.page === page { bookmark.entry.removeFromParent() }
            if let node = bookmarksNode(in: document), node.numberOfChildren == 0 { node.removeFromParent() }
            return
        }
        guard !existing.contains(where: { $0.page === page }) else { return }
        let index = document.index(for: page)
        let entry = PDFOutline()
        entry.label = title(for: page, number: index + 1)
        let top = page.bounds(for: .cropBox)
        entry.destination = PDFDestination(page: page, at: CGPoint(x: top.minX, y: top.maxY))
        if document.outlineRoot == nil { document.outlineRoot = PDFOutline() }
        let node = bookmarksNode(in: document) ?? {
            let node = PDFOutline()
            node.label = bookmarksLabel
            document.outlineRoot?.insertChild(node, at: document.outlineRoot?.numberOfChildren ?? 0)
            node.isOpen = true
            return node
        }()
        let place = existing.firstIndex { document.index(for: $0.page) > index }.map { existing[$0].entry.index }
        node.insertChild(entry, at: place ?? node.numberOfChildren)
    }

    /// The first words on the page say more than its number, which can also change.
    private static func title(for page: PDFPage, number: Int) -> String {
        let line = (page.string ?? "").split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.count > 2 && $0.contains(where: \.isLetter) }
        guard let line else { return "Page \(number)" }
        return line.count > 60 ? line.prefix(60).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    /// PDFKit looks up an entry's page only when it is first asked for, by the page's old place. Call this before pages
    /// move, or the contents lead to whatever stands there afterwards.
    public static func resolveOutline(of document: PDFDocument) {
        func visit(_ outline: PDFOutline) {
            _ = outline.destination?.page
            for index in 0..<outline.numberOfChildren { outline.child(at: index).map(visit) }
        }
        document.outlineRoot.map(visit)
    }

    /// Signing a page or adding a picture to it makes a new page. Entries that led to the old one follow it.
    public static func retargetOutline(of document: PDFDocument, from old: PDFPage, to new: PDFPage) {
        func visit(_ outline: PDFOutline) {
            if let destination = outline.destination, destination.page === old {
                let moved = PDFDestination(page: new, at: destination.point)
                moved.zoom = destination.zoom
                outline.destination = moved
            }
            for index in 0..<outline.numberOfChildren { outline.child(at: index).map(visit) }
        }
        document.outlineRoot.map(visit)
    }

    /// PDFKit writes an entry whose page was deleted as one that leads to the first page. Leaves those out while `write`
    /// runs, then puts them back, because Undo can bring the page back.
    public static func withoutLostOutlineEntries<Result>(in document: PDFDocument, _ write: () -> Result) -> Result {
        var restore: [() -> Void] = []
        func visit(_ outline: PDFOutline) {
            for index in (0..<outline.numberOfChildren).reversed() {
                guard let child = outline.child(at: index) else { continue }
                let hadChildren = child.numberOfChildren > 0
                visit(child)
                let destination = child.destination
                let isLost = destination?.page.map { $0.document !== document } ?? false
                guard isLost || (hadChildren && destination == nil) else { continue }
                if child.numberOfChildren == 0 {
                    child.removeFromParent()
                    restore.append { outline.insertChild(child, at: index) }
                } else if isLost {
                    child.destination = nil
                    restore.append { child.destination = destination }
                }
            }
        }
        document.outlineRoot.map(visit)
        defer { restore.reversed().forEach { $0() } }
        return write()
    }
}
