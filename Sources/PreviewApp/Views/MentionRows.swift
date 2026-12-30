import AppKit
import PreviewCore
import SwiftUI

/// Places in other notes, grouped by note: backlinks in the inspector and the notes that share a tag.
struct MentionRows: View {
    let mentions: [BacklinkMention]
    let open: (BacklinkMention, _ inNewTab: Bool) -> Void

    var body: some View {
        // A hub note can have thousands of mentions. Building every row
        // made SwiftUI walk all of them on each frame of any scroll in the window.
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(BacklinkRow.rows(for: mentions)) { row in
                switch row {
                case .source(let first, let count): sourceRow(first, count: count)
                case .mention(let mention): mentionRow(mention)
                }
            }
        }
    }

    private func sourceRow(_ first: BacklinkMention, count: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "doc.text")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(first.sourceTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
            Spacer()
            Text("\(count)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
        .help(first.relativePath)
    }

    private func mentionRow(_ mention: BacklinkMention) -> some View {
        Button {
            open(mention, NSEvent.modifierFlags.contains(.command))
        } label: {
            HStack(alignment: .top, spacing: 6) {
                Text("L\(mention.lineNumber)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 26, alignment: .leading)
                Text(mention.snippet)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous)
                    .fill(AppSurfaceColors.sidebarButtonFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(mention.relativePath):\(mention.lineNumber) (⌘Click for new tab)")
    }
}

/// The notes that use a tag, shown beside the tag that was clicked.
struct TagNotesView: View {
    static let width: CGFloat = 320

    let tag: String
    let mentions: [BacklinkMention]
    /// Nil when there is a workspace to look in.
    var notice: String?
    let open: (BacklinkMention, _ inNewTab: Bool) -> Void

    private var noteCount: Int { Set(mentions.map(\.sourceURL)).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("#\(tag)")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(noteCount == 1 ? "1 note" : "\(noteCount) notes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                MentionRows(mentions: mentions, open: open)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 340)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: Self.width)
    }
}

extension WorkspaceSessionController {
    /// Every note that uses `tag`. A note outside a workspace can only be searched on its own.
    func notes(tagged tag: String, from tab: TabState) -> [BacklinkMention] {
        let text = markdownTexts[tab.id] ?? ""
        if !tab.isUntitled, isTabInsideWorkspace(tab), let index = activeLinkIndex {
            return index.mentions(ofTag: tag, live: (tab.fileURL, text))
        }
        return IndexedFileEntry.mentions(
            ofTag: tag, in: WorkspaceLinkParser.parse(markdown: text).tags,
            path: tab.fileURL.path, relativePath: tab.fileURL.lastPathComponent
        )
    }

    /// Goes to a place in another note or in the one that is open.
    func openMention(_ mention: BacklinkMention, inNewTab: Bool, from tab: TabState) {
        if mention.sourceURL == WorkspaceScopeGate.resolveCanonicalURL(tab.fileURL) || mention.sourceURL == tab.fileURL {
            jumpToMarkdownLocation(mention.rangeLocation, in: tab.id)
        } else {
            openBacklink(mention, inNewTab: inNewTab)
        }
    }

    @discardableResult
    func showNotes(tagged tag: String, from view: NSView, at rect: NSRect, in tabID: UUID) -> NSPopover? {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return nil }
        // A popover is the system's own Liquid Glass panel: it points at the tag and goes away on an outside click.
        let popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = view.effectiveAppearance
        let inWorkspace = !tab.isUntitled && isTabInsideWorkspace(tab) && activeLinkIndex != nil
        let content = TagNotesView(
            tag: tag,
            mentions: notes(tagged: tag, from: tab),
            notice: inWorkspace ? nil : "Open the folder as a workspace to see the other notes with this tag.",
            open: { [weak self, weak popover] mention, inNewTab in
                popover?.close()
                self?.openMention(mention, inNewTab: inNewTab, from: tab)
            }
        )
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.show(relativeTo: rect, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
        return popover
    }
}
