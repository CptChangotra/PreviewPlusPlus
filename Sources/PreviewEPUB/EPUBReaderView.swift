import AppKit
import PreviewCore
import SwiftUI
import WebKit

/// Request sent to `EPUBReaderView` when a command or toolbar action wants to annotate the current selection
/// or jump/edit an annotation cleanly.
public struct EPUBAnnotationApplyRequest: Equatable, Sendable {
    public let id: UUID
    public let kind: EPUBAnnotationKind
    public let color: EPUBAnnotationColor

    public init(id: UUID = UUID(), kind: EPUBAnnotationKind, color: EPUBAnnotationColor) {
        self.id = id
        self.kind = kind
        self.color = color
    }
}

public struct EPUBAnnotationRevealRequest: Equatable, Sendable {
    public let id: UUID
    public let annotationID: UUID
    public let openEditor: Bool

    public init(id: UUID = UUID(), annotationID: UUID, openEditor: Bool = false) {
        self.id = id
        self.annotationID = annotationID
        self.openEditor = openEditor
    }
}

/// Sent when Back or Forward returns to a place in the book.
public struct EPUBSpotRequest: Equatable, Sendable {
    public let id: UUID
    public let spot: EPUBSpot

    public init(id: UUID = UUID(), spot: EPUBSpot) {
        self.id = id
        self.spot = spot
    }
}

/// Native WebKit-based EPUB reader: displays one full chapter with vertical scrolling,
/// Up/Down scroll navigation, Left/Right chapter switching, Aa themes, and persistent highlights/notes.
public struct EPUBReaderView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isPictureInPicture) private var isPictureInPicture

    public let document: EPUBDocument
    @Binding public var chapterIndex: Int
    private let externalZoomScale: Binding<Double>?
    private let externalAppearance: Binding<EPUBAppearanceSettings>?
    private let isFocused: Bool
    private let initialCFI: String?
    private let initialScrollY: Double?
    private let initialScrollRatio: Double?
    private let annotations: [EPUBAnnotation]
    private let activeAnnotationTool: EPUBAnnotationKind?
    private let annotationColor: EPUBAnnotationColor
    private let applySelectionRequest: EPUBAnnotationApplyRequest?
    private let revealAnnotationRequest: EPUBAnnotationRevealRequest?
    private let onDocumentClick: (() -> Void)?
    private let revealRequest: EPUBTextRevealRequest?
    private let spotRequest: EPUBSpotRequest?
    private let onTextRevealed: ((_ chapter: Int, EPUBTextRevealRequest) -> Void)?
    private let onPositionChanged: ((Int, String?, Double?, Double?) -> Void)?
    private let onJumpWithinChapter: (() -> Void)?
    private let onOutsideChapters: ((Bool) -> Void)?
    private let onResetAppearance: (() -> Void)?
    private let selectionReader: EPUBSelectionReader?
    private let onCopyWithSource: (() -> Void)?
    private let onSelectionChanged: ((Bool) -> Void)?
    private let onSelectedTextChanged: ((String) -> Void)?
    private let onCreateAnnotation: ((EPUBAnnotation) -> Void)?
    private let onUpdateAnnotation: ((EPUBAnnotation) -> Void)?
    private let onDeleteAnnotation: ((EPUBAnnotation) -> Void)?

    @State private var localZoomScale: Double = 1.0
    @State private var localAppearance: EPUBAppearanceSettings = .default
    @State private var hoverPreviewTheme: EPUBTheme?
    @State private var isAppearancePopoverPresented = false
    @State private var pendingTargetCFI: String?
    @State private var pendingTargetScrollY: Double?
    @State private var pendingTargetScrollRatio: Double?
    @State private var editingAnnotationID: UUID?
    @State private var editingNoteDraft: String = ""

    public init(
        document: EPUBDocument,
        chapterIndex: Binding<Int>,
        zoomScale: Binding<Double>? = nil,
        appearance: Binding<EPUBAppearanceSettings>? = nil,
        initialCFI: String? = nil,
        initialScrollY: Double? = nil,
        initialScrollRatio: Double? = nil,
        isFocused: Bool = true,
        annotations: [EPUBAnnotation] = [],
        activeAnnotationTool: EPUBAnnotationKind? = nil,
        annotationColor: EPUBAnnotationColor = .yellow,
        applySelectionRequest: EPUBAnnotationApplyRequest? = nil,
        revealAnnotationRequest: EPUBAnnotationRevealRequest? = nil,
        onDocumentClick: (() -> Void)? = nil,
        revealRequest: EPUBTextRevealRequest? = nil,
        spotRequest: EPUBSpotRequest? = nil,
        onTextRevealed: ((_ chapter: Int, EPUBTextRevealRequest) -> Void)? = nil,
        onPositionChanged: ((Int, String?, Double?, Double?) -> Void)? = nil,
        onJumpWithinChapter: (() -> Void)? = nil,
        onOutsideChapters: ((Bool) -> Void)? = nil,
        onResetAppearance: (() -> Void)? = nil,
        selectionReader: EPUBSelectionReader? = nil,
        onCopyWithSource: (() -> Void)? = nil,
        onSelectionChanged: ((Bool) -> Void)? = nil,
        onSelectedTextChanged: ((String) -> Void)? = nil,
        onCreateAnnotation: ((EPUBAnnotation) -> Void)? = nil,
        onUpdateAnnotation: ((EPUBAnnotation) -> Void)? = nil,
        onDeleteAnnotation: ((EPUBAnnotation) -> Void)? = nil
    ) {
        self.document = document
        self._chapterIndex = chapterIndex
        self.externalZoomScale = zoomScale
        self.externalAppearance = appearance
        self.initialCFI = initialCFI
        self.initialScrollY = initialScrollY
        self.initialScrollRatio = initialScrollRatio
        self.isFocused = isFocused
        self.annotations = annotations
        self.activeAnnotationTool = activeAnnotationTool
        self.annotationColor = annotationColor
        self.applySelectionRequest = applySelectionRequest
        self.revealAnnotationRequest = revealAnnotationRequest
        self.onDocumentClick = onDocumentClick
        self.revealRequest = revealRequest
        self.spotRequest = spotRequest
        self.onTextRevealed = onTextRevealed
        self.onPositionChanged = onPositionChanged
        self.onJumpWithinChapter = onJumpWithinChapter
        self.onOutsideChapters = onOutsideChapters
        self.onResetAppearance = onResetAppearance
        self.selectionReader = selectionReader
        self.onCopyWithSource = onCopyWithSource
        self.onSelectionChanged = onSelectionChanged
        self.onSelectedTextChanged = onSelectedTextChanged
        self.onCreateAnnotation = onCreateAnnotation
        self.onUpdateAnnotation = onUpdateAnnotation
        self.onDeleteAnnotation = onDeleteAnnotation
        self._pendingTargetCFI = State(initialValue: initialCFI)
        self._pendingTargetScrollY = State(initialValue: initialScrollY)
        self._pendingTargetScrollRatio = State(initialValue: initialScrollRatio)
    }

    private var appearanceBinding: Binding<EPUBAppearanceSettings> {
        externalAppearance ?? $localAppearance
    }

    private var effectiveAppearance: EPUBAppearanceSettings {
        var resolved = appearanceBinding.wrappedValue
        if let hoverPreviewTheme {
            resolved.selectTheme(hoverPreviewTheme)
        }
        return resolved
    }

    private var effectiveZoomScale: Double {
        let raw = externalZoomScale?.wrappedValue ?? localZoomScale
        let sane = raw > 0.05 ? raw : 1.0
        return min(max(sane, 0.5), 3.0)
    }

    private var fontScalePercent: Int {
        Int((effectiveZoomScale * 100.0).rounded())
    }

    private var safeIndex: Int {
        min(max(0, chapterIndex), max(0, document.chapters.count - 1))
    }

    private var currentChapter: EPUBChapter? {
        guard !document.chapters.isEmpty else { return nil }
        return document.chapters[safeIndex]
    }

    private var chapterAnnotations: [EPUBAnnotation] {
        annotations.filter { $0.chapterIndex == safeIndex }
    }

    private var editingAnnotation: EPUBAnnotation? {
        guard let editingAnnotationID else { return nil }
        return annotations.first { $0.id == editingAnnotationID }
    }

    public var body: some View {
        Group {
            if let chapter = currentChapter {
                ZStack(alignment: .bottomTrailing) {
                    EPUBWebView(
                        chapterURL: chapter.fileURL,
                        rootDirectoryURL: document.rootDirectoryURL,
                        fontScalePercent: fontScalePercent,
                        appearance: effectiveAppearance,
                        isSystemDark: colorScheme == .dark,
                        isHighContrast: contrast == .increased,
                        targetCFI: pendingTargetCFI,
                        targetScrollY: pendingTargetScrollY,
                        targetScrollRatio: pendingTargetScrollRatio,
                        annotations: chapterAnnotations,
                        activeTool: activeAnnotationTool,
                        highlightColor: annotationColor,
                        applySelectionRequest: applySelectionRequest,
                        revealAnnotationRequest: revealAnnotationRequest,
                        isFocused: isFocused,
                        onDocumentClick: onDocumentClick,
                        revealRequest: revealRequest,
                        spotRequest: spotRequest,
                        onTextRevealed: { [chapterIndex] in onTextRevealed?(chapterIndex, $0) },
                        onPositionReported: { cfi, scrollY, scrollRatio in
                            pendingTargetCFI = nil
                            pendingTargetScrollY = nil
                            pendingTargetScrollRatio = nil
                            onPositionChanged?(safeIndex, cfi, scrollY, scrollRatio)
                        },
                        onChapterStep: { delta in
                            moveChapter(by: delta)
                        },
                        chapterForPage: { url in
                            document.chapterIndex(at: url, current: safeIndex)
                                .map { ($0, document.chapters[$0].fileURL) }
                        },
                        onLinkedChapterOpened: { index in
                            pendingTargetCFI = nil
                            pendingTargetScrollY = nil
                            pendingTargetScrollRatio = nil
                            if index != safeIndex { chapterIndex = index } else { onJumpWithinChapter?() }
                        },
                        onJumpWithinChapter: onJumpWithinChapter,
                        onOutsideChapters: onOutsideChapters,
                        selectionReader: selectionReader,
                        onCopyWithSource: onCopyWithSource,
                        onSelectionChanged: onSelectionChanged,
                        onSelectedTextChanged: onSelectedTextChanged,
                        onCreateAnnotation: { kind, color, startCFI, endCFI, quotedText in
                            let created = EPUBAnnotation(
                                filePath: document.sourceURL.standardizedFileURL.path,
                                chapterIndex: safeIndex,
                                startCFI: startCFI,
                                endCFI: endCFI,
                                quotedText: quotedText,
                                kind: kind,
                                color: color,
                                noteText: nil
                            )
                            onCreateAnnotation?(created)
                            if kind == .note {
                                editingAnnotationID = created.id
                                editingNoteDraft = ""
                            }
                        },
                        onClickAnnotation: { clickedID in
                            if let match = annotations.first(where: { $0.id == clickedID }) {
                                editingAnnotationID = match.id
                                editingNoteDraft = match.noteText ?? ""
                            }
                        },
                        onRemoveBookmark: onDeleteAnnotation.map { delete in
                            { id in annotations.first { $0.id == id }.map(delete) }
                        }
                    )

                    if let active = editingAnnotation {
                        annotationEditorCard(active)
                            .padding(16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else {
                ContentUnavailableView("Empty EPUB", systemImage: "book.closed")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomLeading) {
            // The container makes the glass itself, not just its labels, follow the page's light or dark.
            GlassEffectContainer(spacing: 4) { readerToolbar }
                .environment(\.colorScheme, palette.colorScheme)
                .padding(14)
        }
        .background(palette.background)
        .onChange(of: revealAnnotationRequest?.id) { _, _ in
            if let req = revealAnnotationRequest, req.openEditor,
               let match = annotations.first(where: { $0.id == req.annotationID }) {
                editingAnnotationID = match.id
                editingNoteDraft = match.noteText ?? ""
            }
        }
        .onChange(of: chapterIndex) { _, _ in
            editingAnnotationID = nil
        }
    }

    private func annotationEditorCard(_ ann: EPUBAnnotation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: ann.kind.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                Text(ann.kind.displayName)
                    .font(.caption.weight(.semibold))
                Spacer()
                if !ann.kind.usesFixedInkColor {
                    HStack(spacing: 5) {
                        ForEach(EPUBAnnotationColor.allCases) { color in
                            Button {
                                var updated = ann
                                updated.color = color
                                updated.updatedAt = Date()
                                onUpdateAnnotation?(updated)
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: color.solidNSColor))
                                    .frame(width: 12, height: 12)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(ann.color == color ? 0.9 : 0), lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(color.displayName)
                        }
                    }
                }
                Button {
                    onDeleteAnnotation?(ann)
                    editingAnnotationID = nil
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Delete")
            }

            if !ann.quotedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("“\(ann.quotedText)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            TextField("Add a note…", text: $editingNoteDraft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
                .onSubmit {
                    commitNoteDraft(for: ann)
                }

            HStack {
                Spacer()
                Button("Close") {
                    commitNoteDraft(for: ann)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 300)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
    }

    private func commitNoteDraft(for ann: EPUBAnnotation) {
        let trimmed = editingNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedDraft: String? = trimmed.isEmpty ? nil : trimmed
        if normalizedDraft != ann.noteText {
            var updated = ann
            updated.noteText = normalizedDraft
            updated.updatedAt = Date()
            onUpdateAnnotation?(updated)
        }
        editingAnnotationID = nil
    }

    private var palette: EPUBThemePalette {
        effectiveAppearance.theme.palette(isSystemDark: colorScheme == .dark)
    }

    private var readerToolbar: some View {
        HStack(spacing: 8) {
            if !document.chapters.isEmpty {
                HStack(spacing: 2) {
                    toolbarButton("chevron.left", help: "Previous Chapter (←)") { moveChapter(by: -1) }
                        .disabled(safeIndex == 0)

                    Menu {
                        Picker("Chapter", selection: Binding(
                            get: { safeIndex },
                            set: { moveChapter(by: $0 - safeIndex) }
                        )) {
                            ForEach(Array(document.chapters.enumerated()), id: \.element.id) { idx, ch in
                                Text("\(idx + 1). \(ch.title)").tag(idx)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Text("\(safeIndex + 1). \(currentChapter?.title ?? "")")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .frame(maxWidth: 220)
                    .fixedSize()
                    .accessibilityLabel("Chapter")
                    .help([document.title, document.author].compactMap(\.self).joined(separator: " · "))

                    toolbarButton("chevron.right", help: "Next Chapter (→)") { moveChapter(by: 1) }
                        .disabled(safeIndex + 1 >= document.chapters.count)
                }
                .padding(.horizontal, 4)
                .modifier(ToolbarGlassPill())
            }

            HStack(spacing: 2) {
                if !isPictureInPicture {
                    toolbarButton("textformat", help: "Themes & Reading Appearance") { isAppearancePopoverPresented.toggle() }
                        .popover(isPresented: $isAppearancePopoverPresented, arrowEdge: .top) {
                            EPUBAppearancePanelView(
                                settings: appearanceBinding,
                                hoverPreviewTheme: $hoverPreviewTheme,
                                isFixedLayout: document.isFixedLayout,
                                onReset: {
                                    if let onResetAppearance {
                                        onResetAppearance()
                                    } else {
                                        appearanceBinding.wrappedValue = .default
                                    }
                                }
                            )
                            // The panel follows the app, not the page.
                            .environment(\.colorScheme, colorScheme)
                        }
                }
                toolbarButton("textformat.size.smaller", help: "Smaller Text") { stepZoom(by: -0.10) }
                toolbarButton("textformat.size.larger", help: "Larger Text") { stepZoom(by: 0.10) }
            }
            .padding(.horizontal, 4)
            .modifier(ToolbarGlassPill())
        }
    }

    private func toolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .help(help)
    }

    private func stepZoom(by delta: Double) {
        let next = min(max(effectiveZoomScale + delta, 0.5), 3.0)
        if let externalZoomScale {
            externalZoomScale.wrappedValue = next
        } else {
            localZoomScale = next
        }
    }

    private func moveChapter(by step: Int) {
        let next = safeIndex + step
        if document.chapters.indices.contains(next) {
            pendingTargetCFI = nil
            pendingTargetScrollY = nil
            pendingTargetScrollRatio = nil
            chapterIndex = next
            onPositionChanged?(next, nil, 0, 0)
        }
    }
}

/// WebKit builds the right-click menu, so the reader's own command joins it just before it opens.
final class EPUBPageView: WKWebView {
    var hasSelection = false
    var onCopyWithSource: (() -> Void)?
    var onScrollerStyleChange: (() -> Void)?
    /// Unset where the place has no chapter to keep a bookmark under.
    var onToggleBookmark: (() -> Void)?
    /// The bookmark on the paragraph that was right-clicked.
    var clickedBookmarkID: UUID?

    /// Plugging in or removing a mouse changes how every scroll bar on the Mac behaves.
    @objc func scrollerStyleDidChange() { onScrollerStyleChange?() }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        if hasSelection, onCopyWithSource != nil {
            let item = NSMenuItem(title: "Copy with Source", action: #selector(copyWithSource), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 0)
        }
        if onToggleBookmark != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let title = clickedBookmarkID == nil ? "Add Bookmark" : "Remove Bookmark"
            menu.addItem(withTitle: title, action: #selector(toggleBookmark), keyEquivalent: "").target = self
        }
    }

    @objc private func toggleBookmark() { onToggleBookmark?() }

    @objc private func copyWithSource() { onCopyWithSource?() }
}

struct EPUBWebView: NSViewRepresentable {
    @Environment(\.documentTopInset) private var topInset
    let chapterURL: URL
    let rootDirectoryURL: URL
    let fontScalePercent: Int
    var appearance: EPUBAppearanceSettings = .default
    var isSystemDark = false
    var isHighContrast = false
    var targetCFI: String? = nil
    var targetScrollY: Double? = nil
    var targetScrollRatio: Double? = nil
    var annotations: [EPUBAnnotation] = []
    var activeTool: EPUBAnnotationKind? = nil
    var highlightColor: EPUBAnnotationColor = .yellow
    var applySelectionRequest: EPUBAnnotationApplyRequest? = nil
    var revealAnnotationRequest: EPUBAnnotationRevealRequest? = nil
    let isFocused: Bool
    var onDocumentClick: (() -> Void)? = nil
    var revealRequest: EPUBTextRevealRequest? = nil
    var spotRequest: EPUBSpotRequest? = nil
    var onTextRevealed: ((EPUBTextRevealRequest) -> Void)? = nil
    var onPositionReported: ((String?, Double?, Double?) -> Void)? = nil
    var onChapterStep: ((Int) -> Void)? = nil
    /// The chapter a page belongs to, or `nil` for a page outside the reading order.
    var chapterForPage: ((URL) -> (index: Int, fileURL: URL)?)? = nil
    var onLinkedChapterOpened: ((Int) -> Void)? = nil
    var onJumpWithinChapter: (() -> Void)? = nil
    var onOutsideChapters: ((Bool) -> Void)? = nil
    var selectionReader: EPUBSelectionReader? = nil
    var onCopyWithSource: (() -> Void)? = nil
    var onSelectionChanged: ((Bool) -> Void)? = nil
    var onSelectedTextChanged: ((String) -> Void)? = nil
    var onCreateAnnotation: ((EPUBAnnotationKind, EPUBAnnotationColor, String, String, String) -> Void)? = nil
    var onClickAnnotation: ((UUID) -> Void)? = nil
    var onRemoveBookmark: ((UUID) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        // A new page opens at the saved place, so a request from before it was made is already done.
        coordinator.lastSpotRequestID = spotRequest?.id
        return coordinator
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = Coordinator.makeConfiguration()
        context.coordinator.configure(config.userContentController)
        let webView = EPUBPageView(frame: .zero, configuration: config)
        context.coordinator.clickMonitor = DocumentClickMonitor(view: webView, onClick: onDocumentClick)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.onScrollerStyleChange = { [weak coordinator = context.coordinator, weak webView] in
            if let webView { coordinator?.applyTypographyCSS(to: webView) }
        }
        // A selector-based observer goes away with its view.
        NotificationCenter.default.addObserver(
            webView, selector: #selector(EPUBPageView.scrollerStyleDidChange),
            name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        selectionReader?.webView = webView
        coordinator.selectionReader = selectionReader
        coordinator.clickMonitor?.onClick = onDocumentClick
        coordinator.onTextRevealed = onTextRevealed
        coordinator.onPositionReported = onPositionReported
        (webView as? EPUBPageView)?.onCopyWithSource = onCopyWithSource
        coordinator.onChapterStep = onChapterStep
        coordinator.chapterForPage = chapterForPage
        coordinator.onLinkedChapterOpened = onLinkedChapterOpened
        coordinator.onJumpWithinChapter = onJumpWithinChapter
        coordinator.onOutsideChapters = onOutsideChapters
        coordinator.onSelectionChanged = onSelectionChanged
        coordinator.onSelectedTextChanged = onSelectedTextChanged
        coordinator.onCreateAnnotation = onCreateAnnotation
        coordinator.onClickAnnotation = onClickAnnotation
        coordinator.onRemoveBookmark = onRemoveBookmark
        coordinator.updateBookmarkCommand(in: webView)
        let becameFocused = isFocused && !coordinator.isFocused
        coordinator.isFocused = isFocused
        let revealChanged = coordinator.revealRequest != revealRequest
        coordinator.revealRequest = revealRequest
        let applyChanged = applySelectionRequest != nil && coordinator.lastApplyRequestID != applySelectionRequest?.id
        if let applySelectionRequest { coordinator.lastApplyRequestID = applySelectionRequest.id }
        let revealAnnChanged = revealAnnotationRequest != nil && coordinator.lastRevealAnnotationID != revealAnnotationRequest?.id
        if let revealAnnotationRequest { coordinator.lastRevealAnnotationID = revealAnnotationRequest.id }

        let configChanged = coordinator.fontScalePercent != fontScalePercent
            || coordinator.appearance != appearance
            || coordinator.isSystemDark != isSystemDark
            || coordinator.isHighContrast != isHighContrast
            || coordinator.annotations != annotations
            || coordinator.activeTool != activeTool
            || coordinator.highlightColor != highlightColor
            || coordinator.topInset != topInset

        let oldPalette = coordinator.appearance.theme.palette(isSystemDark: coordinator.isSystemDark)
        let changesDarkness = oldPalette.isDark != appearance.theme.palette(isSystemDark: isSystemDark).isDark
        coordinator.fontScalePercent = fontScalePercent
        coordinator.appearance = appearance
        coordinator.isSystemDark = isSystemDark
        coordinator.isHighContrast = isHighContrast
        coordinator.annotations = annotations
        coordinator.activeTool = activeTool
        coordinator.highlightColor = highlightColor
        coordinator.topInset = topInset
        if let targetCFI, !targetCFI.isEmpty {
            coordinator.targetCFI = targetCFI
        }
        if let targetScrollY {
            coordinator.targetScrollY = targetScrollY
        }
        if let targetScrollRatio {
            coordinator.targetScrollRatio = targetScrollRatio
        }
        if revealAnnChanged, let revealAnnotationRequest {
            coordinator.pendingScrollToAnnotationID = revealAnnotationRequest.annotationID
        }

        let spotChanged = spotRequest != nil && coordinator.lastSpotRequestID != spotRequest?.id
        if revealChanged, revealRequest != nil { coordinator.isReturningToSpot = false }
        if spotChanged, let spotRequest {
            coordinator.lastSpotRequestID = spotRequest.id
            coordinator.isReturningToSpot = true
            coordinator.targetCFI = spotRequest.spot.cfi
            coordinator.targetScrollY = spotRequest.spot.scrollY
            coordinator.targetScrollRatio = spotRequest.spot.scrollRatio
        }

        // A highlight, a search result, or a place to return to is in the chapter, so a linked page outside it has to give way.
        let leavesLinkedPage = coordinator.isOutsideChapters
            && (spotChanged || revealAnnChanged || (revealChanged && revealRequest != nil))
        if coordinator.lastLoadedURL != chapterURL || leavesLinkedPage {
            coordinator.lastLoadedURL = chapterURL
            coordinator.endPageWave()
            coordinator.loadChapter(chapterURL, in: rootDirectoryURL, webView: webView)
        } else if coordinator.loadTask == nil && coordinator.chapterNavigation == nil && !webView.isLoading {
            if changesDarkness, webView.window != nil, !coordinator.reducesMotion() {
                coordinator.waveTypographyCSS(to: webView, from: oldPalette)
            } else if configChanged || spotChanged {
                coordinator.applyTypographyCSS(to: webView)
            }
            if spotChanged { coordinator.finishReturningToSpot() }
            if applyChanged, let req = applySelectionRequest {
                coordinator.applySelectionAnnotation(req.kind, color: req.color, in: webView)
            }
            if let pendingAnnID = coordinator.pendingScrollToAnnotationID {
                coordinator.pendingScrollToAnnotationID = nil
                coordinator.scrollToAnnotation(id: pendingAnnID, in: webView)
            }
            if revealChanged { coordinator.revealText(in: webView) }
        }
        if becameFocused {
            DispatchQueue.main.async { [weak coordinator, weak webView] in
                if coordinator?.isFocused == true, let webView { webView.window?.makeFirstResponder(webView) }
            }
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.clickMonitor = nil
        coordinator.endPageWave()
        coordinator.loadTask?.cancel()
        // A tab that moved to another pane already has a new web view here.
        if coordinator.selectionReader?.webView === webView { coordinator.selectionReader?.webView = nil }
        coordinator.onSelectionChanged?(false)
        if coordinator.isOutsideChapters { coordinator.onOutsideChapters?(false) }
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: "epubBridge",
            contentWorld: Coordinator.readerWorld
        )
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let readerWorld = WKContentWorld.world(name: "PreviewPlusPlus.EPUB")

        var lastLoadedURL: URL?
        var chapterNavigation: WKNavigation?
        var rootDirectoryURL: URL?
        var loadTask: Task<Void, Never>?
        private var blocksRemoteContent = false
        var revealRequest: EPUBTextRevealRequest?
        var lastApplyRequestID: UUID?
        var lastRevealAnnotationID: UUID?
        var lastSpotRequestID: UUID?
        /// The chapter is opening at a place the reader was before. An old search result must not move it.
        var isReturningToSpot = false
        var pendingScrollToAnnotationID: UUID?
        var isFocused = false
        var fontScalePercent: Int = 100
        var appearance: EPUBAppearanceSettings = .default
        var pageWave: EPUBPageWave?
        private var waveGeneration = 0
        var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        var isSystemDark = false
        var isHighContrast = false
        var targetCFI: String?
        var targetScrollY: Double?
        var targetScrollRatio: Double?
        var annotations: [EPUBAnnotation] = []
        var activeTool: EPUBAnnotationKind?
        var highlightColor: EPUBAnnotationColor = .yellow
        var topInset: CGFloat = 0
        var clickMonitor: DocumentClickMonitor?
        var onTextRevealed: ((EPUBTextRevealRequest) -> Void)?
        var onPositionReported: ((String?, Double?, Double?) -> Void)?
        var onChapterStep: ((Int) -> Void)?
        var chapterForPage: ((URL) -> (index: Int, fileURL: URL)?)?
        var onLinkedChapterOpened: ((Int) -> Void)?
        var onJumpWithinChapter: (() -> Void)?
        var onOutsideChapters: ((Bool) -> Void)?
        /// The page came from a link in the book, not from the reader opening a chapter.
        private var isLinkedPage = false
        /// A linked page can be outside the reading order. It has no chapter to save a place or a highlight under.
        fileprivate var isOutsideChapters = false {
            didSet { if isOutsideChapters != oldValue { onOutsideChapters?(isOutsideChapters) } }
        }
        var selectionReader: EPUBSelectionReader?
        var onSelectionChanged: ((Bool) -> Void)?
        var onSelectedTextChanged: ((String) -> Void)?
        var onCreateAnnotation: ((EPUBAnnotationKind, EPUBAnnotationColor, String, String, String) -> Void)?
        var onClickAnnotation: ((UUID) -> Void)?
        var onRemoveBookmark: ((UUID) -> Void)?

        /// A book is a web page written by a stranger: it gets no scripts, no network and no lasting storage.
        /// The reader's own scripts still run, in a content world the book cannot reach.
        static func makeConfiguration() -> WKWebViewConfiguration {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.defaultWebpagePreferences.allowsContentJavaScript = false
            config.preferences.isElementFullscreenEnabled = false
            return config
        }

        /// Compiled once per launch. Turning scripts off still leaves images, styles, fonts and media.
        static let remoteContentRules = Task { @MainActor in
            try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "PreviewPlusPlus.EPUB.NoRemoteContent",
                encodedContentRuleList: #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#
            )
        }

        /// The first chapter waits for the blocking rules, so nothing in it can load before they apply.
        func loadChapter(_ chapterURL: URL, in root: URL, webView: WKWebView) {
            rootDirectoryURL = root
            loadTask?.cancel()
            loadTask = nil
            guard !blocksRemoteContent else {
                chapterNavigation = webView.loadFileURL(chapterURL, allowingReadAccessTo: root)
                return
            }
            loadTask = Task { [weak self, weak webView] in
                let rules = await Self.remoteContentRules.value
                guard !Task.isCancelled, let self, let webView else { return }
                loadTask = nil
                if let rules {
                    webView.configuration.userContentController.add(rules)
                    blocksRemoteContent = true
                }
                chapterNavigation = webView.loadFileURL(chapterURL, allowingReadAccessTo: root)
            }
        }

        func configure(_ controller: WKUserContentController) {
            controller.add(self, contentWorld: Self.readerWorld, name: "epubBridge")
            controller.addUserScript(WKUserScript(
                source: EPUBPaginationScript.runtimeScript,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true,
                in: Self.readerWorld
            ))
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "epubBridge",
                  let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            // A page that was just replaced can still report. Its place and highlights belong to another chapter.
            if let page = (body["page"] as? String).flatMap(URL.init(string:)),
               page.path != message.webView?.url?.path { return }
            if isOutsideChapters, ["position", "jump", "createAnnotation"].contains(type) { return }
            switch type {
            case "position":
                let cfi = (body["cfi"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let scrollY = (body["scrollY"] as? NSNumber)?.doubleValue
                let scrollRatio = (body["scrollRatio"] as? NSNumber)?.doubleValue
                onPositionReported?(cfi, scrollY, scrollRatio)
            case "jump":
                onJumpWithinChapter?()
            case "chapterStep":
                let delta = body["delta"] as? Int ?? 0
                if delta != 0 {
                    onChapterStep?(delta)
                }
            case "selectionState":
                let hasSelection = body["hasSelection"] as? Bool ?? false
                (message.webView as? EPUBPageView)?.hasSelection = hasSelection
                onSelectionChanged?(hasSelection)
            case "selectionText":
                onSelectedTextChanged?(body["text"] as? String ?? "")
            case "createAnnotation":
                guard let kindRaw = body["kind"] as? String,
                      let kind = EPUBAnnotationKind(rawValue: kindRaw),
                      let colorRaw = body["color"] as? String,
                      let color = EPUBAnnotationColor(rawValue: colorRaw),
                      let startCFI = body["startCFI"] as? String,
                      let endCFI = body["endCFI"] as? String,
                      let quotedText = body["quotedText"] as? String,
                      !startCFI.isEmpty, !endCFI.isEmpty else { return }
                onCreateAnnotation?(kind, color, startCFI, endCFI, quotedText)
            case "contextMenu":
                (message.webView as? EPUBPageView)?.clickedBookmarkID = (body["bookmark"] as? String).flatMap(UUID.init)
            case "clickAnnotation":
                if let idString = body["id"] as? String, let uuid = UUID(uuidString: idString) {
                    onClickAnnotation?(uuid)
                }
            default:
                break
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated, DocumentLink.isAllowed(url) {
                DocumentLink.open(url)
                decisionHandler(.cancel)
                return
            }
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            decisionHandler(staysInBook(url, isMainFrame: isMainFrame) ? .allow : .cancel)
        }

        /// Keeps a book from replacing itself with a website, which would look like part of the app.
        private func staysInBook(_ url: URL, isMainFrame: Bool) -> Bool {
            if url.isFileURL { return WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: rootDirectoryURL) }
            // Frames with inline content have no file of their own.
            return !isMainFrame && ["about", "data"].contains(url.scheme?.lowercased() ?? "")
        }

        /// The old page is gone, along with its selection and anything it reported late.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            (webView as? EPUBPageView)?.hasSelection = false
            (webView as? EPUBPageView)?.clickedBookmarkID = nil
            defer { updateBookmarkCommand(in: webView) }
            onSelectionChanged?(false)
            // `loadTask` or an unfinished `chapterNavigation` means the reader has since asked for another chapter.
            isLinkedPage = navigation !== chapterNavigation && chapterForPage != nil
            guard isLinkedPage, loadTask == nil, chapterNavigation == nil,
                  let url = webView.url, let chapterForPage else {
                isOutsideChapters = false
                return
            }
            targetCFI = nil
            targetScrollY = nil
            targetScrollRatio = nil
            guard let chapter = chapterForPage(url) else {
                isOutsideChapters = true
                return
            }
            isOutsideChapters = false
            // Already on screen, so changing the chapter must not load it again and lose the link's spot.
            lastLoadedURL = chapter.fileURL
            onLinkedChapterOpened?(chapter.index)
        }

        /// A link followed before the chapter finished loading takes its place.
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if navigation === chapterNavigation { chapterNavigation = nil }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if navigation === chapterNavigation { chapterNavigation = nil }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyTypographyCSS(to: webView)
            // Another chapter was asked for since, and the place to open it at is still needed.
            guard loadTask == nil, chapterNavigation == nil || navigation === chapterNavigation else { return }
            let revealsText = !isLinkedPage && !isReturningToSpot
            finishReturningToSpot()
            if let pendingScrollToAnnotationID {
                self.pendingScrollToAnnotationID = nil
                scrollToAnnotation(id: pendingScrollToAnnotationID, in: webView)
            }
            if revealsText { revealText(in: webView) }
            if let navigation, navigation === chapterNavigation {
                chapterNavigation = nil
                if isFocused { webView.window?.makeFirstResponder(webView) }
            }
        }

        func finishReturningToSpot() {
            isReturningToSpot = false
            targetCFI = nil
            targetScrollY = nil
            targetScrollRatio = nil
        }

        func applySelectionAnnotation(_ kind: EPUBAnnotationKind, color: EPUBAnnotationColor, in webView: WKWebView) {
            guard !isOutsideChapters else { return }
            webView.callAsyncJavaScript(
                "return window.__ppApplySelectionAnnotation ? window.__ppApplySelectionAnnotation(kind, color, bg, solid) : false;",
                arguments: [
                    "kind": kind.rawValue,
                    "color": color.rawValue,
                    "bg": color.highlightBackgroundRGBA,
                    "solid": color.solidHex
                ],
                in: nil,
                in: Self.readerWorld
            ) { _ in }
        }

        func updateBookmarkCommand(in webView: WKWebView) {
            guard let page = webView as? EPUBPageView else { return }
            page.onToggleBookmark = onRemoveBookmark == nil || isOutsideChapters ? nil : { [weak self, weak page] in
                guard let self, let page else { return }
                if let id = page.clickedBookmarkID {
                    onRemoveBookmark?(id)
                } else {
                    page.callAsyncJavaScript("window.__ppAddBookmark?.();", arguments: [:], in: nil, in: Self.readerWorld) { _ in }
                }
            }
        }

        func scrollToAnnotation(id: UUID, in webView: WKWebView) {
            webView.callAsyncJavaScript(
                "return window.__ppScrollToAnnotation ? window.__ppScrollToAnnotation(id) : false;",
                arguments: ["id": id.uuidString],
                in: nil,
                in: Self.readerWorld
            ) { _ in }
        }

        func revealText(in webView: WKWebView) {
            guard let revealRequest, !revealRequest.text.isEmpty else { return }
            webView.callAsyncJavaScript(EPUBPassageScript.functions + #"""
            const { corpus, nodes } = readPage();
            const matches = findText(corpus, text);
            const hit = matches[occurrence] ?? matches[0];
            if (!hit) return false;
            const start = nodes.find(entry => entry.end > hit.index);
            const end = nodes.find(entry => entry.end >= hit.index + hit[0].length);
            if (!start || !end) return false;
            const range = document.createRange();
            range.setStart(start.node, hit.index - start.start);
            range.setEnd(end.node, hit.index + hit[0].length - end.start);
            const selection = window.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            // Then the words themselves, because a paragraph can be taller than the window or the box it scrolls in.
            const parent = start.node.parentElement;
            parent.scrollIntoView({ block: 'center' });
            const middle = rect => rect.top + rect.height / 2;
            for (let box = parent; box && box !== document.body && box !== document.documentElement; box = box.parentElement) {
                if (box.scrollHeight > box.clientHeight && getComputedStyle(box).overflowY !== 'visible') {
                    box.scrollTop += middle(range.getBoundingClientRect()) - middle(box.getBoundingClientRect());
                }
            }
            window.scrollBy(0, middle(range.getBoundingClientRect()) - window.innerHeight / 2);
            return true;
            """#, arguments: ["text": revealRequest.text, "occurrence": revealRequest.occurrence],
            in: nil, in: Self.readerWorld) { [weak self, onTextRevealed] result in
                // A chapter that is loading again still has to show it.
                guard case .success = result, let self, loadTask == nil, chapterNavigation == nil else { return }
                onTextRevealed?(revealRequest)
            }
        }

        /// Applies a style that turns the page from light to dark, or back, behind a picture of the old one.
        func waveTypographyCSS(to webView: WKWebView, from oldPalette: EPUBThemePalette) {
            endPageWave()
            let generation = waveGeneration
            webView.takeSnapshot(with: nil) { [weak self, weak webView] image, _ in
                guard let self, let webView, generation == waveGeneration else { return }
                let wave = EPUBPageWave(over: webView, picture: image, background: NSColor(oldPalette.background))
                pageWave = wave
                applyTypographyCSS(to: webView)
                webView.callAsyncJavaScript(
                    "await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))",
                    arguments: [:], in: nil, in: Self.readerWorld
                ) { _ in wave.reveal() }
            }
        }

        func endPageWave() {
            waveGeneration += 1
            pageWave?.remove()
            pageWave = nil
        }

        func applyTypographyCSS(to webView: WKWebView) {
            let config = EPUBPaginationScript.RenderConfiguration(
                fontScalePercent: fontScalePercent,
                appearance: appearance,
                isSystemDark: isSystemDark,
                isHighContrast: isHighContrast,
                targetCFI: targetCFI,
                targetScrollY: targetScrollY,
                targetScrollRatio: targetScrollRatio,
                annotations: isOutsideChapters ? [] : annotations,
                activeTool: isOutsideChapters ? nil : activeTool,
                highlightColor: highlightColor,
                topInset: topInset,
                usesOverlayScrollers: NSScroller.preferredScrollerStyle == .overlay
            )
            webView.evaluateJavaScript(
                Self.typographyScript(config),
                in: nil,
                in: Self.readerWorld
            )
        }

        static func typographyScript(_ config: EPUBPaginationScript.RenderConfiguration) -> String {
            let ensureRuntime = """
            if (!window.__ppReaderInitialized) {
                \(EPUBPaginationScript.runtimeScript)
            }
            """
            return ensureRuntime + "\n" + EPUBPaginationScript.configurationScript(config)
        }
    }
}
