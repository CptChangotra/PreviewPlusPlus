<p align="center">
  <img src="resources/icon/dark/AppIcon-dark.iconset/icon_128x128@2x.png" alt="Preview++ dark-mode app icon" width="128" height="128" />
</p>

<h1 align="center">Preview++</h1>

<p align="center">
  What if Apple Preview and Obsidian had a kid together? <strong>Preview++</strong><br />
  Built in <strong>Swift 6</strong> and fully <strong>native</strong>.<br />
  Native PDF annotator, Markdown/LaTeX workspace, EPUB reader, and image viewer</strong>.<br />
  Annotate lecture slides on the left, write <code>.md</code> / LaTeX / Mermaid notes on the right - <strong>no context/app switching!</strong><br />
  Preview++ knows the multiple courses you do and remembers what files you work with - <strong>time saver!</strong><br />
  Techie and love <strong>Agents</strong>? Comes with <code>ppp-CLI</code>!<br />
  More <strong>focused</strong> study!
</p>

<p align="center">
  <a href="https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml"><img src="https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg" alt="License: GPL-3.0-or-later" /></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-lightgrey" alt="macOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.2-orange" alt="Swift 6" />
</p>

<p align="center">
  <a href="https://cptchangotra.github.io/PreviewPlusPlus/"><strong>Visit the Preview++ Website →</strong></a>
</p>

## Quick Install

Paste this in Terminal (Requires [Homebrew](https://brew.sh/)) and hit Return:

```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew install --cask cptchangotra/tap/previewplusplus
```

See [Install](#install) for requirements, signing details, and building from source.

## Why

Apple Preview lacks Markdown notes and persistent workspaces.  
Obsidian lacks PDF annotation, ships ~525 MiB of Electron overhead, and requires vault setup.

**Preview++** combines both into one native app — **better, lighter, and faster**.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/ai_terminal.png" alt="Terminal, AI and CLI" width="100%" /><br />
      <sub><strong>Terminal, Agents and CLI</strong> — Make use of the in-built CLI to work with your agents</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/tab-switcher.webp" alt="Ctrl+Tab Switcher when you have too many tabs open up" width="100%" /><br />
      <sub><strong>Ctrl+Tab Switcher</strong> — When you have too many tabs open up</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="resources/pip_full.png" alt="Hover over & Picture-in-Picture to save context switches" width="100%" /><br />
      <sub><strong>Hover over &amp; Picture-in-Picture</strong> — Save time and say goodbye to Context Switching!</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/split.webp" alt="Side-by-Side Split Panes & Subdivided Tabs" width="100%" /><br />
      <sub><strong>Split Panes + PDF + Markdown</strong> — Annotate PDFs and write .md notes side by side!</sub>
    </td>
  </tr>
</table>

## Preview++ vs. Preview vs. Obsidian

| Capability / Metric | Preview++ | Apple Preview | Obsidian |
| :--- | :---: | :---: | :---: |
| Annotate, edit, sign & redact PDFs | ✅ | ✅ | ❌ |
| Native Markdown, LaTeX & offline Mermaid | ✅ | ❌ | ✅ |
| Edit PDFs side-by-side with Markdown notes | ✅ | ❌ | ❌ |
| Built-in EPUB reader | ✅ | ❌ | ❌ |
| Instant Solo windows (zero vault) | ✅ | ✅ | ❌ |
| Numbered workspaces, groups & split panes | ✅ | ❌ | ✅ |
| Native Swift 6 macOS app (no Electron) | ✅ | ✅ | ❌ |
| Official [Raycast](https://www.raycast.com/cptchangotra/previewplusplus) integration | ✅ | ❌ | ✅ |
| App bundle size (`du -sk`) | ~50 MiB univ. | ~7.6 MiB | ~525 MiB |
| Cold open PDF to window (3-run median) | **~344 ms** | ~457 ms | vault required |
| Resident memory (RSS) | ~227 MiB | ~190 MiB | ~513 MiB |

<sub>*Bundle size (`du -sk`), cold-open median (3 runs from launch to window), and RSS are local macOS measurements that vary by machine and document size.*</sub>

## Install

Requires **macOS 26.0 (Tahoe)** or newer (Universal Apple Silicon + Intel).  
Community builds are ad-hoc signed rather than Apple Developer notarized; the Homebrew cask automatically clears the macOS Gatekeeper quarantine attribute (`com.apple.quarantine`) during installation.

```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew install --cask cptchangotra/tap/previewplusplus
```

Homebrew installs check for updates automatically at launch and stage available cask updates on quit for the next launch. Configure this in **Settings → Updates**.

Or build and install from source (`PreviewPlusPlus.xcodeproj` or CLI):

```zsh
./scripts/install.sh
```

Also integrates with [Raycast & Tinycast](https://www.raycast.com/cptchangotra/previewplusplus) to search and jump straight into saved workspaces and groups.

## Features

### Native macOS 26 Liquid Glass Workspace
- **Three Floating Islands**: Concentric Liquid Glass panels for Folders/Spaces (left), Tabs + Document Canvas (center), and Tools Inspector (right), with dynamic Light/Dark sync (including automatic Light/Dark app icon) plus High Contrast and Reduce Transparency support.
- **Solo Windows First, Workspaces When You Need Them**: Double-click any file in Finder or open via `ppp` for an instant Solo window (auto-closes when the last tab closes). Or organize multi-folder spaces with numbered workspaces (`1–9`), nested persistent groups, `⌘T` Quick Open (workspace, group, or Mac-wide Spotlight search), `⌘⇧F` full-workspace content search, Command-hover sidebar file previews, and `⌘⇧T` LIFO restore for closed tabs and whole windows across restarts.
- **Persistent Split Panes & Live Tab Dragging**: Pair any documents side-by-side (`⌘\`)—such as a lecture PDF on the left and Markdown/LaTeX notes on the right—with three or four panes when the window is wide enough. Drag a tab to the left or right side of a document to split it there, or press `S` on it in the `⌃Tab` switcher.
- **Native Sidebar File Operations**: Nested file/folder creation, inline rename, Finder-compatible Copy/Paste & Duplicate, **Get Info**, **Share…**, **Open in Terminal**, `FSEvents` live disk sync, and Trash with `⌘Z` undo.
- **Built-in Terminal (`⌘J` at the bottom, `⌥⌘J` on the right, or the terminal button beside the pencil above the document)**: Your own login shell under the document or in the right island. The shortcuts move it between the two. You can also drag its top row, or right-click it and choose a place. It stays where you put it. It starts in the workspace folder with `ppp` on its path, so coding agents can work on the open files.
- **Picture in Picture (`⌃⌘P`)**: Keep any document in a small floating window that you can scroll and resize while you work elsewhere.

### Full PDF Studio
- **Continuous Armed Tools (`Esc` to Exit)**: Highlight, Underline, Strikethrough, Sticky Note (with live popover preview), Text Box (resizable with font picker, swatch palettes, presets, and alignment controls), Freehand Ink + undoable Eraser, Shapes, and saved Signatures (drawn, or imported from a transparent PNG, photo or scan with the paper removed). Cycle colors live with `⌥↑` / `⌥↓`.
- **Drag, Paste & Non-Destructive Image Cropping**: Reposition sticky notes, text boxes, stamps, ink strokes, and shapes within or across pages with alignment snapping and `⌘Z` / `⌘⇧Z` Undo & Redo. Paste or insert images directly onto pages with move, resize, rotate, and non-destructive crop.
- **True Redaction, Page Composition & On-Device OCR**: Mark regions and **Export Redacted Copy** (rasterizes marked pixels cleanly and strips selectable text, annotations, and metadata while leaving the original untouched). Insert **Blank / Ruled / Grid** study pages, **Slide In** pages from other PDFs, **Merge** PDFs, rotate/delete pages, search scanned PDFs and images via on-device **Vision OCR**, search inline (`⌘F`), and autosave safely.
- **Glitch-Free Auto-Fit & Conflict Protection**: Per-tab Back/Forward history (`⌘←` / `⌘→`), Fit Width / Fit Height zoom modes that smoothly refit on window and split resize, and SHA-256 safe disk-conflict handling (**Overwrite** or seamless clean reload).

### Markdown, LaTeX, Knowledge Graph, EPUB & Images
- **Distraction-Free `~80ch` Markdown + LaTeX Editor**: Muted **Ayu Mirage** syntax highlighting for headings, `==highlights==`, tags, callouts, footnotes, `$...$` / `$$...$$` math, fenced code blocks, `[[wikilinks]]`, slash commands (`/h1`–`/hr`), smart list continuation, and LaTeX/code-block-aware spell check. Line numbers (absolute or hybrid) and Vim motions can be turned on in **Settings → Markdown**. With Vim on, text, RTF and JSON files have it too, and PDFs, EPUBs and images scroll with `H` / `J` / `K` / `L`, `⌃D` / `⌃U`, `gg` / `G` and `12G` for page 12. `⌃W` then `H` / `L` moves between the left pane and split panes, `J` / `K` / `H` / `L` walk through files and folders, and `⌘K` lists every Vim key. Read Only closes up extra blank lines.
- **Markdown reading, offline diagrams and embedded PDFs** — Switch between **Edit** and **Read Only** (`⌘⇧P`), paste or drop images directly into `attachments/`, render [MathJax](https://www.mathjax.org/) ([Apache-2.0](Sources/PreviewMarkdown/Resources/MathJax-LICENSE.txt)) and [Mermaid](https://mermaid.js.org/) ([MIT](Sources/PreviewMarkdown/Resources/Mermaid-LICENSE.txt)) offline, embed interactive PDF blocks inline, and print paginated Markdown (`⌘P`).
- **Copy with Source** in Highlights & Notes copies one PDF or EPUB annotation from its context menu. The copy button collects all visible text annotations. Paste into a workspace note to jump back to the page or chapter. Links from Solo windows use the filename for notes saved alongside the original. Files outside the workspace get a plain source label to keep private paths out of notes.
- **Outline & Tasks** jumps to a heading or task. In Edit mode, click a checkbox to complete or reopen a task. Undo works as it does in the editor.
- **Wikilinks, Backlinks & Interactive Knowledge Graph (`⌘⌥⇧G`)**: Off-main-thread workspace indexing resolves `[[Note#Heading|Alias]]` links, follows them with a single click (`⌘`-click for a new tab, `⌘`-hover for a preview), populates **Linked Mentions** backlinks in the Right Inspector, and powers a native force-directed Knowledge Graph with global/local depth modes, magnetic hover, golden edge pulses, dynamic neighborhood spacing, prioritized labels, idle frame pausing, search, filters, and persisted node positions. Click a `#tag` to see every file that uses it.
- **EPUB, Images & Privacy AI Toggle**: Built-in EPUB reader with ordered spine/chapter navigation, fast image viewer with auto-fit & rotation, per-workspace `todo` / `doing` / `done` status tags, and a dedicated **AI Off / On** kill-switch.
- **Ask ChatGPT, Claude or Gemini**: The button beside the terminal copies your document's text with its source and page numbers, then opens the site in your browser. Press `⌘V` and type your question. A short PDF is copied whole and a long one by chapter, scans included. For other files it takes the EPUB chapter, the whole note or text file, or the text in an image. Select text first to ask about that part. Up to 40,000 characters are copied, so it fits free accounts. Nothing is sent until you paste it, no API key is needed, and PDFs that disallow copying are respected. Change the site or turn it off in **Settings**. To copy only a quote with its source, for example for a notebook that already has your files, use **Copy with Source** (`⌃⌘C`).

## `ppp` CLI

`ppp` ships inside `Preview++.app` and is symlinked automatically on install:

```zsh
ppp                                      # Launch Preview++
ppp <file> [<file2> ...]                 # Open one or more files in one Solo window
ppp list [folder]                        # List supported files as JSON
ppp read <file>                          # Read document text as JSON
ppp ocr <file>                           # Recognize text in a PDF or image as JSON
ppp annotations <file>                   # List PDF annotations as JSON
ppp <file>... -g [-t] [-<workspace>]     # Open files as an (optionally temporary) group, standalone or in a workspace
ppp [<dir>] -w [-t]                      # Open current or given directory as a persistent (-w) or temporary (-w -t) workspace
ppp --workspace-id <uuid> [--new-window] # Open an existing saved workspace by ID
ppp --group-id <uuid> [--new-window]     # Open an existing saved group by ID
ppp -n pdf [name]                        # Create a new PDF here (opens background picker)
ppp -n md [name]                         # Create a new Markdown note here
ppp --zsh-completion                     # Print the Zsh completion function
ppp -h | --help                          # Show CLI help
```

### Zsh completion

The source installer adds completions automatically. Generate them for a cask or manual install:

```zsh
mkdir -p ~/.local/share/zsh/site-functions
ppp --zsh-completion > ~/.local/share/zsh/site-functions/_ppp
```

Add the completion directory to `fpath` in `~/.zshrc` before `compinit` or before sourcing `zsh-autocomplete`. With `zsh-autosuggestions`, set `ZSH_AUTOSUGGEST_STRATEGY=(history completion)`. [Autocomplete setup](https://github.com/marlonrichert/zsh-autocomplete#installation--setup) · [Autosuggestions setup](https://github.com/zsh-users/zsh-autosuggestions#suggestion-strategy)

## Keyboard Shortcuts

Press `⌘K` or choose **Help → Keyboard Shortcuts** to open the searchable shortcut guide.

Edits autosave automatically across documents.

<details open>
<summary><strong>Full shortcut reference</strong></summary>

### Windows, Tabs & Navigation
| Shortcut | Action |
| --- | --- |
| `⌘N` | New Window (with 5s workspace switcher) |
| `⌘⇧N` | New Solo Window |
| `⌘⌥N` | New Document (`.md` or `.pdf`) |
| `⌘O` / `⌘⇧O` | Open File / Open Workspace Folder |
| `⌘T` | Quick Open in New Tab (`⌫` switches to Mac-wide search) |
| `⌘W` | Close Active Tab *(closes Solo window on last tab; closes window if empty)* |
| `⌘⇧T` | Reopen Closed Tab or Closed Window |
| `⌘P` | Print… |
| `⌘⇧E` | Export a PDF document as PDF… |
| `⌘1`–`⌘9` | Switch to Tab 1–9 |
| `⌃Tab` / `⌃⇧Tab` | Open Tab Switcher (Next / Previous Tab) |
| `W` / `S` in the Tab Switcher | Close the Highlighted Tab / Open It in a Split Pane |
| `⌃⇧←` / `⌃⇧→` | Move Active Tab or Split Group Left / Right |
| `⌘←` / `⌘→` *(also `⌘ö` / `⌘ä`)* | Navigate Back / Forward (per-tab page, chapter & section history) |
| `⌘\` / `⌘⇧\` | Split Focused Pane / Close Focused Split Pane |
| `⌃⌘G` | New Group from Current Context |
| `⌘⇧1` / `⌘⇧2` / `⌘⇧3` | Tag Active Document as `todo` / `doing` / `done` |
| `⌘B` / `⌘⌥B` | Toggle Left Island / Right Island (tools or terminal) |
| `⌥1`–`⌥5` | Switch Left Island Space (Files, Pages Grid, Highlights & Notes, Table of Sections, Vertical Tabs) |
| `⌘⌥⇧G` | Open Workspace Knowledge Graph |
| `⌘J` / `⌥⌘J` / `⌥⌘T` | Terminal at the Bottom / Terminal on the Right / New Terminal Tab |
| `⌃⌘P` | Picture in Picture |

### Zoom, Find, Undo & Sidebar File Ops
| Shortcut | Action |
| --- | --- |
| `⌘+` / `⌘-` | Zoom In / Zoom Out (Markdown text size too) |
| `⌘0` / `⌘⌥W` | Zoom to Fit Width (100% in Markdown & EPUB) |
| `⌘⌥0` / `⌘⌥H` | Fit Height |
| `⌘L` / `⌘R` | Rotate Left / Rotate Right (PDF & Image) |
| `⌘F` / `⌘G` / `⌘⇧G` | Find / Find Next / Find Previous |
| `⌘⇧F` | Find in Workspace. Filter by format, select with ↑/↓, open with Return or use ⌘Return for a new tab |
| `⌃⌘C` | Copy a PDF selection or the selected search result as Markdown with its source |
| `⌘Z` / `⌘⇧Z` | Undo / Redo (Markdown editor, PDF annotations/pages & Trash) |
| `↩` | Open Selected File in Sidebar |
| `⌃⌘N` / `⌘D` / `⌘⌫` | New Folder / Duplicate / Move Selected Sidebar Items to Trash |
| `⌘C` / `⌘V` | Copy / Paste Selected Sidebar Files (Finder compatible) |
| `⌥⌘C` / `⌥⌘R` | Copy Path / Reveal in Finder |

### PDF Studio
| Shortcut | Action |
| --- | --- |
| `⌘↑` / `⌘↓` | Previous / Next PDF Page *(or EPUB Chapter)* |
| `←` / `→` | Previous / Next PDF Page |
| `↑` / `↓` | Scroll up / down in continuous layouts, previous / next page in paginated layouts |
| `⌘⌥←` / `⌘⌥→` | Change View: single, continuous, two pages, two pages continuous *(or Previous / Next EPUB Chapter)* |
| `⌃⌘⇧D` | Toggle Dark PDF Pages (this tab only) |
| `⌘⇧H` / `⌘⇧U` / `⌘⇧X` | Highlight / Underline / Strikethrough |
| `⌘⇧M` / `⌃⌘T` / `⌘⇧D` | Sticky Note / Text Box / Freehand Ink |
| `⌃E` / `⌘⇧R` | Eraser / Mark Redaction |
| `⌘⌥G` / `⌘⇧I` | Sign PDF / Insert Image onto Page |
| `⌘⌥L` / `⌘⌥R` | Rotate Selected PDF Image Left / Right |
| `⌥↑` / `⌥↓` | Cycle Active Annotation Color |
| `⌘⌥2` / `⌘⌥3` | Insert Ruled / Grid Study Page |
| `⌘⌥S` / `⌘⌥M` | Slide In Pages from PDF / Merge PDF… |
| `⌘⌥⌫` | Delete Current PDF Page |
| `Esc` | Disarm Active Tool / Close Popover / Stay Solo |

### Markdown Editor
| Shortcut | Action |
| --- | --- |
| `⌘⌥←` / `⌘⌥→` *(or `⌘⇧P`)* | Switch Edit / Read Only |
| `⌘⌥⇧F` | Auto-Format Document |
| `⌘⇧B` / `⌘I` / `⌘⇧C` | Bold / Italic / Inline Code |
| `⌘⇧L` / `⌘⇧K` | Insert Checklist (`- [ ] `) / Table |

</details>

## Contributions
This project is free and open source, i.e, feel free to fork this repository, add your own features or fixes, and open a pull request to merge into main.
You are helping students and your code leaves a legacy, being run by so many machines to let their users manage their time and study well.

See [Architecture.md](Architecture.md) for the full module map and data flow, [CONTRIBUTING.md](CONTRIBUTING.md) for PR guidelines, and [AGENTS.md](AGENTS.md) for coding agent rules.


## Architecture & Engineering

Preview++ is structured as a modular Swift 6 package (`PreviewPlusPlusKit`) with **9 targets** and **8 test suites** (`PreviewTerminalTests`, `PreviewCoreTests`, `PreviewPDFTests`, `PreviewMarkdownTests`, `PreviewEPUBTests`, `PreviewAITests`, `PreviewAppTests`, `PreviewIntegrationTests`):

```mermaid
flowchart TD
    App["PreviewApp (SwiftUI + AppKit Shell)"]
    CLI["PreviewCLI (ppp)"]
    PDF["PreviewPDF"]
    MD["PreviewMarkdown"]
    EPUB["PreviewEPUB"]
    IMG["PreviewImage"]
    AI["PreviewAI"]
    Core["PreviewCore (SQLite, FSEvents, OCR, Graph, Links)"]

    App --> Core
    App --> PDF
    App --> MD
    App --> EPUB
    App --> IMG
    App --> AI
    App --> Term["PreviewTerminal"]

    CLI --> Core
    CLI --> PDF
    CLI --> EPUB

    PDF --> Core
    MD --> Core
    EPUB --> Core
    IMG --> Core
    AI --> Core
```

### Key Technical Decisions

- **Native Swift**: Built directly on Apple system frameworks (`SwiftUI`, `AppKit`, `PDFKit`, `WebKit`, `Vision`, `CoreServices`, `Observation`) and `libsqlite3`, with Apple's [swift-markdown](https://github.com/swiftlang/swift-markdown) reading Markdown. Only `mathjax-tex-svg.js` ([Apache-2.0](Sources/PreviewMarkdown/Resources/MathJax-LICENSE.txt)) and `mermaid.min.js` ([MIT](Sources/PreviewMarkdown/Resources/Mermaid-LICENSE.txt)) are bundled for offline WebKit rendering.
- **Custom SQLite WAL persistence** ([`SQLiteDatabase.swift`](Sources/PreviewCore/SQLiteDatabase.swift)): Lightweight C `sqlite3` wrapper using WAL journaling and prepared-statement batching (`executeBatch`) for workspaces, groups, tabs, tags, and cross-restart restore history.
- **Live disk sync & conflict safety** ([`WorkspaceFileWatcher.swift`](Sources/PreviewCore/WorkspaceFileWatcher.swift), [`DocumentFileVersion.swift`](Sources/PreviewCore/DocumentFileVersion.swift)): Native `FSEvents` directory watching with write-echo suppression and SHA-256 content digests to prevent false "changed on disk" prompts.
- **True rasterized PDF redaction** ([`PDFRedaction.swift`](Sources/PreviewPDF/PDFRedaction.swift)): Renders marked pages through CoreGraphics with page-rotation transforms, bounded working memory (`autoreleasepool` and DPI cap), and atomic temp-file replacement so underlying text, annotations, and metadata are stripped.
- **On-device Vision OCR & local scripting** ([`DocumentTextRecognition.swift`](Sources/PreviewCore/DocumentTextRecognition.swift), `PreviewCLI`): Runs text recognition locally via Apple Vision for searchable scanned PDFs/images and emits structured JSON from `ppp`.
- **Modular test suite & CI** ([`ci.yml`](.github/workflows/ci.yml)): Headless `swift build -c release` and `swift test` verification on macOS 26 across unit, PDF round-trip, and multi-workspace integration tests.

### Build & Test

```zsh
swift build -c release
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
./scripts/install.sh
```

## License

- **v2.0 and later:** Licensed under [GPL-3.0-or-later](LICENSE).
- **Up to v1.4.0 (Build 4):** These versions, up to commit [`f602116`](https://github.com/CptChangotra/PreviewPlusPlus/commit/f602116e50704c6548a982181608a66ae923d9cb), remain under the MIT License.
- **Trademarks:** The Preview++ name, logo, and app icon are reserved. See [TRADEMARKS.md](TRADEMARKS.md).
- **Third-party libraries:** Includes `swift-markdown` (Apache 2.0). See [NOTICE.md](NOTICE.md).
