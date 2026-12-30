import PreviewCore
import PreviewMarkdown
import SwiftUI

/// The rest of a note's surroundings in the inspector: what it links to, where it is named without a link, and every tag.
struct NoteLinksView: View {
    let session: WorkspaceSessionController
    let tab: TabState

    @AppStorage("inspector.outgoingLinks") private var showsLinks = false
    @AppStorage("inspector.unlinkedMentions") private var showsMentions = false
    @AppStorage("inspector.tags") private var showsTags = false
    @State private var links: [OutgoingLink] = []
    @State private var mentions: [UnlinkedMention]?
    @State private var openTag: String?

    var body: some View {
        let revision = session.activeLinkIndex?.indexRevision ?? 0
        VStack(alignment: .leading, spacing: 14) {
            InspectorSection(title: "OUTGOING LINKS", count: links.count, isExpanded: $showsLinks) {
                if links.isEmpty { note("This note does not link to anything yet.") }
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(links) { link in linkRow(link) }
                }
            }
            // Finding these reads every note, so it waits until someone looks.
            InspectorSection(title: "UNLINKED MENTIONS", count: showsMentions ? mentions?.count : nil, isExpanded: $showsMentions) {
                if let mentions {
                    if mentions.isEmpty { note("No other note names this one without a link.") }
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(mentions) { mention in mentionRow(mention) }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            InspectorSection(title: "TAGS", count: session.namesInWorkspace?.tags.count, isExpanded: $showsTags) {
                let tags = session.namesInWorkspace?.tags ?? []
                if tags.isEmpty { note("Write #tag in a note to find it here.") }
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(tags) { tag in tagRow(tag) }
                }
            }
        }
        .task(id: Request(url: tab.fileURL, revision: revision, isShown: true)) {
            links = session.activeLinkIndex?.outgoingLinks(from: tab.fileURL) ?? []
        }
        .task(id: Request(url: tab.fileURL, revision: revision, isShown: showsMentions)) {
            guard showsMentions, let index = session.activeLinkIndex else { return }
            // Autosave changes the index again and again while someone types.
            if mentions != nil { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled else { return }
            let found = await index.unlinkedMentions(of: tab.fileURL)
            if !Task.isCancelled { mentions = found }
        }
        .onChange(of: tab.fileURL) { mentions = nil }
    }

    private struct Request: Equatable {
        let url: URL
        let revision: Int
        let isShown: Bool
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
    }

    private func linkRow(_ link: OutgoingLink) -> some View {
        Button {
            session.openMarkdownLink(MarkdownRenderedLinkClick(
                target: link.rawTarget, isWikilink: link.isWikilink, openInNewTab: NSEvent.modifierFlags.contains(.command)
            ), from: tab)
        } label: {
            row(icon: link.url == nil ? "plus.circle" : "arrow.up.right", title: link.title)
                .opacity(link.url == nil ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .help(link.url.map { session.relativePath(for: $0) } ?? "“\(link.title)” does not exist yet")
    }

    private func mentionRow(_ mention: UnlinkedMention) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                session.openBacklink(mention.mention, inNewTab: NSEvent.modifierFlags.contains(.command))
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(mention.mention.sourceTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Text(mention.mention.snippet)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(mention.mention.relativePath):\(mention.mention.lineNumber) (⌘Click for new tab)")
            Button("Link") { session.link(mention, to: tab.fileURL) }
                .controlSize(.small)
                .help("Turn “\(mention.text)” into a link to this note")
                .accessibilityLabel("Link this mention in \(mention.mention.sourceTitle)")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous).fill(AppSurfaceColors.sidebarButtonFill))
    }

    @ViewBuilder
    private func tagRow(_ tag: TagCount) -> some View {
        Button {
            openTag = openTag == tag.id ? nil : tag.id
        } label: {
            row(icon: "number", title: tag.name, count: tag.count)
        }
        .buttonStyle(.plain)
        .help("Show the notes tagged #\(tag.name)")
        if openTag == tag.id {
            MentionRows(mentions: session.notes(tagged: tag.name, from: tab)) { session.openMention($0, inNewTab: $1, from: tab) }
                .padding(.leading, 10)
        }
    }

    private func row(icon: String, title: String, count: Int? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11.5))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let count {
                Text("\(count)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: ChromeButton.cornerRadius, style: .continuous).fill(AppSurfaceColors.sidebarButtonFill))
        .contentShape(Rectangle())
    }
}

/// A part of the inspector that folds away behind its title.
struct InspectorSection<Content: View>: View {
    let title: String
    let count: Int?
    @Binding var isExpanded: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.45)

            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    Spacer()
                    if let count {
                        Text("\(count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(AppSurfaceColors.sidebarButtonFill))
                            .foregroundStyle(AppSurfaceColors.sidebarLabel)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)

            if isExpanded { content }
        }
    }
}
