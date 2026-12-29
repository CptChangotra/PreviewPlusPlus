import AppKit
import Combine
import PDFKit
import PreviewAI
import PreviewCore
import PreviewEPUB
import PreviewImage
import PreviewMarkdown
import PreviewPDF
import SwiftUI
import UniformTypeIdentifiers

extension WorkspaceWindowView {
    @ViewBuilder
    func paneContentView(for pane: SplitPaneState) -> some View {
        if let tabID = pane.tabID,
           let tabIndex = session.tabs.firstIndex(where: { $0.id == tabID }) {
            let tab = session.tabs[tabIndex]
            let isFocusedPane = session.uiState.focusedPaneID == pane.id

            let inset = documentInset(for: tab.kind)

            FloatingBarsLayout(
                topInset: inset,
                restingInset: inset,
                // An EPUB runs its whole page layout again on every change of inset.
                animatesInset: tab.kind != .epub,
                minimumBarsInset: focusModeBarInset,
                leastDocumentInset: session.leastTopInset(for: tab)
            ) {
                if isFocusedPane && session.isFindPresented && tab.kind.supportsDocumentFind {
                    documentFindBar
                }
                let marks = session.pdfRedactions[tab.id] ?? []
                if tab.kind == .pdf, !marks.isEmpty || (isFocusedPane && session.pdfInteractionMode == .redact) {
                    HStack(spacing: 10) {
                        if marks.isEmpty {
                            Label("Drag over the content to redact", systemImage: "selection.pin.in.out")
                        } else {
                            Text("Marked areas: \(marks.count)")
                            Button("Undo Mark") { session.removeLastPDFRedaction(for: tab.id) }
                            Button("Clear Marks") { session.clearPDFRedactions(for: tab.id) }
                        }
                        Button("Export Redacted Copy…") { session.exportRedactedPDF(for: tab.id) }
                            .disabled(marks.isEmpty || session.isExportingRedactedCopy)
                    }
                    .modifier(FloatingBarSurface())
                }
                if tab.kind == .translation {
                    TranslationBar(session: session, tab: tab, translation: session.openTranslation(for: tab))
                        .modifier(FloatingBarSurface())
                }
                if let error = session.documentSaveErrors[tab.id] {
                    HStack(spacing: 10) {
                        Label(error, systemImage: "exclamationmark.triangle")
                        if session.documentConflicts.contains(tab.id) {
                            Button("Reload") { session.reloadDocument(tab.id) }
                            Button("Overwrite") { _ = session.forceSaveDocument(tab.id) }
                        }
                        Button("Recover to New File…") { session.saveDocumentAs(tabID: tab.id) }
                    }
                    .modifier(FloatingBarSurface())
                }
            } document: {
                if let error = session.documentLoadErrors[tab.id] {
                    ContentUnavailableView {
                        Label("Could Not Open \(tab.title)", systemImage: "exclamationmark.document")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { session.reloadDocument(tab.id) }
                    }
                } else {
                    documentPane(tab, index: tabIndex, pane: pane, isFocusedPane: isFocusedPane)
                        .environment(\.vimCursorColor, NSColor(session.headerColor.swiftUIColor))
                }
            }
            .documentColorScheme(documentAppearances.colorScheme(for: tab))
        } else {
            emptyWelcomeCanvas
        }
    }

    @ViewBuilder
    private func documentPane(_ tab: TabState, index tabIndex: Int, pane: SplitPaneState, isFocusedPane: Bool) -> some View {
        switch tab.kind {
        case .pdf:
            let revision = session.pdfRevisions[tab.id, default: 0]
            if let document = session.pdfDocuments[tab.id], document.isLocked {
                LockedPDFView(document: document) { session.didUnlockPDF(tab.id) }
            } else {
                let scan = session.searchScan(for: tab, focused: isFocusedPane)
                pdfPane(tab, pane: pane, isFocusedPane: isFocusedPane, revision: revision, scan: scan)
                    .task(id: scan) {
                        if let scan { await session.recognizePDFText(for: scan) }
                    }
            }

        case .markdown:
            let markdownBinding = Binding<String>(
                get: { session.markdownTexts[tab.id] ?? "" },
                set: { session.updateMarkdownText($0, for: tab.id) }
            )
            let isInsideWS = session.isTabInsideWorkspace(tab)
            let linkIndex = isInsideWS && !tab.isUntitled ? session.activeLinkIndex : nil
            let settings = coordinator.appSettings
            MarkdownWorkspaceView(
                text: markdownBinding,
                title: tab.title,
                fileURL: tab.isUntitled ? nil : tab.fileURL,
                baseDirectoryURL: tab.isUntitled ? nil : tab.fileURL.deletingLastPathComponent(),
                workspaceRootURL: session.contentRoot(for: tab),
                allowedImageRoots: session.allowedMarkdownImageRoots(for: tab.id),
                workspaceFileNames: session.workspaceFileNames,
                viewMode: Binding(
                    get: { session.markdownViewMode(for: tab.id) },
                    set: { session.setMarkdownViewMode($0, for: tab.id) }
                ),
                controller: session.markdownController(for: tab.id),
                armedFormat: isFocusedPane ? $session.armedMarkdownFormat : .constant(nil),
                isInsideWorkspace: isInsideWS,
                livePreviewImages: settings.livePreviewImagesInEditMode,
                loadRemoteImages: session.shouldLoadRemoteMarkdownContent(for: tab.id),
                contentWidth: session.markdownContentWidth(for: tab.id),
                renderHTML: settings.renderHTMLInMarkdown,
                assetRevision: session.markdownAssetRevision + (session.activeLinkIndex?.indexRevision ?? 0),
                resolveImageURL: session.makeMarkdownImageResolver(for: tab.id),
                resolveLinkMeta: session.makeMarkdownLinkMetaResolver(for: tab.id),
                onWikiLink: { session.openWikiLink($0, from: tab) },
                onLinkClick: { session.openMarkdownLink($0, from: tab) },
                onImageAction: { session.handleInlineImageContextAction($0, for: tab.id) },
                onImageDrop: { urls, data in
                    session.insertMarkdownAttachments(urls: urls, imageData: data, into: tab.id)
                },
                onAsyncImageInsert: { urls, data, range, textView in
                    session.handleAsyncMarkdownImageInsert(urls: urls, imageData: data, insertionRange: range, in: textView, for: tab.id)
                },
                onPasteImages: { payloads, range, textView in
                    session.pasteMarkdownImages(payloads, insertionRange: range, in: textView, for: tab.id)
                },
                onImagePasteError: { message in
                    session.showStatus(message, duration: 6)
                },
                onBlockedImageDropOrPaste: {
                    session.presentIndependentFileNotice(for: tab.fileURL)
                },
                onEnableRemoteContent: {
                    session.remoteContentApprovedTabs.insert(tab.id)
                },
                onDocumentClick: { focusClickedPane(pane.id) },
                backlinks: linkIndex?.cachedBacklinks(for: tab.fileURL)?.count,
                onRename: tab.isUntitled ? nil : { name in
                    switch session.renameSidebarItem(at: tab.fileURL, to: name + "." + tab.fileURL.pathExtension) {
                    case .success: return nil
                    case .failure(let error): return error.localizedDescription
                    }
                }
            )
            .tint(session.headerColor.swiftUIColor)
            .task(id: BacklinkRequest(index: linkIndex, url: tab.fileURL)) {
                await linkIndex?.refreshBacklinks(for: tab.fileURL)
            }
            .onChange(of: isFocusedPane ? session.markdownFindMatches(in: markdownBinding.wrappedValue) : [], initial: true) { _, matches in
                guard isFocusedPane else { return }
                session.findMatchCount = matches.count
            }
            // Only a new search moves the cursor. Edits shift the matches too, and must leave it where it is.
            .onChange(of: MarkdownFindRequest(isActive: isFocusedPane && session.isFindPresented, query: session.findQuery, options: session.findOptions), initial: true) { _, request in
                guard request.isActive else { return }
                let matches = session.markdownFindMatches(in: markdownBinding.wrappedValue)
                // Vim's `/` lands on the first match after the cursor, and `?` on the last before it.
                if let index = session.vimSearch?.matchIndex(in: matches) { session.findMatchIndex = index }
                showMarkdownFindMatch(matches, in: tab.id)
            }
            .onChange(of: session.findMatchIndex) { _, _ in
                if isFocusedPane {
                    showMarkdownFindMatch(session.markdownFindMatches(in: markdownBinding.wrappedValue), in: tab.id)
                }
            }
            .id(ObjectIdentifier(session.markdownController(for: tab.id)))

        case .text, .rtf, .json:
            let textBinding = Binding<String>(
                get: { session.rtfDocuments[tab.id]?.text ?? session.markdownTexts[tab.id] ?? "" },
                set: { session.updateMarkdownText($0, for: tab.id) }
            )
            let controller = session.markdownController(for: tab.id)
            Group {
                if tab.kind == .rtf {
                    if let document = session.rtfDocuments[tab.id] {
                        PlainTextEditorView(
                            richDocument: document, controller: controller,
                            onChange: { session.didEditRTF(document, for: tab.id) },
                            onDocumentClick: { focusClickedPane(pane.id) }
                        )
                        .overlay(alignment: .bottomLeading) {
                            if let reason = document.readOnlyReason {
                                Label(reason, systemImage: "lock")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 11)
                                    .modifier(ToolbarGlassPill())
                                    .padding(14)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) { VimModePill(controller: controller) }
                        .id(ObjectIdentifier(document))
                    } else {
                        ProgressView()
                    }
                } else {
                    PlainTextWorkspaceView(
                        text: textBinding,
                        isJSON: tab.kind == .json,
                        isSource: DocumentKind.isSourceText(tab.fileURL),
                        controller: controller,
                        onDocumentClick: { focusClickedPane(pane.id) }
                    )
                }
            }
            .onChange(of: isFocusedPane && session.isFindPresented ? session.markdownFindMatches(in: controller.readingText ?? textBinding.wrappedValue) : [], initial: true) { _, matches in
                guard isFocusedPane else { return }
                session.findMatchCount = matches.count
            }
            // Only a new search moves the cursor. Edits shift the matches too, and must leave it where it is.
            .onChange(of: MarkdownFindRequest(isActive: isFocusedPane && session.isFindPresented, query: session.findQuery, options: session.findOptions), initial: true) { _, request in
                guard request.isActive else { return }
                let matches = session.markdownFindMatches(in: controller.readingText ?? textBinding.wrappedValue)
                // Vim's `/` lands on the first match after the cursor, and `?` on the last before it.
                if let index = session.vimSearch?.matchIndex(in: matches) { session.findMatchIndex = index }
                showMarkdownFindMatch(matches, in: tab.id)
            }
            .onChange(of: session.findMatchIndex) { _, _ in
                if isFocusedPane {
                    showMarkdownFindMatch(session.markdownFindMatches(in: controller.readingText ?? textBinding.wrappedValue), in: tab.id)
                }
            }
            .id(ObjectIdentifier(controller))

        case .image:
            let zoomBinding = Binding<Double>(
                get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0 },
                set: { newZoom in
                    if session.tabs.indices.contains(tabIndex) {
                        session.tabs[tabIndex].zoomScale = newZoom
                    }
                }
            )
            let zoomModeBinding = Binding<TabZoomMode>(
                get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomMode : .fitPage },
                set: { newMode in
                    session.updateTabZoomMode(newMode, for: tab.id)
                }
            )
            let rotationBinding = Binding<Double>(
                get: { session.imageRotations[tab.id, default: 0] },
                set: { session.imageRotations[tab.id] = $0 }
            )
            ImageViewerView(
                url: tab.fileURL,
                zoomScale: zoomBinding,
                zoomMode: zoomModeBinding,
                rotationDegrees: rotationBinding,
                revision: session.imageRevisions[tab.id, default: 0],
                isCropping: Binding(
                    get: { session.croppingImageTabID == tab.id },
                    set: { session.croppingImageTabID = $0 ? tab.id : nil }
                ),
                onCrop: { crop in Task { await session.editImage(tab.id, crop: crop) } },
                searchQuery: isFocusedPane && session.isFindPresented ? session.findQuery : "",
                searchOptions: session.findOptions,
                selectedMatch: session.findMatchIndex,
                onSearchMatchCount: { count in
                    if isFocusedPane { session.findMatchCount = count }
                }
            )

        case .epub:
            if let epub = session.epubDocuments[tab.id] {
                let chapterBinding = Binding<Int>(
                    get: { session.epubChapterIndices[tab.id, default: 0] },
                    set: { session.setEPUBChapter($0, for: tab.id) }
                )
                let epubZoomBinding = Binding<Double>(
                    get: { session.tabs.indices.contains(tabIndex) ? session.tabs[tabIndex].zoomScale : 1.0 },
                    set: { newZoom in
                        guard session.tabs.indices.contains(tabIndex) else { return }
                        session.tabs[tabIndex].zoomScale = newZoom
                        session.tabs[tabIndex].zoomMode = .custom
                        try? session.coordinator.store.updateTabPosition(
                            tabID: tab.id,
                            pdfPageIndex: session.tabs[tabIndex].pdfPageIndex,
                            scrollOffsetY: session.tabs[tabIndex].scrollOffsetY,
                            zoomScale: newZoom,
                            zoomMode: .custom
                        )
                        session.updateEPUBPosition(
                            chapterIndex: session.epubChapterIndices[tab.id, default: 0],
                            cfi: session.epubInitialCFI(for: tab.id),
                            for: tab.id
                        )
                    }
                )
                let epubAppearanceBinding = Binding<EPUBAppearanceSettings>(
                    get: { session.epubAppearance(for: tab.id) },
                    set: { session.setEPUBAppearance($0, for: tab.id) }
                )
                EPUBReaderView(
                    document: epub,
                    chapterIndex: chapterBinding,
                    zoomScale: epubZoomBinding,
                    appearance: epubAppearanceBinding,
                    initialCFI: session.epubInitialCFI(for: tab.id),
                    initialScrollY: session.epubInitialScrollY(for: tab.id),
                    initialScrollRatio: session.epubInitialScrollRatio(for: tab.id),
                    isFocused: isFocusedPane && !session.isSidebarFocused,
                    annotations: session.epubAnnotationsByTab[tab.id] ?? [],
                    activeAnnotationTool: isFocusedPane ? session.activeEPUBAnnotationTool : nil,
                    annotationColor: session.activeEPUBAnnotationColor,
                    applySelectionRequest: isFocusedPane ? session.epubApplyAnnotationRequest : nil,
                    revealAnnotationRequest: isFocusedPane ? session.epubRevealAnnotationRequest : nil,
                    onDocumentClick: { focusClickedPane(pane.id) },
                    revealRequest: session.epubSearchReveals[tab.id],
                    spotRequest: session.epubSpotRequests[tab.id],
                    onTextRevealed: { session.finishEPUBReveal($1, inChapter: $0, for: tab.id) },
                    onPositionChanged: { chapterIndex, cfi, scrollY, scrollRatio in
                        session.updateEPUBPosition(
                            chapterIndex: chapterIndex,
                            cfi: cfi,
                            scrollOffsetY: scrollY,
                            scrollRatio: scrollRatio,
                            for: tab.id
                        )
                    },
                    onJumpWithinChapter: { session.recordEPUBJumpWithinChapter(for: tab.id) },
                    onOutsideChapters: { session.setEPUBOutsideChapters($0, for: tab.id) },
                    onResetAppearance: {
                        session.resetEPUBAppearance(for: tab.id)
                    },
                    selectionReader: session.epubSelectionReader(for: tab.id),
                    onCopyWithSource: {
                        session.focusPane(pane.id)
                        Task { await session.copyEPUBSelection(in: tab) }
                    },
                    onSelectionChanged: { hasSelection in
                        if hasSelection {
                            session.epubSelectionStates[tab.id] = true
                        } else {
                            session.clearEPUBSelection(for: tab.id)
                        }
                    },
                    onSelectedTextChanged: { session.epubSelectedTexts[tab.id] = $0 },
                    onCreateAnnotation: { created in
                        session.addEPUBAnnotation(created, for: tab.id)
                    },
                    onUpdateAnnotation: { updated in
                        session.updateEPUBAnnotation(updated, for: tab.id)
                    },
                    onDeleteAnnotation: { deleted in
                        session.deleteEPUBAnnotation(deleted, for: tab.id)
                    }
                )
                .task(id: session.epubFindScan(for: tab, focused: isFocusedPane)) {
                    if let scan = session.epubFindScan(for: tab, focused: isFocusedPane) { await session.findInEPUB(scan) }
                }
                .onChange(of: session.findMatchIndex) { _, _ in
                    if isFocusedPane { session.revealEPUBFindMatch(in: tab.id) }
                }
                .id(tab.id)
            } else {
                ProgressView("Opening EPUB…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(session.epubPalette(for: tab, systemIsDark: colorScheme == .dark)?.background)
                    .onAppear { session.loadDocumentIfNeeded(for: tab.id) }
            }

        case .graph:
            WorkspaceGraphView(session: session)

        case .translation:
            if session.originalKind(of: tab) == .pdf {
                TranslationView(session: session, tab: tab, translation: session.translation(for: tab)).id(tab.id)
            } else {
                DocumentTranslationView(
                    session: session, tab: tab, translation: session.documentTranslation(for: tab),
                    onDocumentClick: { focusClickedPane(pane.id) }
                )
                .id(tab.id)
            }

        case .unsupported:
            ContentUnavailableView("Unsupported File", systemImage: "doc", description: Text(tab.title))
        }
    }

    private func pdfPane(
        _ tab: TabState, pane: SplitPaneState, isFocusedPane: Bool, revision: Int, scan: PDFSearchScan?
    ) -> some View {
        let pageBinding = Binding<Int>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.pdfPageIndex ?? tab.pdfPageIndex },
            set: { newPage in
                let currentZoom = session.tabs.first(where: { $0.id == tab.id })?.zoomScale ?? tab.zoomScale
                session.updateTabPDFPosition(tabID: tab.id, pageIndex: newPage, zoomScale: currentZoom)
            }
        )
        let zoomBinding = Binding<Double>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.zoomScale ?? tab.zoomScale },
            set: { newZoom in
                let currentPage = session.tabs.first(where: { $0.id == tab.id })?.pdfPageIndex ?? tab.pdfPageIndex
                session.updateTabPDFPosition(tabID: tab.id, pageIndex: currentPage, zoomScale: newZoom)
            }
        )
        let zoomModeBinding = Binding<TabZoomMode>(
            get: { session.tabs.first(where: { $0.id == tab.id })?.zoomMode ?? tab.zoomMode },
            set: { newMode in
                session.updateTabZoomMode(newMode, for: tab.id)
            }
        )
        let usesDarkPages = session.usesDarkPDFPages(for: tab, default: pdfPageAppearance, systemIsDark: colorScheme == .dark)

        return HStack(spacing: 0) {
            if isFocusedPane && session.isPDFThumbnailsVisible,
               let doc = session.pdfDocuments[tab.id] {
                pdfThumbnailRail(tab: tab, doc: doc, currentPage: pageBinding, revision: revision)
                Divider().opacity(0.45)
            }

            ZStack(alignment: .bottomLeading) {
                PDFCanvasView(
                    document: session.pdfDocuments[tab.id],
                    currentPageIndex: pageBinding,
                    zoomScale: zoomBinding,
                    zoomMode: zoomModeBinding,
                    displayMode: session.pdfDisplayMode(for: tab),
                    interactionMode: isFocusedPane && session.pdfDocuments[tab.id]?.canBeAnnotated == true
                        ? session.pdfInteractionMode : .browse,
                    inkColor: session.pdfHighlightColor.solidNSColor,
                    cursorColor: isFocusedPane ? session.annotationIndicatorColor(usesDarkPages: usesDarkPages) : .clear,
                    brushSize: session.pdfBrushSize,
                    eraserMode: session.pdfEraserMode,
                    eraserSize: session.pdfEraserSize,
                    canvasBackgroundColor: AppSurfaceColors.contentIslandBackground,
                    usesDarkPages: usesDarkPages,
                    darkPagesRevision: session.pdfDarkPagesRevisions[tab.id, default: 0],
                    searchQuery: isFocusedPane && session.isFindPresented ? session.findQuery : "",
                    searchOptions: session.findOptions,
                    recognizedPages: session.pdfSearchResult?.request == scan ? (session.pdfSearchResult?.pages ?? [:]) : [:],
                    activeSearchMatchIndex: isFocusedPane ? session.findMatchIndex : 0,
                    documentRevision: revision,
                    annotationRevision: session.pdfAnnotationRevisions[tab.id, default: 0],
                    zoomRevision: session.pdfZoomRevisions[tab.id, default: 0],
                    fitRevision: session.pdfFitRevisions[tab.id, default: 0],
                    fitWidthRevision: session.pdfFitWidthRevisions[tab.id, default: 0],
                    fitHeightRevision: session.pdfFitHeightRevisions[tab.id, default: 0],
                    openZoom: session.newPDFTabIDs.contains(tab.id)
                        ? (coordinator.appSettings.portraitPDFOpenZoom, coordinator.appSettings.landscapePDFOpenZoom) : nil,
                    onOpenZoomApplied: { session.finishPDFOpenZoom(for: tab.id) },
                    onFitPage: { zoom in
                        session.focusPane(pane.id)
                        if zoom == .fitWidth { session.zoomToFitWidth() }
                        else { session.zoomToFitHeight() }
                    },
                    onToggleBookmark: { page in
                        session.focusPane(pane.id)
                        session.toggleBookmark(on: page, in: tab.id)
                    },
                    onDisplayModeChanged: { mode in
                        session.focusPane(pane.id)
                        session.setPDFDisplayMode(mode)
                    },
                    textBoxEditing: session.activeFreeTextSession?.tabID == tab.id ? session.activeFreeTextSession : nil,
                    selectedTextBoxes: session.selectedTextBoxes(in: tab.id),
                    selectedImageAnnotation: session.selectedPDFImageAnnotation(in: tab.id),
                    imageObjectSession: session.imageObjectController.activeSession?.tabID == tab.id ? session.imageObjectController.activeSession : nil,
                    imageObjectPhase: session.imageObjectController.activeSession?.tabID == tab.id || session.selectedPDFImageAnnotation(in: tab.id) != nil
                        ? session.imageObjectController.phase : .idle,
                    pendingPlacementImage: isFocusedPane
                        ? (session.pendingImageForPlacement ?? session.pendingSignatureForPlacement.flatMap { NSImage(data: $0.pngData) })
                        : nil,
                    onOpenFileLink: { url, page in
                        session.openPDFFileLink(
                            url, page: page, openInNewTab: NSApp.currentEvent?.modifierFlags.contains(.command) == true, from: tab
                        )
                    },
                    onCopyWithSource: { session.copyPDFSelection($0, in: tab) },
                    selectionActions: coordinator.askChoices.map { provider in
                        PDFSelectionAction(title: "Ask \(provider.displayName)") { selection in
                            session.focusPane(pane.id)
                            session.activePDFSelection = selection
                            coordinator.chooseAskProvider(provider)
                            session.ask(provider)
                        }
                    },
                    onSelectionChanged: { selection in
                        if session.uiState.focusedPaneID == pane.id {
                            session.activePDFSelection = selection
                        }
                    },
                    onMarkupSelectionCompleted: { selection, subtype in
                        session.focusPane(pane.id)
                        session.applyArmedPDFMarkup(selection, subtype: subtype)
                    },
                    onInkStrokeCompleted: { points, pageIndex in
                        session.focusPane(pane.id)
                        session.addInkStroke(points, onPageAt: pageIndex)
                    },
                    onShapeCompleted: { shape, start, end, pageIndex in
                        session.focusPane(pane.id)
                        session.addPDFShape(shape, from: start, to: end, onPageAt: pageIndex)
                    },
                    onEraseInk: { point, pageIndex in
                        session.focusPane(pane.id)
                        session.erasePDFAnnotation(at: point, onPageAt: pageIndex)
                    },
                    onInkEraseSessionCompleted: { pageIndex, before, after in
                        session.focusPane(pane.id)
                        session.recordInkEraseSession(
                            onPageAt: pageIndex,
                            initialAnnotations: before,
                            finalAnnotations: after,
                            tabID: tab.id
                        )
                    },
                    redactions: session.pdfRedactions[tab.id] ?? [],
                    onMarkRedaction: { mark in
                        session.focusPane(pane.id)
                        session.markPDFRedaction(mark)
                    },
                    onStickyNoteRequested: { point, pageIndex, text in
                        session.focusPane(pane.id)
                        session.addStickyNote(text: text, at: point, onPageAt: pageIndex)
                    },
                    onStickyNoteEdited: { annotation, text in
                        session.focusPane(pane.id)
                        session.editStickyNote(annotation, text: text)
                    },
                    onStickyNoteDeleted: { annotation in
                        session.focusPane(pane.id)
                        session.deleteStickyNote(annotation, tabID: tab.id)
                    },
                    onFreeTextRequested: { bounds, pageIndex, displayBox in
                        session.focusPane(pane.id)
                        session.startFreeTextBox(in: bounds, onPageAt: pageIndex, displayBox: displayBox)
                    },
                    onFreeTextAnnotationTapped: { annotation, pageIndex, displayBox in
                        session.focusPane(pane.id)
                        session.editExistingFreeText(annotation, onPageAt: pageIndex, displayBox: displayBox)
                    },
                    onFreeTextTextChanged: { newText in
                        session.updateActiveFreeText(text: newText)
                    },
                    onFreeTextEditingEnded: {
                        session.dismissTextBoxSelection()
                    },
                    onSignaturePlacementRequested: { point, pageIndex in
                        session.focusPane(pane.id)
                        if let sig = session.pendingSignatureForPlacement {
                            session.placeSignature(sig, at: point, onPageAt: pageIndex)
                        }
                    },
                    onImagePlacementRequested: { point, pageIndex in
                        session.focusPane(pane.id)
                        session.placePendingImage(at: point, onPageAt: pageIndex)
                    },
                    onImageDropped: { image, pageIndex, rect in
                        session.focusPane(pane.id)
                        session.embedImage(image, onPageAt: pageIndex, rect: rect)
                    },
                    onImagePasteRequested: { payloads, pageIndex, center in
                        session.focusPane(pane.id)
                        session.pastePDFImages(payloads, onPageAt: pageIndex, centerInPage: center, tabID: tab.id)
                    },
                    onImagePasteBlocked: { message in
                        session.focusPane(pane.id)
                        session.showStatus(message, duration: 5)
                    },
                    onImageObjectSelected: { annotation in
                        if annotation != nil { session.focusPane(pane.id) }
                        session.imageObjectController.select(annotation, in: tab.id)
                    },
                    onImageObjectDelete: { annotation in
                        session.focusPane(pane.id)
                        session.deletePDFImage(annotation, tabID: tab.id)
                    },
                    onImageObjectRotate90: { annotation, clockwise in
                        session.focusPane(pane.id)
                        session.rotatePDFImage(annotation, clockwise: clockwise, tabID: tab.id)
                    },
                    onImageObjectResetCrop: { annotation in
                        session.focusPane(pane.id)
                        session.resetCropPDFImage(annotation, tabID: tab.id)
                    },
                    onImageObjectTransformBegin: { kind, annotation in
                        session.focusPane(pane.id)
                        if let doc = session.pdfDocuments[tab.id] {
                            _ = session.imageObjectController.beginTransform(kind, annotation: annotation, tabID: tab.id, document: doc)
                        }
                    },
                    onImageObjectCropBegin: { annotation in
                        session.focusPane(pane.id)
                        if let doc = session.pdfDocuments[tab.id] {
                            _ = session.imageObjectController.beginCrop(annotation: annotation, tabID: tab.id, document: doc)
                        }
                    },
                    onImageObjectDraftUpdated: { draft, page in
                        session.imageObjectController.updateDraft(on: page) { $0 = draft }
                    },
                    onImageObjectCommit: {
                        session.commitImageObjectEditing(for: tab.id)
                    },
                    onImageObjectCancel: {
                        session.imageObjectController.cancel()
                    },
                    onImageObjectNudge: { annotation, delta in
                        session.focusPane(pane.id)
                        session.nudgePDFImage(annotation, pageDelta: delta, tabID: tab.id)
                    },
                    onSearchMatchCountChanged: { count in
                        if isFocusedPane {
                            session.findMatchCount = count
                        }
                    },
                    onEscapePressed: {
                        session.handlePDFEscape()
                    },
                    onFitMetricsChanged: { metrics in
                        session.updatePDFFitMetrics(metrics, for: tab.id)
                    },
                    onTextBoxChanged: { annotation, bounds, page, displayBox in
                        session.changePDFTextBox(annotation, bounds: bounds, on: page, displayBox: displayBox, tabID: tab.id)
                    },
                    onTextBoxDraftResized: { bounds in
                        session.resizeActiveFreeText(to: bounds)
                    },
                    onTextBoxSelectionChanged: { annotation, extending in
                        if annotation != nil { session.focusPane(pane.id) }
                        session.textBoxController.select(annotation, in: tab.id, extending: extending)
                    },
                    onAnnotationMoved: { annotation, sourcePageIndex, originalBounds, targetPageIndex, finalBounds in
                        session.focusPane(pane.id)
                        session.movePDFAnnotation(
                            annotation,
                            fromPageIndex: sourcePageIndex,
                            originalBounds: originalBounds,
                            toPageIndex: targetPageIndex,
                            finalBounds: finalBounds,
                            tabID: tab.id
                        )
                    },
                    onFormChanged: { session.pdfFormDidChange(in: tab.id) },
                    onViewRegistered: { pdfView in
                        session.registerPDFView(pdfView, for: tab.id)
                    },
                    isFocused: isFocusedPane && !session.isSidebarFocused && !isFindFieldFocused && !isReplaceFieldFocused && !session.isEntryPanelOpen && session.shortcutGuideEntries == nil
                        && !session.isWorkspaceSwitcherPresented && !session.isTabSwitcherPresented
                        && !session.isWorkspaceContentSearchPresented
                        && !session.isWorkspaceAutoOpenActive,
                    onDocumentClick: {
                        // The window finishes an active edit before a PDF click changes pane focus.
                        if session.activeFreeTextSession == nil { focusClickedPane(pane.id) }
                    }
                )
                .id(tab.id)

                if let doc = session.pdfDocuments[tab.id] {
                    pdfPagePill(
                        paneID: pane.id,
                        tabID: tab.id,
                        currentPage: pageBinding.wrappedValue,
                        totalPages: doc.pageCount,
                        zoomScale: zoomBinding.wrappedValue,
                        usesDarkPages: usesDarkPages
                    )
                    .padding(14)
                }
                if tab.isOpenedFromMissingOriginalCache {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Original file not found, opened from session cache")
                                .font(.caption.weight(.medium))
                            Button("Save As…") {
                                session.saveDocumentAs(tabID: tab.id)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.top, toolbarInset + 4)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func pdfThumbnailRail(tab: TabState, doc: PDFDocument, currentPage: Binding<Int>, revision: Int) -> some View {
        let pages: [(offset: Int, page: PDFPage)] = (0..<doc.pageCount).compactMap { idx in
            doc.page(at: idx).map { (offset: idx, page: $0) }
        }
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(pages, id: \.page) { entry in
                    let index = entry.offset
                    let isSelected = currentPage.wrappedValue == index
                    Button {
                        currentPage.wrappedValue = index
                    } label: {
                        VStack(spacing: 4) {
                            PDFThumbnailImage(session: session, tab: tab, page: entry.page, document: doc, size: CGSize(width: 96, height: 126), revision: revision)
                                .frame(width: 82)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(
                                            isSelected ? session.workspace.color.swiftUIColor : Color.primary.opacity(0.12),
                                            lineWidth: isSelected ? 2 : 1
                                        )
                                )
                            Text(entry.page.label ?? "\(index + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppSurfaceColors.sidebarLabel)
                        }
                        .padding(4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .contentMargins(.top, toolbarInset, for: .automatic)
        .frame(width: 112)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }
}

/// A document filling its pane, with its find bar and notices floating below the toolbar pills.
struct FloatingBarsLayout<Bars: View, Document: View>: View, @MainActor Animatable {
    /// Moves with an animation, so the document's top glides with its frame instead of jumping.
    var topInset: CGFloat
    let restingInset: CGFloat
    let animatesInset: Bool
    /// Keeps the bars below the strip's trigger, or pointing at them would cover them.
    let minimumBarsInset: CGFloat
    var leastDocumentInset: CGFloat = 0
    @ViewBuilder let bars: Bars
    @ViewBuilder let document: Document
    @State private var barsHeight: CGFloat = 0

    var animatableData: CGFloat {
        get { topInset }
        set { topInset = newValue }
    }

    var body: some View {
        document
            .environment(\.documentTopInset, max((animatesInset ? topInset : restingInset) + barsHeight, leastDocumentInset))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                VStack(spacing: 6) { bars }
                    .padding(.horizontal, 10)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        barsHeight = height > 0 ? height + 6 : 0
                    }
                    .padding(.top, max(topInset, minimumBarsInset))
            }
    }
}

struct FloatingBarSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .font(.callout)
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: shape)
            .overlay { shape.strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 0.75).allowsHitTesting(false) }
    }
}

private struct BacklinkRequest: Equatable {
    let identity: ObjectIdentifier?
    let revision: Int?
    let url: URL

    @MainActor init(index: WorkspaceLinkIndex?, url: URL) {
        identity = index.map(ObjectIdentifier.init)
        revision = index?.indexRevision
        self.url = url
    }
}
