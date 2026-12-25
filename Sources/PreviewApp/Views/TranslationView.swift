import AppKit
import PreviewCore
import SwiftUI
import Translation

/// The label, language, and actions floating above a translation.
struct TranslationBar: View {
    @Environment(AppCoordinator.self) private var coordinator
    let session: WorkspaceSessionController
    let tab: TabState
    let translation: PDFTranslation

    @State private var languages: [Locale.Language] = []

    var body: some View {
        HStack(spacing: 10) {
            Label("Machine translation", systemImage: "translate")
                .help("Translated on this Mac by Apple. It can contain mistakes or leave things out, so check the PDF.")

            Picker("Translate into", selection: Binding(
                get: { languages.first { PDFTranslation.isSame($0, translation.target) } },
                set: { if let language = $0 { coordinator.setTranslationTarget(language) } }
            )) {
                ForEach(languages, id: \.self) { language in
                    Text(PDFTranslation.name(of: language)).tag(Optional(language))
                }
            }
            .labelsHidden()
            .fixedSize()

            if let done = translation.saveProgress {
                ProgressView(value: Double(done), total: Double(max(1, translation.pageCount))).frame(width: 60)
                Text("\(done) of \(translation.pageCount)").monospacedDigit()
                Button("Cancel") { translation.cancelSave() }
            } else {
                if session.isBesidePDF(tab) {
                    Toggle("Scroll Together", systemImage: "link", isOn: Binding(
                        get: { translation.isLinked }, set: { translation.isLinked = $0 }
                    ))
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help("Scroll the PDF and its translation together")
                }
                Button("Save…") { session.saveTranslation(tab.id) }
                    .disabled(translation.problem != nil || translation.pageCount == 0)
                    .help("Translate every page and save it as a Markdown file")
            }
        }
        .task { languages = await availableLanguages() }
    }

    /// One entry for each language the reader could mean. Apple lists several kinds of English, for example.
    private func availableLanguages() async -> [Locale.Language] {
        var found: [Locale.Language] = [translation.target]
        for language in await coordinator.aiGatekeeper.translator.languages().map(PDFTranslation.withoutRegion)
        where !found.contains(where: { PDFTranslation.isSame($0, language) }) {
            found.append(language)
        }
        return found.sorted { PDFTranslation.name(of: $0).localizedCompare(PDFTranslation.name(of: $1)) == .orderedAscending }
    }
}

struct TranslationView: View {
    let session: WorkspaceSessionController
    let tab: TabState
    let translation: PDFTranslation

    @Environment(\.documentTopInset) private var topInset
    @Environment(\.colorScheme) private var colorScheme
    @State private var download: TranslationSession.Configuration?
    /// Finds this list's scroll view, to tell the reader's scrolling from the PDF's.
    @State private var anchor = NSView()
    @State private var places = RowPlaces()
    @State private var sheetWidth: CGFloat = 0

    var body: some View {
        Group {
            if let problem = translation.problem {
                explanation(of: problem)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .onChange(of: session.translationSource(for: tab), initial: true) { session.refreshTranslation(tab.id) }
        // A page reached before its paragraphs were known shows its heading. Line it up again once they are.
        .onChange(of: translation.pages.count) {
            if translation.leader == .pdf { session.translationShouldFollowPDF(tab.id) }
        }
        // macOS asks before it downloads a language, and shows the progress itself.
        .translationTask(download) { provided in
            nonisolated(unsafe) let translationSession = provided
            try? await translationSession.prepareTranslation()
            translation.retry()
        }
        // Sent only for a person's scrolling, never for a jump, so the side that follows can't lead.
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { note in
            guard let scrolled = note.object as? NSScrollView else { return }
            if scrolled === anchor.enclosingScrollView {
                translation.leader = .translation
            } else if scrolled === session.visiblePDFView(for: tab)?.documentView?.enclosingScrollView {
                session.translationShouldFollowPDF(tab.id)
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach((0..<translation.pageCount).map { PDFTranslation.Row(page: $0) }, id: \.self) { sheet($0) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sheetWidth = $0 }
                .frame(maxWidth: 736)
                .padding(.horizontal, 12)
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity)
                .background(ScrollAnchor(view: anchor))
            }
            .contentMargins(.top, topInset + 12, for: .automatic)
            .onChange(of: translation.scrollTarget, initial: true) { _, target in
                guard let target else { return }
                translation.scrollTarget = nil
                guard target.paragraph != nil, !translation.visiblePages.contains(target.page) else {
                    return proxy.scrollTo(target, anchor: .top)
                }
                // A page off screen has no paragraphs to scroll to until it is drawn.
                proxy.scrollTo(PDFTranslation.Row(page: target.page), anchor: .top)
                Task { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }

    /// A page at least as tall as the PDF's own, so both sides break in the same places. Longer text makes it taller.
    private func sheet(_ heading: PDFTranslation.Row) -> some View {
        let rows = translation.rows(onPage: heading.page)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(rows, id: \.self) { row in
                rowView(row)
                    .padding(.top, row == rows.first ? 28 : 0)
                    .padding(.bottom, row == rows.last ? 36 : 0)
                    // The last row takes the empty rest of the page, so scrolling through it stays on this page.
                    .frame(maxWidth: .infinity, maxHeight: row == rows.last ? .infinity : nil, alignment: .topLeading)
                    .onGeometryChange(for: ClosedRange<CGFloat>.self) { geometry in
                        let frame = geometry.frame(in: .scrollView)
                        return frame.minY...max(frame.minY, frame.maxY)
                    } action: { range in
                        places.set(range, for: row) { reportPlace() }
                    }
                    .onDisappear { places.remove(row) }
            }
        }
        .padding(.horizontal, 32)
        .frame(minHeight: sheetWidth * translation.heightToWidth(ofPage: heading.page), alignment: .top)
        .background {
            // A shadow alone doesn't show on a dark background, so the page is lighter there.
            Rectangle().fill(Color(nsColor: .textBackgroundColor))
                .overlay(Color.white.opacity(colorScheme == .dark ? 0.07 : 0))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        }
    }

    private func reportPlace() {
        guard let shown = places.shown(height: anchor.enclosingScrollView?.bounds.height ?? .infinity) else { return }
        session.translationDidShow(top: shown.top, pages: shown.pages, in: tab.id)
    }

    @ViewBuilder
    private func rowView(_ row: PDFTranslation.Row) -> some View {
        let page = translation.pages[row.page]
        if let index = row.paragraph {
            if let page, page.paragraphs.indices.contains(index) {
                paragraphView(page.paragraphs[index])
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Page \(row.page + 1)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                status(of: page)
            }
        }
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: PDFTranslation.Paragraph) -> some View {
        switch paragraph.style {
        case .body:
            Text(paragraph.text)
        case .heading(let level):
            Text(paragraph.text)
                .font(.system(size: level == 1 ? 22 : 17, weight: .semibold))
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
        case .listItem(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker).monospacedDigit().frame(minWidth: 18, alignment: .trailing)
                Text(paragraph.text)
            }
        }
    }

    @ViewBuilder
    private func status(of page: PDFTranslation.Page?) -> some View {
        switch page?.status {
        case nil:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Translating…")
            }
            .foregroundStyle(.secondary)
        case .translated:
            EmptyView()
        case .original(let reason):
            Text(reason).font(.callout).foregroundStyle(.secondary)
        case .needsDownload(let language):
            let pair = "\(PDFTranslation.name(of: language)) to \(PDFTranslation.name(of: translation.target))"
            Text("macOS needs to download \(pair) before it can translate this page.").font(.callout)
            Button("Download…") {
                // The same pair again asks again, after an earlier "no".
                if download?.source == language, download?.target == translation.target {
                    download?.invalidate()
                } else {
                    download = .init(source: language, target: translation.target)
                }
            }
        case .failed(let reason):
            Text("This page could not be translated. \(reason)").font(.callout)
            Button("Try Again") { translation.retry() }
        }
    }

    private func explanation(of problem: PDFTranslation.Problem) -> some View {
        let name = tab.translatedPDFPath.map { ($0 as NSString).lastPathComponent } ?? "This PDF"
        let text: (title: String, detail: String) = switch problem {
        case .aiIsOff: ("AI features are off", "Turn them on in Settings to translate this PDF.")
        case .missing: ("PDF not found", "\(name) was moved or deleted, so there is nothing to translate.")
        case .unreadable: ("PDF can't be read", "\(name) may be damaged.")
        case .locked: ("PDF is locked", "Open \(name) and enter its password. The translation starts once it is unlocked.")
        case .copyingNotAllowed: ("Copying is not allowed", "The author of \(name) does not allow copying its text, so it can't be translated.")
        }
        return ContentUnavailableView(text.title, systemImage: "translate", description: Text(verbatim: text.detail))
    }
}

/// Where the rows on screen are. Kept outside the view's state, since it changes with every scroll.
@MainActor
private final class RowPlaces {
    private var ranges: [PDFTranslation.Row: ClosedRange<CGFloat>] = [:]
    private var isReporting = false

    /// Rows move together, so one report follows them all.
    func set(_ range: ClosedRange<CGFloat>, for row: PDFTranslation.Row, report: @escaping @MainActor () -> Void) {
        ranges[row] = range
        guard !isReporting else { return }
        isReporting = true
        Task {
            isReporting = false
            report()
        }
    }

    func remove(_ row: PDFTranslation.Row) { ranges[row] = nil }

    /// Zero is the line below the floating controls.
    func shown(height: CGFloat) -> (top: PDFTranslation.Row, pages: Set<Int>)? {
        let visible = ranges.filter { $0.value.upperBound > 4 && $0.value.lowerBound < height }.keys
        return visible.min().map { ($0, Set(visible.map(\.page))) }
    }
}

private struct ScrollAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
