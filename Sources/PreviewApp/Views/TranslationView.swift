import AppKit
import PreviewCore
import SwiftUI
import Translation

/// The label, language, and actions floating above a translation.
struct TranslationBar: View {
    @Environment(AppCoordinator.self) private var coordinator
    let session: WorkspaceSessionController
    let tab: TabState
    let translation: any OpenTranslation

    @State private var languages: [Locale.Language] = []

    var body: some View {
        HStack(spacing: 10) {
            Label("Machine translation", systemImage: "translate")
                .help("Translated on this Mac by Apple. It can contain mistakes or leave things out, so check the original.")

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

            if let (done, total) = translation.savingProgress {
                ProgressView(value: Double(done), total: Double(max(1, total))).frame(width: 60)
                Text("\(done) of \(total)").monospacedDigit()
                Button("Cancel") { translation.cancelSave() }
            } else {
                if translation.isBusy {
                    ProgressView().controlSize(.mini).accessibilityLabel("Translating")
                }
                if session.isBesideOriginal(tab) {
                    Toggle("Scroll Together", systemImage: "link", isOn: Binding(
                        get: { translation.isLinked }, set: { translation.isLinked = $0 }
                    ))
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help("Scroll the original and its translation together")
                }
                Button("Save…") { session.saveTranslation(tab.id) }
                    .disabled(!translation.canSave)
                    .help(session.originalKind(of: tab) == .pdf
                        ? "Translate every page and save it as a Markdown file"
                        : "Translate the whole document and save it as a new file")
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
    @State private var places = TranslationPlaces()
    @State private var sheetWidth: CGFloat = 0
    private nonisolated static var listSpace: NamedCoordinateSpace { .named("translation") }
    /// Tells pages from paragraphs, which are numbered too.
    private struct SheetID: Hashable { let page: Int }

    var body: some View {
        Group {
            if let problem = translation.problem {
                TranslationProblemView(problem: problem, path: tab.translatedPath)
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: AppSurfaceColors.contentIslandBackground))
        .onChange(of: session.translationSource(for: tab), initial: true) { session.refreshTranslation(tab.id) }
        .downloadsLanguages(download) { translation.retry() }
        // Sent only for a person's scrolling, never when the list follows the PDF.
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { note in
            guard let scrolled = note.object as? NSScrollView, scrolled === places.scrollView else { return }
            session.scrollTogether(tab.id, places: places, scrolled: .translation)
        }
        // Keys, links, thumbnails, and page arrows move the PDF without that notification.
        .onReceive(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification)) { note in
            guard let clip = note.object as? NSClipView,
                  clip === session.visiblePDFView(for: tab)?.documentView?.enclosingScrollView?.contentView else { return }
            session.scrollTogether(tab.id, places: places, scrolled: .pdf)
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: TranslationPlaces.gap) {
                    ForEach((0..<translation.pageCount).map(SheetID.init), id: \.self) { sheet($0.page) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    sheetWidth = width
                    places.pageHeight = { translation.pageHeight($0, width: width) }
                }
                .frame(maxWidth: 736)
                .padding(.horizontal, 12)
                .padding(.top, translation.endSpaces.top)
                .padding(.bottom, translation.endSpaces.bottom)
                .frame(maxWidth: .infinity)
                .coordinateSpace(Self.listSpace)
                .background(ScrollAnchor(view: places.anchor))
            }
            .contentMargins(.top, topInset + 12, for: .automatic)
            .onChange(of: topInset, initial: true) {
                places.topLine = topInset + 12
                translation.topLine = topInset + 12
            }
            // Keys move the list too, without counting as live scrolling.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, _ in places.reportOnce(reportPlace) }
            .onChange(of: translation.scrollTarget, initial: true) { _, target in
                guard let target else { return }
                translation.scrollTarget = nil
                proxy.scrollTo(SheetID(page: target), anchor: .top)
            }
        }
    }

    /// A page at least as tall as the PDF's own, so both sides break in the same places. Longer text makes it taller.
    private func sheet(_ index: Int) -> some View {
        let page = translation.pages[index]
        let height = translation.pageHeight(index, width: sheetWidth)
        let starts = Dictionary(uniqueKeysWithValues: translation.paragraphStarts(onPage: index).map { ($0.paragraph, $0.start) })
        return SheetLayout {
            VStack(alignment: .leading, spacing: 8) {
                Text("Page \(index + 1)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                status(of: page)
            }
            .padding(.top, 8)
            ForEach(Array((page?.paragraphs ?? []).enumerated()), id: \.offset) { number, paragraph in
                paragraphView(paragraph)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: Self.listSpace).minY } action: { top in
                        places.set(top, forParagraph: number, onPage: index)
                        places.reportOnce(reportPlace)
                    }
                    .layoutValue(key: SheetLayout.Place.self, value: .init(
                        top: starts[number].map { $0 * height },
                        // The PDF's own spacing counts where it is known, so this only keeps larger text apart.
                        space: starts[number] != nil ? 8 : paragraph.style.isHeading ? 20 : 14
                    ))
            }
        }
        .padding(EdgeInsets(top: 0, leading: 32, bottom: 36, trailing: 32))
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .background {
            // A shadow alone doesn't show on a dark background, so the page is lighter there.
            Rectangle().fill(Color(nsColor: .textBackgroundColor))
                .overlay(Color.white.opacity(colorScheme == .dark ? 0.07 : 0))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        }
        .onGeometryChange(for: ClosedRange<CGFloat>.self) { geometry in
            let frame = geometry.frame(in: Self.listSpace)
            return frame.minY...max(frame.minY, frame.maxY)
        } action: { range in
            places.set(range, forPage: index)
            places.reportOnce(reportPlace)
        }
        .onAppear {
            places.setDrawn(true, page: index)
            places.reportOnce(reportPlace)
        }
        .onDisappear { places.setDrawn(false, page: index) }
    }

    private func reportPlace() {
        guard let top = places.pageAtTop else { return }
        session.translationDidShow(top: top, pages: places.visiblePages, in: tab.id)
        session.scrollTogether(tab.id, places: places)
    }

    @ViewBuilder
    private func paragraphView(_ paragraph: PDFTranslation.Paragraph) -> some View {
        switch paragraph.style {
        case .body:
            Text(paragraph.text)
        case .heading(let level):
            Text(paragraph.text)
                .font(.system(size: level == 1 ? 22 : 17, weight: .semibold))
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
            Button("Download…") { download.ask(from: language, to: translation.target) }
        case .failed(let reason):
            Text("This page could not be translated. \(reason)").font(.callout)
            Button("Try Again") { translation.retry() }
        }
    }
}

/// Puts each paragraph as far down the page as the PDF has it, or right below the one before when that takes more room.
private struct SheetLayout: Layout {
    struct Place: LayoutValueKey {
        static let defaultValue = Place()
        /// How far down the page the paragraph should start, if that is known.
        var top: CGFloat?
        /// The least space above it.
        var space: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.init(width: proposal.width, height: nil)) }
        let end = zip(tops(subviews, sizes), sizes).map { $0 + $1.height }.max() ?? 0
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: end)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.init(width: bounds.width, height: nil)) }
        for ((subview, top), size) in zip(zip(subviews, tops(subviews, sizes)), sizes) {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + top), proposal: .init(width: bounds.width, height: size.height))
        }
    }

    private func tops(_ subviews: Subviews, _ sizes: [CGSize]) -> [CGFloat] {
        var end: CGFloat = 0
        return zip(subviews, sizes).map { subview, size in
            let place = subview[Place.self]
            let top = max(end + place.space, place.top ?? 0)
            end = top + size.height
            return top
        }
    }
}

private struct ScrollAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
