# Preview++

What if Apple Preview and Obsidian had a native macOS 26 kid together? **Preview++**  
A fast, native, beautiful liquid glass PDF annotator, Markdown/LaTeX workspace, EPUB reader, and image viewer — built natively in **Swift 6, SwiftUI, AppKit, PDFKit, and WebKit**.  
Read lecture slides on the left, write `.md` / LaTeX / Mermaid notes on the right, inside three floating Liquid Glass islands that feel right at home on macOS Tahoe.

[![CI](https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml/badge.svg)](https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-lightgrey)
![Swift 6](https://img.shields.io/badge/Swift-6.2-orange)

## Why

**Apple Preview** handles PDFs quickly, but stops there — no Markdown/LaTeX notes, no split study panes, and no persistent workspaces. **Obsidian** excels at Markdown vaults, but ships ~525 MiB of Electron overhead, forces vault setup just to open a file, and treats PDFs and EPUBs as second-class viewers.

**Preview++** does what neither tool can do alone, and runs **better, lighter, and faster** than juggling both:
- **True side-by-side PDF + Markdown workflows**: Highlight, ink, sign, redact, insert pages, and drag annotations on PDFs right next to live LaTeX, offline Mermaid diagrams, EPUBs, and images in persistent split panes.
- **Instant standalone windows *or* workspaces**: Open any file directly from Finder with zero vault setup, or switch between numbered workspaces and persistent file groups saved in SQLite.
- **Native speed, fraction of the footprint**: Pure Swift 6, AppKit, PDFKit, and WebKit (~27 MiB universal app, ~344 ms cold PDF launch, ~227 MiB RSS — faster to open a PDF than Preview itself and under half the memory of an idle Obsidian vault), wrapped in a native macOS 26 interface.

---

<table>
  <tr>
    <td align="center" width="50%">
      <img src="resources/readme/workspace_view.png" alt="Workspace & PDF Study View" width="100%" /><br />
      <sub><strong>Workspace View</strong> — Numbered workspaces, file &amp; status filters, PDF reader, and right tools inspector</sub>
    </td>
    <td align="center" width="50%">
      <img src="resources/readme/pdf_viewer.png" alt="Independent Window & PDF Annotation" width="100%" /><br />
      <sub><strong>Independent PDF Viewer</strong> — Standalone window with Table of Sections, freehand ink, and markup tools</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="resources/readme/md_viewer.png" alt="Markdown Split Editor & Live LaTeX Preview" width="100%" /><br />
      <sub><strong>Markdown &amp; Live LaTeX Preview</strong> — Syntax highlighting alongside native WebKit math &amp; GFM rendering</sub>
    </td>
    <td align="center" width="50%">
      <img src="resources/readme/split_pane.png" alt="Side-by-Side Split Panes & Subdivided Tabs" width="100%" /><br />
      <sub><strong>Dynamic Split Panes</strong> — Subdivided split tabs in the title bar, draggable dividers, and side-by-side notes</sub>
    </td>
  </tr>
</table>

---


## Preview++ vs. Preview vs. Obsidian

| Capability / Metric | Preview++ | Apple Preview | Obsidian |
| :--- | :---: | :---: | :---: |
| Annotate, edit, sign & redact PDFs | ✅ | ✅ | ❌ |
| Native Markdown, LaTeX & offline Mermaid editor | ✅ | ❌ | ✅ |
| Edit & annotate PDFs side-by-side with Markdown notes | ✅ | ❌ | ❌ |
| Built-in EPUB reader & image viewer | ✅ | ❌ | ❌ |
| Instant independent windows (zero vault setup) | ✅ | ✅ | ❌ |
| Persistent PDF & file groups (saved across restarts) | ✅ | ❌ | ✅ |
| Numbered workspaces & split-pane layouts | ✅ | ❌ | ❌ |
| Native Swift 6 macOS app (no Electron) | ✅ | ✅ | ❌ |
| Native macOS 26 Liquid Glass & Light/Dark sync | ✅ | ✅ | ❌ |
| Free & open source (MIT) | ✅ | ❌ | ❌ |
| App bundle size (`du -sk`) | ~27 MiB univ. | ~7.6 MiB | ~525 MiB |
| Cold open PDF to window (3-run median) | **~344 ms** | ~457 ms | vault required |
| Resident memory (RSS) | ~227 MiB | ~190 MiB | ~513 MiB (idle vault) |

Measured on one Apple Silicon test Mac (`du -sk` excludes shared frameworks and user data; cold launch times `NSWorkspace.open` to first visible `CGWindow` layer-0 frame across 3 runs; Obsidian renders its empty Electron shell frame before vault JS finishes loading).




## Raycast & Tinycast extension

Save time opening up your Workspaces and vaults using The [Preview++ launcher extension](https://github.com/CptChangotra/raycast-previewplusplus).  
Searches and opens saved workspaces and groups on both **Raycast** and **Tinycast**.  
Automatically detects the Workspaces and Groups. Plug & Play!  
Raycast: you can clone [this repo](https://github.com/CptChangotra/raycast-previewplusplus) and import it in Raycast (**Import Extension**) as a dev extension. *Once the PR is merged, you could simply search the Extension and install it from Raycast Store itself*  
Tinycast: clone [this repo](https://github.com/CptChangotra/raycast-previewplusplus)'s **tinycast branch** and choose import form folder in tinycast's extensions panel. Simply choose the repo root and you're done.

## Status

Requires **macOS 26.0 (Tahoe)** or newer. Release archives support Apple Silicon & Intel (Universal). Ad-hoc signed, not notarized.

I don't wanna pay €100 to Apple yet — will do it if the project gains traction.  
See [Install](#install).



## Install

### Option 1: Homebrew Tap (Recommended)

Make sure you have Homebrew installed on your machine with the following command:
```zsh
brew --version
```
If it isn't, run this command and follow instructions:
```zsh
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Requires **macOS 26.0 (Tahoe)** or newer (Apple Silicon & Intel Universal):

```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew install --cask cptchangotra/tap/previewplusplus
```

Or add the tap first:

```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew tap cptchangotra/tap
brew install --cask previewplusplus
```

> Preview++ is ad-hoc signed. The Cask automatically clears `com.apple.quarantine` during `postflight`, installs `/Applications/Preview++.app`, links the `ppp` CLI tool, and registers **Services → Open in Preview++** in Finder.

### Option 2: Build & Install from Source
Requires Xcode with the macOS 26 SDK (Swift 6.2+ toolchain):

```zsh
./scripts/install.sh
```

To build a universal release archive and update `Casks/previewplusplus.rb` + `dist/homebrew-tap/`:

```zsh
./scripts/release.sh <version> --universal
```

### Option 3: Run from Xcode

```zsh
open PreviewPlusPlus.xcodeproj
```

Select the **PreviewPlusPlus** scheme and press `⌘R`.

---


## Features

### Independent Windows First, Optional Workspaces
- **Finder & Independent Windows**: Double-clicking a file in Finder — or right-clicking any PDF / `.md` file → **Services → Open in Preview++** — opens it cleanly in its own independent window without forcing you into a workspace.
- **5-Second Startup Switcher**: Launching Preview++ or pressing `⌘N` opens a foremost blurred countdown overlay listing your numbered workspaces and independent groups — pick one immediately, wait 5 seconds to resume your last workspace, or press `Esc` / **Stay Independent** (`⌘⇧N` skips straight to an independent window).
- **Nested Workspace & Group Switcher**: Numbered workspace pill (`1`, `2`, …) in the Left Island header with hover/chevron expansion showing nested groups underneath each workspace, plus independent groups (`Workspace >> Group`) and SQLite persistence.
- **Combined Navigation History & Zoom Pill**: Floating glass pill below the tab strip tracks tab switches, PDF page jumps, and EPUB chapters (`⌘←` / `⌘→`, German keyboard `⌘ö` / `⌘ä`), alongside quick zoom controls (`Fit`, `100%`, `In`, `Out`, `Fit Width`, `Fit Height`).
- **Persistent Split Tabs**: Use `⌘\` or the tab context menu to pair open documents. Selecting another tab opens it full-width. Click either split tab to return to the saved layout. Right-click a tab to add it to a split, swap it into a pane, or separate a split. Narrow windows park panes that cannot fit at the `340 pt` minimum width.
- **Reorder Tabs**: Click and drag a tab in the tab strip or vertical tab list. Drag a split tab within its group to reorder panes, or drag it to another tab to move the whole group.
- **Quick Open**: Press `⌘T` or click `+` to open a file in a new tab. Press `⌫` on an empty query to switch search scopes. **Settings → Search** controls which file types appear in results.

### PDF Viewer & Persistent Editor
- **Redaction**: Choose **PDF Tools → Mark Redaction**, drag over sensitive content, then choose **Export Redacted Copy**. The export replaces marked pixels and writes a new image-only PDF. The original stays intact. The copy drops selectable text, annotations, and original metadata on every page.
- **Persistent Tools (`Esc` to Exit)**: Arm **Highlight**, **Underline**, **Strikethrough**, **Sticky Note**, **Text Box**, **Freehand Ink**, or **Signature** once and annotate continuously until you press `Esc`.
- **Live Color Cycling (`⌥↑` / `⌥↓`)**: Cycle annotation colors (`Yellow`, `Green`, `Blue`, `Pink`, or Text Box colors) directly from the keyboard while a tool is armed, reflected immediately on the cursor badge and HUD pill.
- **Compose & Edit**:
  - Inline Text Box styling mini-pane (font family, size, bold/italic, alignment, color, paper card fill)
  - Draw & save trackpad/mouse signatures and stamp them onto pages
  - Drag and drop (or pick) images directly onto PDF pages
  - Insert **Blank**, **Ruled**, or **Grid** study pages, **Slide In** pages from another PDF, **Merge** PDFs, rotate/delete pages, search (`⌘F`), and save atomically.

### Markdown Notes, EPUB & Image Viewer
- **Image attachments**: Drop images into a Markdown editor to copy them into the workspace’s `Attachments` folder and insert image links. Local and remote image links display inline in Split and Preview.
- **Mermaid diagrams**: Add a fenced `mermaid` block in a note. Diagrams render offline in Split, Preview, and PDF export. The bundled [Mermaid runtime](https://mermaid.js.org/) is distributed under its [MIT license](Sources/PreviewMarkdown/Resources/Mermaid-LICENSE.txt).
- **Live Markdown Editor**: Obsidian-inspired syntax highlighting (`NSTextView`) for headings, highlights (`==text==`), tags, LaTeX math, callouts, footnotes, and wikilinks (`[[`), plus slash commands (`/h1`–`/hr`), smart list/checklist continuation, auto-format (`⌘⇧F`), and **Edit / Split / WebKit Preview** + **Export as PDF** (`⌘⇧E`).
- **EPUB Reader & Image Viewer**: Built-in EPUB reader with ordered spine/chapter navigation, plus PNG, JPEG, HEIC, TIFF, GIF, and WebP viewing with zoom and rotation.
- **Workflow Tags, CLI & AI Kill-Switch**: Per-workspace `todo` / `doing` / `done` status tags, automatic macOS permission prompts when folders require access, live System Light/Dark Mode Dock icon sync, full `ppp` CLI control, and a dedicated **AI Off / On** kill-switch.

---


## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` | New Window (with 5s workspace switcher) |
| `⌘⇧N` | New Independent Window (or Sticky Note in PDF) |
| `⌘⌥N` | New Document (`.md` or `.pdf`) |
| `⌘O` | Open File |
| `⌘⇧O` | Open Workspace Folder |
| `⌘T` | Quick Open in New Tab (`⌫` for Mac-wide search) |
| `⌘W` / `⌘⇧T` | Close Active Tab / Restore Closed Tab or Session |
| `⌘←` / `⌘→` (`⌘ö` / `⌘ä`) | Navigate Back / Forward (tab + in-document history) |
| `⌘S` / `⌘⇧S` | Save / Save As |
| `⌘P` / `⌘⇧E` | Print / Export Markdown as PDF |
| `⌘+` / `⌘-` / `⌘0` / `⌘⌥0` | Zoom In / Out / Actual Size (100%) / Zoom to Fit |
| `⌘B` / `⌘⌥B` | Toggle Left Island / Right Inspector Island |
| `⌘\` / `⌘⇧\` | Split Pane / Close Focused Pane |
| `⌘⇧H` / `⌘⇧U` / `⌘⇧X` | Highlight / Underline / Strikethrough |
| `⌘⇧T` / `⌘⇧D` / `⌘⌥G` | Text Box / Freehand Ink / Sign PDF |
| `⌥↑` / `⌥↓` | Cycle Active Annotation Color |
| `Esc` | Deselect Annotation Tool / Stay Independent |

---

## `ppp` CLI

`ppp` is bundled inside `Preview++.app` and symlinked on install:

```zsh
ppp                                     # Open Preview++
ppp notes.md paper.pdf                  # Open files
ppp a.pdf b.md -g                       # Open as an independent group
ppp a.pdf b.md -g -StudySpace           # Open as a group inside a workspace
ppp . -w                                # Open current directory as a persistent workspace
ppp . -w -t                             # Open directory as a temporary workspace
ppp -n md LectureNotes                  # Create a new Markdown note here
ppp -n pdf Scratchpad                   # Create a new PDF here
```

---

## Architecture

Preview++ is organized as modular Swift Package targets with strict dependency boundaries:

```text
Sources/
├── PreviewCore/       # Models, FileSystemService, SplitPaneLayoutCalculator, SQLiteStore, CLICommand
├── PreviewPDF/        # PDFKit + CoreGraphics viewer, persistent annotation canvas & signature pad
├── PreviewMarkdown/   # NSTextView syntax highlighter, autocomplete/formatter & WKWebView preview
├── PreviewEPUB/       # Native EPUB container parser & chapter reader
├── PreviewImage/      # Native image loader & viewer
├── PreviewAI/         # AIGatekeeper & provider protocols
├── PreviewApp/        # SwiftUI + AppKit multi-window shell, menus, Finder Services & icon sync
└── PreviewCLI/        # `ppp` terminal companion binary
```

---

## Testing

Run all unit, integration, and stress suites:

```zsh
swift test
```

> If `xcode-select` points to Command Line Tools instead of Xcode, run:
> `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`

Test targets under `Tests/`:
- `PreviewCoreTests`: SQLite persistence, workspace/tab/group state, CLI parser, permission-denied detection, tags, and split-pane layout clamping.
- `PreviewPDFTests`: Page creation/rotation/deletion, PDF merge & slide-in pages, markup colors, image/signature embedding, and annotations.
- `PreviewMarkdownTests`: HTML rendering, syntax highlighting, slash/wikilink autocomplete, and formatting undo/redo.
- `PreviewEPUBTests`: EPUB archive parsing and spine ordering.
- `PreviewAITests`: Global AI kill-switch enforcement.
- `PreviewIntegrationTests`: Multi-workspace student workflows and multi-file PDF batch performance checks.

---

## Contributing

Contributions, bug reports, and pull requests are welcome.
