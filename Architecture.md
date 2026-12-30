# Preview++ Architecture

**Preview++** is a native **macOS 26.0+ (Tahoe)** PDF annotator, Markdown/LaTeX workspace, EPUB reader, image viewer, and `ppp` CLI built as a **Swift 6.2** package ([Package.swift](Package.swift), `PreviewPlusPlusKit`), using Apple's [swift-markdown](https://github.com/swiftlang/swift-markdown) to read Markdown.

The architecture enforces strict dependency boundaries:
- **7 library targets** (`PreviewCore`, `PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, `PreviewAI`, `PreviewTerminal`)
- **1 Dock plug-in** (`PreviewDockTile`, a dynamic library that links none of the others)
- **3 executable targets** (`Preview++` from `Sources/PreviewApp/`, `ppp` from `Sources/PreviewCLI/`, and the Finder Quick Look extension from `Sources/PreviewQuickLook/`)
- **9 test targets** (`PreviewQuickLookTests`, `PreviewTerminalTests`, `PreviewCoreTests`, `PreviewPDFTests`, `PreviewAppTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewIntegrationTests`)

Feature libraries (`PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, `PreviewAI`, `PreviewTerminal`) depend **only** on `PreviewCore` and native Apple frameworks—never on one another. `PreviewApp` composes all feature modules into the macOS Liquid Glass shell, and `PreviewCLI` composes `PreviewCore`, `PreviewPDF`, and `PreviewEPUB` for headless document commands and app control.

---

## Package Dependency Graph

```mermaid
flowchart TD
    App["PreviewApp (Preview++ SwiftUI + AppKit Shell)"]
    CLI["PreviewCLI (ppp CLI Binary)"]
    Core["PreviewCore (Models, SQLite3 v21, FSEvents, Vision OCR, LinkIndex, Graph, Layout)"]
    PDF["PreviewPDF (PDFKit, Text Boxes, Image Objects, Eraser, Redaction)"]
    MD["PreviewMarkdown (NSTextView, WKWebView, MathJax, Mermaid, Embedded PDF)"]
    EPUB["PreviewEPUB (OPF/TOC Parsers, Extraction Cache, WebKit Reader)"]
    IMG["PreviewImage (NSImage Auto-Fit & Selection Viewer)"]
    AI["PreviewAI (AIGatekeeper Kill-Switch & Provider Boundaries)"]

    App --> Core
    App --> PDF
    App --> MD
    App --> EPUB
    App --> IMG
    App --> AI
    App --> Term["PreviewTerminal (Shell, Screen Model, Terminal View)"]

    CLI --> Core
    CLI --> PDF
    CLI --> EPUB

    PDF --> Core
    MD --> Core
    EPUB --> Core
    IMG --> Core
    AI --> Core
```

---

## End-to-End Request & State Flow

```mermaid
sequenceDiagram
    actor User
    participant Input as PreviewCommands / WorkspaceWindow / ppp CLI
    participant Coord as AppCoordinator & WorkspaceSessionController
    participant Gate as WorkspaceScopeGate / LinkIndex / ForeignFileCache
    participant Feature as Feature Engine (PDF / MD / EPUB / IMG)
    participant Store as PreviewCore (WorkspaceStore SQLite WAL v21)
    participant UI as WorkspaceWindowView (Liquid Glass Islands)

    User->>Input: Shortcut, click, drag-and-drop, or CLI command
    Input->>Coord: Route via focused session or CLICommandQueue
    Coord->>Gate: Validate scope, resolve [[wikilink]], or cache foreign file
    Gate-->>Coord: Scoped URL, resolved target, or cached copy
    Coord->>Feature: Execute edit, markup, redaction, render, or OCR
    Feature-->>Coord: Updated document, annotations, or HTML
    Coord->>Store: Persist tabs, splitGroupID, zoomMode, layout, or tags
    Coord-->>UI: Granular @Observable updates render in UI islands
```

---

## Module Map & Responsibilities

### `PreviewCore` ([Sources/PreviewCore/](Sources/PreviewCore))
Shared domain layer containing models, persistence, file safety, indexing, OCR, search, and pure layout math (no `PreviewApp` shell views or window controllers):
- **Domain Models** (`Models/`): `Workspace`, `WorkspaceGroup`, `TabState`, `WorkspaceUIState`, `DocumentKind`, `DocumentTag`, `FileTreeNode`, `SavedSignature`, `ClosedRestoreEntry`, and `AppSettings`.
- **SQLite WAL Persistence**: [SQLiteDatabase.swift](Sources/PreviewCore/SQLiteDatabase.swift) (thread-safe C `sqlite3` wrapper with WAL journaling and batched statements) and [WorkspaceStore.swift](Sources/PreviewCore/WorkspaceStore.swift) + `Persistence/WorkspaceStore+{Migrations,Workspaces,Groups,Tabs,UIState,Settings}.swift` managing schema **v22** across 18 tables (`schema_version`, `workspaces`, `workspace_tabs`, `workspace_ui_state`, `document_tags`, `signatures`, `app_settings`, `workspace_split_panes`, `workspace_expanded_folders`, `workspace_groups`, `group_files`, `group_tabs`, `group_split_panes`, `group_ui_state`, `group_document_tags`, `workspace_external_files`, `workspace_pods`, `translation_cache`).
- **File Safety & Live Sync**: `FileSystemService` (+ `+Attachments`, `+Search`), `FileOperationsService`, [WorkspaceScopeGate.swift](Sources/PreviewCore/WorkspaceScopeGate.swift) (canonical symlink-resolved workspace boundary checks), [ForeignFileCacheService.swift](Sources/PreviewCore/ForeignFileCacheService.swift) (copy-never-move foreign file cache), [DocumentFileVersion.swift](Sources/PreviewCore/DocumentFileVersion.swift) (SHA-256 disk-conflict checks), and [WorkspaceFileWatcher.swift](Sources/PreviewCore/WorkspaceFileWatcher.swift) (`FSEvents` live directory monitoring with write-echo suppression).
- **Linking, Graph, Search, OCR & Previews**: `WorkspaceLinkIndex` + `WorkspaceLinks/{WorkspaceLinkParser,WorkspaceLinkResolver,WorkspaceLinkRewriter}` (the rewriter edits links after a rename or move), `GraphLayoutEngine`, `DocumentSearch`, `DocumentTextRecognition` (on-device Apple Vision `VNRecognizeTextRequest` OCR), `FileHoverPreview` (pluggable live preview renderers), `ImagePasteboardReader`, and `DocumentClickMonitor`.
- **Tags & Scroll Bars**: `WorkspaceLinkIndex` also records every `#tag` with its file and line for the tag popover, and `ThinScroller` is the 9 pt scroll bar used everywhere.
- **Note Links**: `WorkspaceLinks/MarkdownExcerpt` finds the section or `^block` a link stands for and what readers should not see. `WorkspaceLinkIndex+Links` lists outgoing links, unlinked mentions and tag counts. The index also holds aliases and the files of other apps that macOS knows, so links find them by name.
- **Pure Calculators & CLI IPC**: `SplitPaneLayoutCalculator`, `AutoFitCalculator`, `WindowPlacementCalculator`, `NavigationHistoryStack`, and `CLICommand` (`CLICommandQueue`).

### `PreviewPDF` ([Sources/PreviewPDF/](Sources/PreviewPDF))
Native PDF editing, annotation, composition, and redaction engine built on `PDFKit` and `CoreGraphics`:
- **Document Engine**: [PDFDocumentEngine.swift](Sources/PreviewPDF/PDFDocumentEngine.swift) + `DocumentEngine/{PDFAnnotationTypes,PDFDocumentEngine+Annotations,PDFDocumentEngine+Embedding,PDFDocumentEngine+Pages,PDFThumbnailCache}.swift`.
- **Canvas & Interaction**: [PDFCanvasView.swift](Sources/PreviewPDF/PDFCanvasView.swift) + `PDFCanvas/` (`InteractivePDFView` + `+AnnotationInput`, `+Eraser`, `+ImageObjects`, `+PointerPreview`, `+TextBoxes`; `PDFCanvasCoordinator` + `+Search`, `+Zoom`; `PDFInteractionMode`, `PDFPageOverlayView`, `PDFStickyNoteEditor`, `PDFTextBoxResizeGrip`, `PDFZoomLayout`).
- **Forms**: PDFKit edits the fields. `PDFFormActions` runs the show/hide switches PDFKit has no support for, and keeps their actions in the file when PDFKit saves it.
- **Editing, Objects & Redaction**: `TextBoxController`, `TextBoxEditorView`, `TextBoxColorMath` (delta-E contrast/conflict avoidance), `ImageObjectController` (move, resize, rotate, non-destructive crop, stamp appearance-stream persistence), `PDFInkEraser`, [PDFRedaction.swift](Sources/PreviewPDF/PDFRedaction.swift) (CoreGraphics pixel rasterization stripping underlying text, annotations, and metadata), `SignaturePadView`, and `SignatureImage` (imports a signature from an image: keeps existing transparency, otherwise removes the paper, then trims).
- **Dark Pages**: `PDFPageRendering` draws each tile into an sRGB bitmap and `PDFDarkPalette` inverts lightness in OKLab while keeping hue. `PDFImageRegions` leaves photos untouched; images that are mostly blank paper (scans, diagrams) are adapted with the page. A switch the reader asks for sweeps down the canvas (`InteractivePDFView+PageAppearanceWave`): a still copy of the old layers, tiles included, covers the view until `draw(_:to:)` has drawn the new ones, or for 0.4 s. New page layers get dark paper as their overlay first draws. `AppearanceSweep` (`PreviewCore`) is the wipe itself, shared with `EPUBPageWave` (a reading style turning the page light or dark) and `SystemAppearanceWave` (Markdown and text views when macOS switches).

### `PreviewMarkdown` ([Sources/PreviewMarkdown/](Sources/PreviewMarkdown))
Distraction-free Markdown + LaTeX editor and offline WebKit preview renderer:
- **Editor & Highlighting**: `Editor/{MarkdownEditorController,MarkdownEditorCoordinator,MarkdownEditorView,MarkdownNSTextView}.swift`, `MarkdownAutocompleteEngine` (`[[` wikilinks, `/` slash commands, task lists, formatting), `MarkdownSyntaxHighlighter`, `CodeSyntaxHighlighter`, and `MarkdownPalette` (the muted Ayu Mirage tones, link colour and callout colours shared by the editor, the HTML renderer and JSON documents). `MarkdownEditorController+Parking` keeps the five most recent editors laid out off screen, so returning to a note's tab does not style it again.
- **Writing Math**: `Math/LaTeXCommandTable.swift` lists every command the bundled MathJax knows (generated, and checked by a test). `Math/LaTeXCatalogue.swift` adds templates with placeholders and the English words people use, and `Math/LaTeXMatcher.swift` searches both. `Math/MathEquation.swift` finds the equation at the caret and reads its placeholders from the text on every change, so undo and equations written by hand need no bookkeeping; Tab walks them like a stack. `Editor/MathAssist.swift` joins this to the editor and shows the finished equation using the note's own `MarkdownLiveRenderer`.
- **Suggestions**: `Editor/SuggestionPanel.swift` is the glass list under the caret, shared by `MathAssist` and `Editor/CompletionAssist.swift` (`[[` links, `/` commands, checkboxes). Every autosave restyles the note and sets the same selection again, so both close only when the selection really changed.
- **Line Numbers & Vim**: `Editor/MarkdownGutter.swift` draws the numbers in the column's margin. `Editor/VimMotions.swift` works out motions on plain text and `Editor/VimKeys.swift` runs the commands through `NSTextView`, so undo and autosave see normal edits. `Editor/VimTextView.swift` is the base class that gives both text editors (Markdown, and plain text/RTF/JSON) their modes and block cursor. `WorkspaceSessionController+VimNavigation.swift` handles the keys outside the text: `⌃W` window commands, the lists in the left pane, and scrolling PDFs, EPUBs and images. Both are off by default.
- **Note Embeds, Folding & Templates**: `MarkdownFileEmbed.swift` shows notes, sound and video in a note (at most four levels deep, never in a circle), `Editor/EmbeddedMediaView.swift` holds the players, `Editor/MarkdownFolding.swift` folds headings without changing the text, and `MarkdownTemplate.swift` fills in dates and titles.
- **Offline HTML/WebKit Rendering**: [MarkdownHTMLRenderer.swift](Sources/PreviewMarkdown/MarkdownHTMLRenderer.swift) + `Rendering/{MarkdownHTMLRenderContext,MarkdownHTMLRenderer+Document,MarkdownHTMLRenderer+Blocks,MarkdownHTMLRenderer+Inline}.swift` + `Preview/{MarkdownWebPreviewView,OffscreenWebViewLoadDelegate}.swift`.
- **Offline Math & Diagrams**: `MathJaxPreview` (`mathjax-tex-svg.js`) and `MermaidPreview` (`mermaid.min.js`) under `Sources/PreviewMarkdown/Resources/`, rendered under a strict offline Content Security Policy that blocks remote HTTP/HTTPS loads by default.
- **Media, Embedded PDFs & Conversion**: `MarkdownLocalImages`, `MarkdownImageCache`, `InlineMarkdownImageView`, `EmbeddedPDF`, `EmbeddedPDFWebBridge`, `MarkdownCodeCopy`, `MarkdownPDFConversion`, and `MarkdownWorkspaceView`.

### `PreviewEPUB` ([Sources/PreviewEPUB/](Sources/PreviewEPUB))
- `EPUBDocumentEngine`, `EPUBPackageParsers` (OPF spine/metadata), `EPUBTableOfContentsParsers`, `EPUBChapterText`, `EPUBExtractionCache`, and `EPUBReaderView` (WebKit chapter reader).

### `PreviewImage` ([Sources/PreviewImage/](Sources/PreviewImage))
- `ImageDocumentLoader`, `ImageViewerView` (auto-fit & rotation), and `SelectableImageView`.
- `ImageEditor` writes a crop or rotation back in the picture's own format with `ImageIO`, and `ImageCropView` holds the crop overlay.

### `PreviewAI` ([Sources/PreviewAI/](Sources/PreviewAI))
- [PreviewAI.swift](Sources/PreviewAI/PreviewAI.swift) defines `AIGatekeeper` (`isAIEnabled` global kill-switch), `AIProviderConfig`, `LLMProviderKind`, `MarkitdownConversionProvider`, and `LLMAssistanceProvider`.
- [AskPrompt.swift](Sources/PreviewAI/AskPrompt.swift) builds the text the Ask button copies and lists the chat sites (`AskProvider`). `WorkspaceSessionController+Ask.swift` checks `AIGatekeeper`, reads the document's text and the selection off the main thread (`PDFTextContext` in `PreviewCore` picks the whole PDF, its chapter or the nearby pages), copies it and opens the browser. It never puts document text in a URL or touches the site.
- [Translation.swift](Sources/PreviewAI/Translation.swift) wraps Apple's Translation framework behind `TextTranslator`, and only `AIGatekeeper.translate` calls it. `PDFParagraphs` in `PreviewCore` turns a page's lines into paragraphs, headings, and list items off the main thread (unclear cases stay body text), reading scans one at a time because Vision crashes on several at once.

### `PreviewTerminal` ([Sources/PreviewTerminal/](Sources/PreviewTerminal))
- Runs the user's login shell on a pseudo-terminal, keeps the screen model and draws it in `TerminalView`. `WorkspaceSessionController+Terminal.swift` owns the shells per workspace and `TerminalPanelView` shows them, under the document or inside `RightIslandView` (`TerminalPlacement`, kept in `UserDefaults`).

### `PreviewApp` ([Sources/PreviewApp/](Sources/PreviewApp))
macOS 26 Liquid Glass desktop shell composing all feature packages:
- **App Entry & Global Coordination**: [PreviewPlusPlusApp.swift](Sources/PreviewApp/PreviewPlusPlusApp.swift) (`PreviewAppDelegate` handling Finder open, Services, `previewplusplus://` deep links, dynamic Light/Dark app icon, the Dock icon's workspace menu, and registering live Markdown hover previews via `FileHoverPreview`), [PreviewCommands.swift](Sources/PreviewApp/PreviewCommands.swift), [AppCoordinator.swift](Sources/PreviewApp/AppCoordinator.swift) + `AppCoordination/AppCoordinator+{Commands,DeepLinks,FileOpening,LinkUpdates,Restore,Settings,Windows,Workspaces}.swift`, and [WorkspaceWindow.swift](Sources/PreviewApp/AppCoordination/WorkspaceWindow.swift).
- **Per-Window Session Orchestrator**: `WorkspaceSession/WorkspaceSessionController.swift` decomposed into 29 `+Feature.swift` extensions (`+DocumentDisplay`, `+DocumentExport`, `+Documents`, `+DocumentSaving`, `+FileOps`, `+Markdown`, `+LinkedNotes`, `+NewNotes`, `+MarkdownLinks`, `+Navigation`, `+PDFAnnotations`, `+PDFPages`, `+PDFRedaction`, `+PDFText`, `+Search`, `+Sidebar`, `+SplitPanes`, `+Startup`, `+Tabs`, `+Tags`, `+Undo`, `+VimNavigation`, `+WindowState`, `+Workspaces`).
- **Liquid Glass Islands & Views** (`Views/`): `WorkspaceWindowView.swift` + `WorkspaceWindow/` (`WorkspacePaneDividers`, `WorkspaceWindowComponents`, `+Documents`, `+Find`, `+FullScreen`, `+Layout`, `+Startup`), `LeftSidebarView` + `Sidebar/` (`SidebarFileTreeRows`, `NotesAndHighlightsSpaceView`, `WorkspaceHighlightsView`, `PDFPagesGridSpaceView`, `TableOfSectionsSpaceView`, `VerticalTabsSpaceView`, `SidebarDropTargets`), `TopTabBarView` + `Tabs/` + `TabStripDragController`, `RightInspectorView`, `TextBoxInspector` / `TextBoxPreferences` / `TextBoxSettingsView`, `WorkspaceGraphView` + `Graph/{WorkspaceGraphController,WorkspaceGraphInputOverlay}.swift`, `QuickOpenAddressBar`, `WorkspaceContentSearchView`, `NavigationPillView`, `TabSwitcherOverlayView`, `WindowChromeConfigurator`, and `SettingsView`.
- **Workspace highlights**: `WorkspaceSessionController+WorkspaceHighlights.swift` lists the highlights and notes of every PDF and EPUB in the content search scope for `WorkspaceHighlightsView`. `WorkspaceHighlightScanner` reads closed files off the main actor and caches PDFs by `DocumentFileVersion`. An open file is read from memory, so unsaved edits show. Nothing is stored in the database.
- **Picture in Picture**: `WorkspaceSessionController+PictureInPicture.swift` opens a floating `NSPanel` (AVKit's own only takes video) with `PictureInPictureView`. It stays open when its tab closes and closes with the window.
- **Recording**: `AppCoordinator.recorder` (`Recording/NoteRecorder.swift`) is the only recorder, so a lecture goes on while its tab or window closes. `RecordingFile` writes ADTS into Application Support, which stays playable after a crash, and `recoverRecordings` picks up leftovers at launch. The finished `.m4a` is copied into the workspace and linked through `editNote`. `AIGatekeeper.transcribe` (`PreviewAI/SpeechTranscription.swift`, Apple's `SpeechAnalyzer`) reads the finished file, and `RecordingTranscript` in `PreviewCore` writes the folded callout.
- **Text search on the whole Mac**: `WorkspaceContentSearchView` (`⌘O`, then `⌫`) asks `MacContentSearch` for files. Spotlight finds words in PDFs and books, and text files are read directly, because Spotlight leaves out some folders. `WorkspaceContentSearch` then finds the lines and pages, without OCR.
- **Slides**: `MarkdownSlides` splits a note and `MarkdownSlidesView` shows all slides on one page, one screen tall each, so math, diagrams and `EmbeddedPDFWebBridge` work as in the preview. `SlidesWindow` covers the screen and takes the keys before the page does.
- **PDF translation**: A `.translation` tab has no file. Its path is a `previewpp://translation/` address naming the original (`TranslationTab`), and `DocumentKind.isFile` is false for it and the graph. `PDFTranslation` translates the page being read and the next two, and `WorkspaceSessionController+Translation.swift` links its scrolling to the PDF when both are on screen. Only the side a person last moved leads. `scrollTogether` matches page tops and paragraph starts on both sides and interpolates between them, so the other side moves with every step. `TranslationPlaces` knows where the list drew them. Finished paragraphs are kept in `translation_cache`, keyed by a hash of the source text, its style, the languages, and the engine, with no file path. The table can be emptied at any time.
- **Markdown, text, and RTF translation**: These use the same tab, bar, and saved translations. `DocumentTranslation` splits the text into passages, translates the ones on screen first, and rebuilds the text with the rest untouched, so code, math, and `[[note links]]` stay as written. `DocumentTranslationView` shows it read-only in the views the originals use. `LinkedTexts` matches the starts of passages on both sides to scroll them together, and `WorkspaceSessionController+DocumentTranslation.swift` connects it to the original, whose edits are translated as they are typed. A passage that can't be translated keeps its original words and doesn't stop the others. Saving a note also points its links to headings at the translated headings.
- **Tabs between windows**: `AppCoordinator+TabTransfer.moveTab` is the only way a tab changes windows. `WorkspaceSessionController+TabTransfer` moves the tab with everything its session holds, and undo steps reach their session through `TabUndoOwner`, so history follows. `TabStripDragController+Windows` drives the drag outside the source window.
- **Floating document controls**: Documents fill the canvas from the tab strip to the bottom edge, and only `ToolbarGlassPill` capsules float over them (`PreviewCore/DocumentChrome.swift`). `WorkspaceWindowView` passes the covered height down as the `documentTopInset` environment value; each viewer rests its content below that line and scrolls underneath it. Do not put an opaque bar between the tab strip and a document.
- **Focus Mode**: `WorkspaceSessionController.hidesChrome` (full screen or `isFocusMode`, saved per workspace and group window) is what the layout and the side panes check. `FocusBarView` (`+FullScreen.swift`) lays the normal tab strip and pills over the document when the pointer reaches the top edge, so showing them never resizes it.

### `PreviewQuickLook` ([Sources/PreviewQuickLook/](Sources/PreviewQuickLook))
Finder's space-bar preview for Markdown and EPUB, a sandboxed app extension that depends only on `PreviewMarkdown` and `PreviewEPUB`. The system only grants it access to the selected file, and `PreviewViewController` picks the view:
- `MarkdownFilePreview`: the app's own renderer with math and diagrams, no workspace, no remote content, and labels in place of pictures.
- `EPUBFilePreview`: cover, title, author and the first real chapter. The sandbox can't run `/usr/bin/unzip`, so `EPUBArchive` reads single files straight from the archive and nothing is unpacked to disk. The reader still uses `EPUBExtractionCache`.
- Links that lead out of a preview are disarmed, because WebKit connects to a clicked link's website before the navigation policy can refuse it.
- `scripts/install.sh` assembles `Contents/PlugIns/PreviewQuickLook.appex` and signs from the inside out. Never sign the app with `--deep`: it strips the sandbox entitlement and macOS then refuses to load the extension.
- The only copy of the MathJax and Mermaid scripts ships inside the extension. `MarkdownResources` finds them there for the app too.

### `PreviewDockTile` ([Sources/PreviewDockTile/](Sources/PreviewDockTile))
The Dock icon's workspace menu while the app is closed (`NSDockTilePlugIn`). The Dock keeps it loaded in its own helper process, so it links no other module and only reads the library, with one query, when the menu opens. A click opens a `previewplusplus://open-workspace` link. While the app runs it returns nothing, and `PreviewAppDelegate.applicationDockMenu` provides the menu. `scripts/install.sh` assembles `Contents/PlugIns/PreviewDockTile.docktileplugin`. The Dock loads a new version only when it starts or the icon is added to it.

### `PreviewCLI` ([Sources/PreviewCLI/](Sources/PreviewCLI))
- `main.swift` parses `CLICommand` invocations, runs headless JSON commands via `DocumentCommands` (`list`, `search`, `read`, `ocr`, `annotations`), forwards window/workspace commands to the running `Preview++.app` via `PreviewApplication` and `CLICommandQueue`, and emits Zsh completions (`ZshCompletion.swift`).
- `DocumentCommands+Search.swift` searches files directly, without the app or an index. `DocumentCommands+Books.swift` opens the library read-only for EPUB highlights and never creates or migrates it.

---

## Key Architectural Patterns & Invariants

### 1. Unified Window & Session Model
Both standalone Solo windows (Finder double-click, `ppp <file>`, `⌘⇧N`) and full workspace/group windows share `WorkspaceSessionController` and `WorkspaceWindowView`. Solo windows auto-close cleanly when their last tab closes, while workspace and group windows persist tabs, `splitGroupID` clusters, zoom modes, layout state, and UI state to SQLite.

### 2. Apple-Native First, Bounded Custom Layers
Preview++ defaults to native Apple frameworks first and isolates custom layers only where native APIs have concrete gaps:
- `WorkspaceWindow` intercepts mouse events before SwiftUI so horizontal tab dragging runs at 60fps without SwiftUI gesture lag.
- `InteractivePDFView` manages PDFKit annotation tile/overlay invalidation and custom text-box/image-object interaction where `PDFAnnotation` rendering or manipulation falls short.
- `PDFRedaction` rasterizes marked regions into images via `CoreGraphics` so underlying text, annotations, and metadata are actually stripped.
- `SplitPaneLayoutCalculator` enforces 340 pt minimum pane widths cleanly across window resizes and split changes.
- `SQLiteDatabase` wraps `libsqlite3` directly with WAL journaling and batched statements without ORM overhead.

### 3. Persistence, File Safety & Security
- **On-disk paths**: Workspace state lives at `~/Library/Application Support/PreviewPlusPlus/preview_plusplus.sqlite` (SQLite WAL, schema **v22**), and per-workspace wikilink/attachment caches live under `~/Library/Application Support/PreviewPlusPlus/LinkIndex/`.
- **Forward-only migrations**: All schema changes in [WorkspaceStore+Migrations.swift](Sources/PreviewCore/Persistence/WorkspaceStore+Migrations.swift) must be idempotent (`addColumnIfMissing` / `CREATE TABLE IF NOT EXISTS`), bump `schema_version`, and have round-trip tests in `Tests/PreviewCoreTests/`.
- **Copy-never-move safety**: External file drops and PDF merges never move files out of their original locations; `WorkspaceScopeGate` enforces canonical path boundaries and `ForeignFileCacheService` caches external PDFs without mutating the workspace tree.
- **Pods**: A [WorkspacePod](Sources/PreviewCore/Models/WorkspacePod.swift) is a folder outside the workspace that the user chose to trust. `WorkspaceScopeGate` stays as strict as before. Only root-relative links that start with a Pod's name (`/Books/Dune.epub`), search, and the file tree look inside one. Markdown links and embeds in a Pod's files can't reach outside it, in any window, and dropping its files never moves them. A Pod belongs to one workspace, never overlaps it or another Pod, and keeps its name when its folder changes.
- **Disk-conflict protection**: `DocumentFileVersion` uses SHA-256 content digests plus `WorkspaceFileWatcher` write-echo suppression to prevent false reload prompts.
- **Offline CSP & AI kill-switch**: `MarkdownHTMLRenderer` blocks remote HTTP/HTTPS requests by default; `AIGatekeeper` strictly enforces `isAIEnabled` across all AI capabilities, and credentials belong solely in the macOS Keychain (`Security`).

### 4. Dual Project Sync (`Package.swift` + Xcode)
SwiftPM automatically discovers `.swift` files in library targets and `Sources/PreviewCLI/`. However, `PreviewPlusPlus.xcodeproj/project.pbxproj` manually lists files under `Sources/PreviewApp/`—any file added, renamed, or removed in `Sources/PreviewApp/` must be synced in `project.pbxproj`. The same goes for `Sources/PreviewQuickLook/` and `Sources/PreviewDockTile/`.

### 5. Test Suite & CI Parity
All 9 test targets live under `Tests/` (`PreviewQuickLookTests`, `PreviewTerminalTests`, `PreviewCoreTests`, `PreviewPDFTests`, `PreviewAppTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewIntegrationTests`). [BackgroundTestWindows](Tests/BackgroundTestWindows) keeps every test window beneath the wallpaper and stops tests from taking focus, so add it to any new test target that opens windows. CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs on `macos-26` and enforces:
1. `swift build -c release`
2. Text-box fault regression coverage in [PDFTextBoxControllerTests.swift](Tests/PreviewPDFTests/PDFTextBoxControllerTests.swift) (`func test_fault_<id>_*` for `1 2 3 4 5 6 7 8 9a 9b 9c 9d 9e`)
3. Full `swift test`

---

## Related Documents
- [README.md](README.md) — Features, installation, CLI usage, and keyboard shortcut reference
- [AGENTS.md](AGENTS.md) — Engineering principles, native-first workflow, and regression checklist
- [CONTRIBUTING.md](CONTRIBUTING.md) — Contributor guidelines, spec-driven AI workflow, and PR requirements
