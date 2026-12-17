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

extension WorkspaceWindowView {
    var emptyWelcomeCanvas: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(session.workspace.color.swiftUIColor)

            VStack(spacing: 5) {
                Text("Preview++")
                    .font(.title2.weight(.semibold))
                Text("Independent PDF reading, editing, and Markdown notes. Workspaces are optional.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Open File…", systemImage: "doc") {
                    session.openFilePanel()
                }
                .buttonStyle(.borderedProminent)

                Button("New (.md / .pdf)", systemImage: "square.and.pencil") {
                    session.presentNewDocumentPopup()
                }
                .buttonStyle(.bordered)

                Button("Open Workspace…", systemImage: "folder") {
                    session.openFolderPanel()
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                shortcutHint("⌘N", label: "New Window") {
                    let id = coordinator.createEmptyWindowID()
                    coordinator.presentWindow(for: id)
                }
                shortcutHint("⌘O", label: "Open File") {
                    session.openFilePanel()
                }
                shortcutHint("⌘⇧O", label: "Open Workspace") {
                    session.openFolderPanel()
                }
                shortcutHint("⌘B", label: "Sidebar") {
                    session.toggleLeftSidebar()
                }
                shortcutHint("⌘⌥B", label: "Tools") {
                    session.toggleRightInspector()
                }
            }
            .padding(.top, 2)

            shortcutHint("⌘K", label: "Keyboard Shortcuts") {
                coordinator.toggleShortcutGuide(in: session)
            }

            if session.isIndependentWelcomeContext {
                HStack(alignment: .top, spacing: 16) {
                    welcomeRecentFilesCard
                    welcomeBooksCard
                }
                .frame(maxWidth: 740)
                .padding(.horizontal, 24)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .onAppear {
            if session.isIndependentWelcomeContext {
                coordinator.refreshRecentWelcomeLists()
            }
        }
    }

    private var welcomeRecentFilesCard: some View {
        welcomeTableCard(
            title: "Recent files",
            systemImage: "clock",
            count: coordinator.recentIndependentFiles.count,
            emptyText: "Independent files you open will appear here."
        ) {
            ForEach(coordinator.recentIndependentFiles) { item in
                HStack(spacing: 4) {
                    Button {
                        session.openFile(
                            URL(fileURLWithPath: item.filePath),
                            inNewTab: false,
                            allowOutsideWorkspacePrompt: false
                        )
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: welcomeIcon(for: item.kind))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(URL(fileURLWithPath: item.filePath).deletingLastPathComponent().lastPathComponent)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Text(welcomeRelativeDate(item.lastOpenedAt))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        coordinator.removeRecentIndependentFile(item)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove from Recent Files")
                    .accessibilityLabel("Remove \(item.title) from Recent Files")
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(AppSurfaceColors.sidebarButtonFill.opacity(0.65))
                )
                .contextMenu {
                    Button("Open in New Window") {
                        coordinator.openInNewIndependentWindow(URL(fileURLWithPath: item.filePath), from: session)
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.filePath)])
                    }
                    Divider()
                    Button("Remove from Recent Files") {
                        coordinator.removeRecentIndependentFile(item)
                    }
                }
            }
        }
    }

    private var welcomeBooksCard: some View {
        welcomeTableCard(
            title: "Books",
            systemImage: "books.vertical",
            count: coordinator.recentEPUBBooks.count,
            emptyText: "EPUB books you open will appear here so you can continue where you left off."
        ) {
            ForEach(coordinator.recentEPUBBooks) { book in
                HStack(spacing: 4) {
                    Button {
                        session.openFile(
                            URL(fileURLWithPath: book.filePath),
                            inNewTab: false,
                            allowOutsideWorkspacePrompt: false
                        )
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "book.closed.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(book.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(welcomeBookSubtitle(book))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Text(welcomeRelativeDate(book.lastOpenedAt))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        coordinator.removeRecentEPUBBook(book)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove from Books")
                    .accessibilityLabel("Remove \(book.title) from Books")
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(AppSurfaceColors.sidebarButtonFill.opacity(0.65))
                )
                .contextMenu {
                    Button("Open Book") {
                        session.openFile(
                            URL(fileURLWithPath: book.filePath),
                            inNewTab: false,
                            allowOutsideWorkspacePrompt: false
                        )
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: book.filePath)])
                    }
                    Divider()
                    Button("Remove from Books") {
                        coordinator.removeRecentEPUBBook(book)
                    }
                }
            }
        }
    }

    private func welcomeTableCard<Rows: View>(
        title: String,
        systemImage: String,
        count: Int,
        emptyText: String,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 4)

            if count == 0 {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        rows()
                    }
                }
                .frame(height: 190)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(AppSurfaceColors.islandBorderStroke.opacity(0.75), lineWidth: 1)
        )
    }

    private func welcomeIcon(for kind: DocumentKind) -> String {
        switch kind {
        case .pdf: "doc.richtext"
        case .markdown: "doc.text"
        case .epub: "book.closed"
        case .image: "photo"
        case .graph, .unsupported: "doc"
        }
    }

    private func welcomeBookSubtitle(_ book: RecentEPUBBook) -> String {
        let ch = "Ch. \(book.chapterIndex + 1)"
        if let ratio = book.scrollRatio, ratio > 0.005 {
            let pct = Int((min(max(ratio, 0), 1) * 100).rounded())
            return "\(ch) • \(pct)%"
        }
        return ch
    }

    private func welcomeRelativeDate(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 60 { return "Just now" }
        let mins = Int(elapsed / 60)
        if mins < 60 { return "\(mins)m ago" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        return "\(days)d ago"
    }

    var workspaceCountdownOverlay: some View {
        let choosingFileWorkspace = session.workspaceOpenCandidates != nil
        let booksMode = !choosingFileWorkspace && session.isWorkspaceAutoOpenBooksMode
        let defaultWS = (choosingFileWorkspace || booksMode) ? nil : coordinator.previousUsedWorkspace
        let defaultBook = booksMode ? coordinator.recentEPUBBooks.first : nil
        let defaultName = defaultWS?.name ?? "Previous Workspace"
        let accentColor = booksMode ? Color.accentColor : (defaultWS?.color.swiftUIColor ?? Color.accentColor)

        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return ZStack {
            Rectangle()
                .fill(Color.black.opacity(reduceTransparency ? 0.25 : 0.10))
                .ignoresSafeArea()
                .onTapGesture {
                    session.stayIndependentWindow()
                }

            GlassEffectContainer(spacing: 8) {
                TimelineView(.animation) { timeline in
                let duration = max(0.1, session.workspaceAutoOpenDuration)
                let startedAt = session.workspaceAutoOpenStartedAt ?? timeline.date
                let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                let remaining = max(0, duration - elapsed)
                let progress = max(0, min(1, remaining / duration))
                let displaySec = max(1, Int(ceil(remaining)))
                let headerTitle: String = if booksMode {
                    if let defaultBook {
                        "Opening “\(defaultBook.title)” in \(displaySec)s"
                    } else {
                        "Books — Staying Independent in \(displaySec)s"
                    }
                } else if choosingFileWorkspace {
                    "Open in a Workspace"
                } else {
                    "Opening “\(defaultName)” in \(displaySec)s"
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.12), lineWidth: 3)
                            Circle()
                                .trim(from: 0, to: progress)
                                .stroke(accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(displaySec)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(headerTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                            if choosingFileWorkspace {
                                Text("Opening independently in \(displaySec)s unless you pick a workspace")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer(minLength: 8)

                        Button("Stay Independent") {
                            session.stayIndependentWindow()
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if !choosingFileWorkspace {
                        countdownShortcutHintsRow(booksMode: booksMode)
                    }

                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(accentColor)
                                .frame(width: max(0, barGeo.size.width * progress))
                        }
                    }
                    .frame(height: 3.5)

                    countdownSelectionList(defaultID: defaultWS?.id, booksMode: booksMode)
                }
                .padding(18)
                .frame(maxWidth: 460)
                .overlay {
                    cardShape
                        .strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .clipShape(cardShape)
                .modifier(InteractiveGlassCardModifier(reduceTransparency: reduceTransparency, shape: cardShape))
                .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
            }
            }
        }
    }

    @ViewBuilder
    private func countdownSelectionList(defaultID: UUID?, booksMode: Bool) -> some View {
        if booksMode {
            let books = Array(coordinator.recentEPUBBooks.prefix(9))
            let listHeight = min(385, CGFloat(max(1, books.count) * 44))

            ScrollView {
                VStack(spacing: 5) {
                    if books.isEmpty {
                        Text("No recent books yet — press B for workspaces or Esc.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                    } else {
                        ForEach(Array(books.enumerated()), id: \.element.id) { index, book in
                            countdownBookRow(book, number: index + 1, isDefault: index == 0)
                        }
                    }
                }
            }
            .frame(height: listHeight)
        } else {
            let ordered = session.workspaceOpenCandidates ?? coordinator.workspaces
            let independentGroups = session.workspaceOpenCandidates == nil ? Array(coordinator.independentGroups.prefix(4)) : []
            let listHeight = min(
                385,
                CGFloat(max(1, ordered.count) * 39 + independentGroups.count * 36 + (independentGroups.isEmpty ? 0 : 23))
            )

            ScrollView {
                VStack(spacing: 5) {
                    ForEach(ordered) { ws in
                        countdownWorkspaceRow(ws, isDefault: ws.id == defaultID)
                    }

                    if !independentGroups.isEmpty {
                        HStack {
                            Text("INDEPENDENT GROUPS")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .padding(.top, 6)
                        .padding(.horizontal, 2)

                        ForEach(independentGroups) { group in
                            countdownGroupRow(group)
                        }
                    }
                }
            }
            .frame(height: listHeight)
        }
    }

    private func countdownBookRow(_ book: RecentEPUBBook, number: Int, isDefault: Bool) -> some View {
        Button {
            session.chooseStartupBook(book)
        } label: {
            HStack(spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 16)
                Text(book.title)
                    .font(.system(size: 12.5, weight: isDefault ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(welcomeBookSubtitle(book))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                if isDefault {
                    Text("Last read")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isDefault ? Color.primary.opacity(0.08) : Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countdownWorkspaceRow(_ ws: Workspace, isDefault: Bool) -> some View {
        Button {
            session.chooseStartupWorkspace(ws)
        } label: {
            HStack(spacing: 8) {
                if let number = ws.number {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                Circle()
                    .fill(ws.color.swiftUIColor)
                    .frame(width: 8, height: 8)
                Text(ws.name)
                    .font(.system(size: 12.5, weight: isDefault ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let folderName = ws.rootURL?.lastPathComponent {
                    Text(folderName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if isDefault {
                    Text("Last used")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .modifier(CountdownWorkspaceTileBackground(isDefault: isDefault))
        }
        .buttonStyle(.plain)
    }

    private func countdownGroupRow(_ group: WorkspaceGroup) -> some View {
        Button {
            session.chooseStartupGroup(group)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "t.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(group.color.swiftUIColor)
                    .frame(width: 16)
                Text(group.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("\(group.filePaths.count) \(group.filePaths.count == 1 ? "file" : "files")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countdownShortcutHintsRow(booksMode: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                KeycapTokenChip(token: "1–9", isActive: false)
                Text("or")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                KeycapTokenChip(token: "cursor", isActive: false)
                Text(booksMode ? "for book" : "for workspace")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                session.toggleStartupBooksMode()
            } label: {
                HStack(spacing: 4) {
                    KeycapTokenChip(token: "B", isActive: booksMode)
                    Text(booksMode ? "for workspaces" : "for books")
                        .font(.caption)
                        .foregroundStyle(booksMode ? .primary : .secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                session.stayIndependentWindow()
            } label: {
                HStack(spacing: 4) {
                    KeycapTokenChip(token: "Esc", isActive: false)
                    Text("for independent")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func shortcutHint(_ keys: String, label: String, action: @escaping () -> Void) -> some View {
        WelcomeShortcutButton(keys: keys, label: label, action: action)
    }
}

struct CountdownWorkspaceTileBackground: ViewModifier {
    let isDefault: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        content
            .background {
                shape
                    .fill(Color.primary.opacity(isDefault ? 0.08 : 0.035))
                    .overlay {
                        shape.fill(Self.hoverFill(isHovered: isHovered))
                    }
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
    }

    static func hoverFill(isHovered: Bool) -> Color {
        isHovered ? AppSurfaceColors.sidebarButtonFill : .clear
    }
}

private struct InteractiveGlassCardModifier<CardShape: Shape>: ViewModifier {
    let reduceTransparency: Bool
    let shape: CardShape

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: AppSurfaceColors.sidePanelBackground), in: shape)
        } else {
            content.glassEffect(.regular.interactive(), in: shape)
        }
    }
}
