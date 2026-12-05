# Preview++

A native, minimalist macOS document workspace built for power users and university students. Designed to feel calm on the eyes, fast on battery and memory, and free of external dependencies.

Built with **Swift 6**, **SwiftUI**, **AppKit**, **PDFKit**, **WebKit**, and **SQLite3** — targeting **macOS 15.0 (Sequoia)** and newer.

---

## Features

### Workspaces, Tabs & Dynamic Split Panes
- **Colored Workspaces & Multi-Window**: Organize courses or projects into color-coded workspaces, switch inline or open separate workspaces in independent windows.
- **Session Persistence**: SQLite-backed persistence restores your open tabs, active PDF page, zoom scale, split-pane layout, sidebar visibility, and workflow tags right where you left off.
- **Dynamic Split Panes**: View and work across multiple PDFs, Markdown notes, or images side-by-side. Enforces a **340 pt minimum pane width**, dynamically fits as many panes as your current window width allows, preserves custom dragged ratios, and parks overflow panes automatically when resizing narrower.

### PDF Viewer & Editor
- **Annotate**: Highlight, underline, strikethrough, sticky notes, text boxes, freehand ink strokes, and full-document search.
- **Compose & Edit**:
  - Drag and drop (or pick) images directly onto PDF pages
  - Draw and save signatures via trackpad/mouse and sign PDFs
  - Insert **Blank**, **Ruled**, or **Grid** study pages
  - **Slide in** selected pages from another PDF into the active document
  - **Merge** PDFs, rotate pages, delete pages, and save atomically

### Markdown Writing & WebKit Preview
- **Live Syntax Highlighting**: Low-contrast, appearance-adaptive styling in a native `NSTextView`.
- **Smart Autocomplete & Continuation**:
  - Slash commands (`/h1`, `/h2`, `/h3`, `/todo`, `/bullet`, `/code`, `/quote`, `/table`, `/hr`)
  - Workspace file wikilinks (`[[`) and checklist completions (`- [`)
  - Automatic list/checklist/blockquote continuation on Enter and inline delimiter pairing (`*`, `` ` ``, `[`, `(`, `$`)
- **Auto-Format & View Modes**: One-click document formatting plus **Edit**, **Split**, and native **WKWebView Preview** modes (with GFM tables, task lists, code blocks, and light/dark system themes).

### Organization, Images & AI Controls
- **Workflow Tags**: Tag documents per workspace as `todo`, `doing`, or `done` and filter the folder tree by status.
- **Image Viewer**: Open PNG, JPEG, HEIC, TIFF, GIF, and WebP images with zoom, rotation, and resolution/size readout.
- **Global AI Kill-Switch**: A dedicated **AI Off / AI On** button (and menu command) disables all AI capabilities with zero background tasks or network calls.

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd + B` | Toggle left folder & tag sidebar |
| `Cmd + Opt + B` | Toggle right tools inspector |
| `Cmd + \` | Split active pane (if window width fits) |
| `Cmd + Shift + \` | Close focused split pane |
| `Cmd + N` | New document popup (`.md` or `.pdf`) |
| `Cmd + O` | Open file |
| `Cmd + Shift + O` | Select workspace vault folder |
| `Cmd + S` | Save active PDF or Markdown note |
| `Cmd + W` | Close active tab |

---

## Architecture

Preview++ is structured as isolated Swift Package modules with strict dependency boundaries:

```text
Sources/
├── PreviewCore/       # Models, FileSystemService, SplitPaneLayoutCalculator, SQLiteDatabase, WorkspaceStore
├── PreviewPDF/        # PDFKit + CoreGraphics viewer/editor engine & signature pad
├── PreviewMarkdown/   # NSTextView syntax highlighter, autocomplete/formatter & WKWebView preview
├── PreviewImage/      # Native image loader & viewer
├── PreviewAI/         # AIGatekeeper & Phase 2/3 provider protocols
└── PreviewApp/        # SwiftUI macOS multi-window shell & Views
```

---

## Install & Run

### Requirements
- macOS 15.0 (Sequoia) or newer

### Option 1: Install via Homebrew Tap (Recommended for Users)

```zsh
brew install --cask cptchangotra/tap/previewplusplus
```

Or add the tap first:

```zsh
brew tap cptchangotra/tap
brew install --cask previewplusplus
```

> Preview++ is unsigned (ad-hoc signed). The Cask automatically clears macOS Gatekeeper quarantine attributes (`com.apple.quarantine`) in `postflight`, links the `ppp` CLI tool, and registers the **Services → Open in Preview++** Finder context action for PDF and Markdown files.

### Option 2: Build & Install from Source

Requires Xcode (or Swift 6.0+ toolchain):

```zsh
./scripts/install.sh
```

This compiles `Preview++` and `ppp` in Release mode, bundles `build/Preview++.app`, installs it to `/Applications/Preview++.app` (or `~/Applications/Preview++.app` if `/Applications` is not writable), symlinks `ppp`, refreshes LaunchServices & Finder Services, and launches it.

To build a distributable GitHub Release `.zip` + Homebrew Cask (`v0.1.0`):

```zsh
./scripts/release.sh 0.1.0 --universal
```

### Option 3: Run from Xcode

```zsh
open PreviewPlusPlus.xcodeproj
```

Select the **PreviewPlusPlus** scheme and press **`Cmd + R`**.

---

## Testing

Run the full unit, integration, and stress test suite:

```zsh
swift test
```

> If `xcode-select` points to Command Line Tools instead of Xcode, run with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.

Test suites under `Tests/`:
- `PreviewCoreTests`: SQLite v1/v2 persistence, workspace & tab restoration, per-workspace tags, folder scanning, and split-pane layout/clamping math.
- `PreviewPDFTests`: Page creation/rotation/deletion, PDF merge & slide-in pages, annotations, and image/signature embedding.
- `PreviewMarkdownTests`: HTML rendering, syntax tokenization, autocomplete/continuation, and auto-formatting.
- `PreviewAITests`: Global AI kill-switch enforcement.
- `PreviewIntegrationTests`: Multi-workspace student workflow and multi-file / 40-page PDF batch stress checks.

---

## Roadmap

- **Phase 1 (Current Foundation)**: Native workspace/tab/split-pane shell, PDF viewer & editor, Markdown editor & WebKit preview, image viewer, workflow tags, and AI kill-switch.
- **Phase 2**: Integrate Microsoft's Markitdown MCP behind `MarkitdownConversionProvider`.
- **Phase 3**: Optional API key or local CLI LLM integration behind `LLMAssistanceProvider` for PDF and note assistance.

---

## Contributing

Preview++ is an open-source project built to make studying and document workflows calmer and faster for students. Contributions, bug reports, and pull requests are welcome.
