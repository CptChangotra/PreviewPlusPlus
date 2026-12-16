# Preview++ Architecture

**Preview++** (`v1.2.2`) is a native **macOS 26.0+ (Tahoe)** PDF annotator, Markdown/LaTeX workspace, EPUB reader, image viewer, and `ppp` CLI built as a **Swift 6.2** package ([Package.swift](Package.swift), `PreviewPlusPlusKit`) with **zero third-party Swift package dependencies**.

The architecture enforces strict dependency boundaries:
- **6 library targets** (`PreviewCore`, `PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, `PreviewAI`)
- **2 executable targets** (`Preview++` from `Sources/PreviewApp/`, `ppp` from `Sources/PreviewCLI/`)
- **7 test targets** (`PreviewCoreTests`, `PreviewPDFTests`, `PreviewAppTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewIntegrationTests`)

Feature libraries (`PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, `PreviewAI`) depend **only** on `PreviewCore` and native Apple frameworks—never on one another. `PreviewApp` composes all feature modules into the macOS Liquid Glass shell, and `PreviewCLI` composes `PreviewCore`, `PreviewPDF`, and `PreviewEPUB` for headless document commands and app control.

---

## Package Dependency Graph

```mermaid
flowchart TD
    App["PreviewApp (Preview++ SwiftUI + AppKit Shell)"]
    CLI["PreviewCLI (ppp CLI Binary)"]
    Core["PreviewCore (Models, SQLite3 v12, FSEvents, Vision OCR, LinkIndex, Graph, Layout)"]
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
    participant Store as PreviewCore (WorkspaceStore SQLite WAL v12)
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
- **SQLite WAL Persistence**: [SQLiteDatabase.swift](Sources/PreviewCore/SQLiteDatabase.swift) (thread-safe C `sqlite3` wrapper with WAL journaling and batched statements) and [WorkspaceStore.swift](Sources/PreviewCore/WorkspaceStore.swift) + `Persistence/WorkspaceStore+{Migrations,Workspaces,Groups,Tabs,UIState,Settings}.swift` managing schema **v12** across 16 tables (`schema_version`, `workspaces`, `workspace_tabs`, `workspace_ui_state`, `document_tags`, `signatures`, `app_settings`, `workspace_split_panes`, `workspace_expanded_folders`, `workspace_groups`, `group_files`, `group_tabs`, `group_split_panes`, `group_ui_state`, `group_document_tags`, `workspace_external_files`).
- **File Safety & Live Sync**: `FileSystemService` (+ `+Attachments`, `+Search`), `FileOperationsService`, [WorkspaceScopeGate.swift](Sources/PreviewCore/WorkspaceScopeGate.swift) (canonical symlink-resolved workspace boundary checks), [ForeignFileCacheService.swift](Sources/PreviewCore/ForeignFileCacheService.swift) (copy-never-move foreign file cache), [DocumentFileVersion.swift](Sources/PreviewCore/DocumentFileVersion.swift) (SHA-256 disk-conflict checks), and [WorkspaceFileWatcher.swift](Sources/PreviewCore/WorkspaceFileWatcher.swift) (`FSEvents` live directory monitoring with write-echo suppression).
- **Linking, Graph, Search, OCR & Previews**: `WorkspaceLinkIndex` + `WorkspaceLinks/{WorkspaceLinkParser,WorkspaceLinkResolver}`, `GraphLayoutEngine`, `DocumentSearch`, `DocumentTextRecognition` (on-device Apple Vision `VNRecognizeTextRequest` OCR), `FileHoverPreview` (pluggable live preview renderers), `ImagePasteboardReader`, and `DocumentClickMonitor`.
- **Pure Calculators & CLI IPC**: `SplitPaneLayoutCalculator`, `AutoFitCalculator`, `WindowPlacementCalculator`, `NavigationHistoryStack`, and `CLICommand` (`CLICommandQueue`).

### `PreviewPDF` ([Sources/PreviewPDF/](Sources/PreviewPDF))
Native PDF editing, annotation, composition, and redaction engine built on `PDFKit` and `CoreGraphics`:
- **Document Engine**: [PDFDocumentEngine.swift](Sources/PreviewPDF/PDFDocumentEngine.swift) + `DocumentEngine/{PDFAnnotationTypes,PDFDocumentEngine+Annotations,PDFDocumentEngine+Embedding,PDFDocumentEngine+Pages,PDFThumbnailCache}.swift`.
- **Canvas & Interaction**: [PDFCanvasView.swift](Sources/PreviewPDF/PDFCanvasView.swift) + `PDFCanvas/` (`InteractivePDFView` + `+AnnotationInput`, `+Eraser`, `+ImageObjects`, `+PointerPreview`, `+TextBoxes`; `PDFCanvasCoordinator` + `+Search`, `+Zoom`; `PDFInteractionMode`, `PDFPageOverlayView`, `PDFStickyNoteEditor`, `PDFTextBoxResizeGrip`, `PDFZoomLayout`).
- **Editing, Objects & Redaction**: `TextBoxController`, `TextBoxEditorView`, `TextBoxColorMath` (delta-E contrast/conflict avoidance), `ImageObjectController` (move, resize, rotate, non-destructive crop, stamp appearance-stream persistence), `PDFInkEraser`, [PDFRedaction.swift](Sources/PreviewPDF/PDFRedaction.swift) (CoreGraphics pixel rasterization stripping underlying text, annotations, and metadata), and `SignaturePadView`.

### `PreviewMarkdown` ([Sources/PreviewMarkdown/](Sources/PreviewMarkdown))
Distraction-free Markdown + LaTeX editor and offline WebKit preview renderer:
- **Editor & Highlighting**: `Editor/{MarkdownEditorController,MarkdownEditorCoordinator,MarkdownEditorView,MarkdownNSTextView}.swift`, `MarkdownAutocompleteEngine` (`[[` wikilinks, `/` slash commands, task lists, formatting), `MarkdownSyntaxHighlighter`, and `CodeSyntaxHighlighter` (Ayu MiDas palette).
- **Offline HTML/WebKit Rendering**: [MarkdownHTMLRenderer.swift](Sources/PreviewMarkdown/MarkdownHTMLRenderer.swift) + `Rendering/{MarkdownHTMLRenderContext,MarkdownHTMLRenderer+Document,MarkdownHTMLRenderer+Blocks,MarkdownHTMLRenderer+Inline}.swift` + `Preview/{MarkdownWebPreviewView,OffscreenWebViewLoadDelegate}.swift`.
- **Offline Math & Diagrams**: `MathJaxPreview` (`mathjax-tex-svg.js`) and `MermaidPreview` (`mermaid.min.js`) under `Sources/PreviewMarkdown/Resources/`, rendered under a strict offline Content Security Policy that blocks remote HTTP/HTTPS loads by default.
- **Media, Embedded PDFs & Conversion**: `MarkdownLocalImages`, `MarkdownImageCache`, `InlineMarkdownImageView`, `EmbeddedPDF`, `EmbeddedPDFWebBridge`, `MarkdownCodeCopy`, `MarkdownPDFConversion`, and `MarkdownWorkspaceView`.

### `PreviewEPUB` ([Sources/PreviewEPUB/](Sources/PreviewEPUB))
- `EPUBDocumentEngine`, `EPUBPackageParsers` (OPF spine/metadata), `EPUBTableOfContentsParsers`, `EPUBChapterText`, `EPUBExtractionCache`, and `EPUBReaderView` (WebKit chapter reader).

### `PreviewImage` ([Sources/PreviewImage/](Sources/PreviewImage))
- `ImageDocumentLoader`, `ImageViewerView` (auto-fit & rotation), and `SelectableImageView`.

### `PreviewAI` ([Sources/PreviewAI/](Sources/PreviewAI))
- [PreviewAI.swift](Sources/PreviewAI/PreviewAI.swift) defines `AIGatekeeper` (`isAIEnabled` global kill-switch), `AIProviderConfig`, `LLMProviderKind`, `MarkitdownConversionProvider`, and `LLMAssistanceProvider`.

### `PreviewApp` ([Sources/PreviewApp/](Sources/PreviewApp))
macOS 26 Liquid Glass desktop shell composing all feature packages:
- **App Entry & Global Coordination**: [PreviewPlusPlusApp.swift](Sources/PreviewApp/PreviewPlusPlusApp.swift) (`PreviewAppDelegate` handling Finder open, Services, `previewplusplus://` deep links, dynamic Light/Dark app icon, and registering live Markdown hover previews via `FileHoverPreview`), [PreviewCommands.swift](Sources/PreviewApp/PreviewCommands.swift), [AppCoordinator.swift](Sources/PreviewApp/AppCoordinator.swift) + `AppCoordination/AppCoordinator+{Commands,DeepLinks,FileOpening,Restore,Settings,Windows,Workspaces}.swift`, and [WorkspaceWindow.swift](Sources/PreviewApp/AppCoordination/WorkspaceWindow.swift).
- **Per-Window Session Orchestrator**: `WorkspaceSession/WorkspaceSessionController.swift` decomposed into 21 `+Feature.swift` extensions (`+DocumentDisplay`, `+DocumentExport`, `+Documents`, `+DocumentSaving`, `+FileOps`, `+Markdown`, `+MarkdownLinks`, `+Navigation`, `+PDFAnnotations`, `+PDFPages`, `+PDFRedaction`, `+PDFText`, `+Search`, `+Sidebar`, `+SplitPanes`, `+Startup`, `+Tabs`, `+Tags`, `+Undo`, `+WindowState`, `+Workspaces`).
- **Liquid Glass Islands & Views** (`Views/`): `WorkspaceWindowView.swift` + `WorkspaceWindow/` (`WorkspacePaneDividers`, `WorkspaceWindowComponents`, `+Documents`, `+Find`, `+FullScreen`, `+Layout`, `+Startup`), `LeftSidebarView` + `Sidebar/` (`SidebarFileTreeRows`, `NotesAndHighlightsSpaceView`, `PDFPagesGridSpaceView`, `TableOfSectionsSpaceView`, `VerticalTabsSpaceView`, `SidebarDropTargets`), `TopTabBarView` + `Tabs/` + `TabStripDragController`, `RightInspectorView`, `TextBoxInspector` / `TextBoxPreferences` / `TextBoxSettingsView`, `WorkspaceGraphView` + `Graph/{WorkspaceGraphController,WorkspaceGraphInputOverlay}.swift`, `QuickOpenAddressBar`, `WorkspaceContentSearchView`, `NavigationPillView`, `TabSwitcherOverlayView`, `WindowChromeConfigurator`, and `SettingsView`.

### `PreviewCLI` ([Sources/PreviewCLI/](Sources/PreviewCLI))
- `main.swift` parses `CLICommand` invocations, runs headless JSON commands via `DocumentCommands` (`list`, `read`, `ocr`, `annotations`), forwards window/workspace commands to the running `Preview++.app` via `PreviewApplication` and `CLICommandQueue`, and emits Zsh completions (`ZshCompletion.swift`).

---

## Key Architectural Patterns & Invariants

### 1. Unified Window & Session Model
Both standalone independent windows (Finder double-click, `ppp <file>`, `⌘⇧N`) and full workspace/group windows share `WorkspaceSessionController` and `WorkspaceWindowView`. Independent windows auto-close cleanly when their last tab closes, while workspace and group windows persist tabs, `splitGroupID` clusters, zoom modes, layout state, and UI state to SQLite.

### 2. Apple-Native First, Bounded Custom Layers
Preview++ defaults to native Apple frameworks first and isolates custom layers only where native APIs have concrete gaps:
- `WorkspaceWindow` intercepts mouse events before SwiftUI so horizontal tab dragging runs at 60fps without SwiftUI gesture lag.
- `InteractivePDFView` manages PDFKit annotation tile/overlay invalidation and custom text-box/image-object interaction where `PDFAnnotation` rendering or manipulation falls short.
- `PDFRedaction` rasterizes marked regions into images via `CoreGraphics` so underlying text, annotations, and metadata are actually stripped.
- `SplitPaneLayoutCalculator` enforces 340 pt minimum pane widths cleanly across window resizes and split changes.
- `SQLiteDatabase` wraps `libsqlite3` directly with WAL journaling and batched statements without ORM overhead.

### 3. Persistence, File Safety & Security
- **On-disk paths**: Workspace state lives at `~/Library/Application Support/PreviewPlusPlus/preview_plusplus.sqlite` (SQLite WAL, schema **v12**), and per-workspace wikilink/attachment caches live under `~/Library/Application Support/PreviewPlusPlus/LinkIndex/`.
- **Forward-only migrations**: All schema changes in [WorkspaceStore+Migrations.swift](Sources/PreviewCore/Persistence/WorkspaceStore+Migrations.swift) must be idempotent (`addColumnIfMissing` / `CREATE TABLE IF NOT EXISTS`), bump `schema_version`, and have round-trip tests in `Tests/PreviewCoreTests/`.
- **Copy-never-move safety**: External file drops and PDF merges never move files out of their original locations; `WorkspaceScopeGate` enforces canonical path boundaries and `ForeignFileCacheService` caches external PDFs without mutating the workspace tree.
- **Disk-conflict protection**: `DocumentFileVersion` uses SHA-256 content digests plus `WorkspaceFileWatcher` write-echo suppression to prevent false reload prompts.
- **Offline CSP & AI kill-switch**: `MarkdownHTMLRenderer` blocks remote HTTP/HTTPS requests by default; `AIGatekeeper` strictly enforces `isAIEnabled` across all AI capabilities, and credentials belong solely in the macOS Keychain (`Security`).

### 4. Dual Project Sync (`Package.swift` + Xcode)
SwiftPM automatically discovers `.swift` files in library targets and `Sources/PreviewCLI/`. However, `PreviewPlusPlus.xcodeproj/project.pbxproj` manually lists files under `Sources/PreviewApp/`—any file added, renamed, or removed in `Sources/PreviewApp/` must be synced in `project.pbxproj`.

### 5. Test Suite & CI Parity
All 7 test targets live under `Tests/` (`PreviewCoreTests`, `PreviewPDFTests`, `PreviewAppTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewIntegrationTests`). CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs on `macos-26` and enforces:
1. `swift build -c release`
2. Text-box fault regression coverage in [PDFTextBoxControllerTests.swift](Tests/PreviewPDFTests/PDFTextBoxControllerTests.swift) (`func test_fault_<id>_*` for `1 2 3 4 5 6 7 8 9a 9b 9c 9d 9e`)
3. Full `swift test`

---

## Related Documents
- [README.md](README.md) — Features, installation, CLI usage, and keyboard shortcut reference
- [AGENTS.md](AGENTS.md) — Engineering principles, native-first workflow, and regression checklist
- [CONTRIBUTING.md](CONTRIBUTING.md) — Contributor guidelines, spec-driven AI workflow, and PR requirements
