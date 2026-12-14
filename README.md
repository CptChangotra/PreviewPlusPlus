# Preview++

What if Apple Preview and Obsidian had a kid together? **Preview++**  
A fast, native, beautiful PDF annotator, Markdown/LaTeX workspace, EPUB reader, and image viewer — all built natively in **Swift**.  
Annotate lecture slides on the left, write `.md` / LaTeX / Mermaid notes on the right. Also has CLI commands for the Terminal Lovers!  
One window handles all your Assignment and Coursework flow! So you focus on what matters, not on the logistics!  

[![CI](https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml/badge.svg)](https://github.com/CptChangotra/PreviewPlusPlus/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-lightgrey)
![Swift 6](https://img.shields.io/badge/Swift-6.2-orange)

## Quick Install
Paste this in terminal and hit enter. [Homebrew](https://brew.sh/) Required
```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew install --cask cptchangotra/tap/previewplusplus
```
Detailed instructions could be found [here](#install).

## Why

Apple Preview lacks Markdown notes and workspaces.  
Obsidian lacks PDF annotation, ships ~525 MiB of Electron overhead, & requires vaults setup.  

**Preview++** combines both into one native app — **better, lighter, and faster**.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="resources/readme/workspace_view.png" alt="Workspace & PDF Study View" width="100%" /><br />
      <sub><strong>Workspace View</strong> — Numbered workspaces, status filters, PDF reader &amp; inspector</sub>
    </td>
    <td align="center" width="50%">
      <img src="resources/readme/pdf_viewer.png" alt="Independent Window & PDF Annotation" width="100%" /><br />
      <sub><strong>Independent PDF Viewer</strong> — Outline, freehand ink &amp; markup tools</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="resources/readme/md_viewer.png" alt="Markdown Split Editor & Live LaTeX Preview" width="100%" /><br />
      <sub><strong>Markdown &amp; Live LaTeX Preview</strong> — Syntax highlighting alongside WebKit math</sub>
    </td>
    <td align="center" width="50%">
      <img src="resources/readme/split_pane.png" alt="Side-by-Side Split Panes & Subdivided Tabs" width="100%" /><br />
      <sub><strong>Split Panes</strong> — Subdivided split tabs, draggable dividers &amp; side-by-side notes</sub>
    </td>
  </tr>
</table>

## Preview++ vs. Preview vs. Obsidian

| Capability / Metric | Preview++ | Apple Preview | Obsidian |
| :--- | :---: | :---: | :---: |
| Annotate, edit, sign & redact PDFs | ✅ | ✅ | ❌ |
| Native Markdown, LaTeX & offline Mermaid | ✅ | ❌ | ✅ |
| Edit PDFs side-by-side with Markdown notes | ✅ | ❌ | ❌ |
| Built-in EPUB reader & image viewer | ✅ | ❌ | ❌ |
| Instant independent windows (zero vault) | ✅ | ✅ | ❌ |
| Numbered workspaces, groups & split panes | ✅ | ❌ | ❌ |
| Native Swift 6 macOS app (no Electron) | ✅ | ✅ | ❌ |
| Official Raycast Integration | ✅ | ❌ |✅ |
| App bundle size (`du -sk`) | ~27 MiB univ. | ~7.6 MiB | ~525 MiB |
| Cold open PDF to window (3-run median) | **~344 ms** | ~457 ms | vault required |
| Resident memory (RSS) | ~227 MiB | ~190 MiB | ~513 MiB |

## Install

Requires **macOS 26.0 (Tahoe)** or newer (Universal Apple Silicon + Intel)  
Ad-hoc signed with automatic quarantine clearing) -- I don't wanna pay Apple €100 atm (I might if project gains traction)

```zsh
brew trust --cask cptchangotra/tap/previewplusplus
brew install --cask cptchangotra/tap/previewplusplus
```

Homebrew installs check for updates automatically at launch and install available cask updates when you quit, ready for the next launch. Configure this in **Settings → Updates**.

Or build from source (`PreviewPlusPlus.xcodeproj` or CLI):

```zsh
./scripts/install.sh
```

Also integrates with [Raycast & Tinycast](https://www.raycast.com/cptchangotra/previewplusplus) to search and jump straight into saved workspaces and groups.

## Features

### Native macOS 26 Liquid Glass Workspace
- **Three Floating Islands**: Concentric Liquid Glass panels for Folders/Spaces (left), Tabs + Document Canvas (center), and Tools Inspector (right), with dynamic Light/Dark sync (including automatic Light/Dark app icon) plus High Contrast & Reduce Transparency support.
- **Independent Windows First, Workspaces When You Need Them**: Double-click any file in Finder or open via `ppp` for an instant standalone window (auto-closes when the last tab closes). Or organize multi-folder study spaces with numbered workspaces (`1–9`), nested persistent groups, `⌘T` Quick Open (workspace, group, or Mac-wide Spotlight search), and `⌘⇧T` LIFO restore for closed tabs and whole windows across restarts.
- **Persistent Split Panes & Live Tab Dragging**: Pair any documents side-by-side (`⌘\`)—e.g. a lecture PDF on the left and Markdown/LaTeX notes on the right—with subdivided split tabs, draggable dividers, narrow-window overflow parking, and smooth 60fps horizontal tab reordering.
- **Native Sidebar File Operations**: Nested file/folder creation, inline rename, Finder-compatible Copy/Paste & Duplicate, **Get Info**, **Share…**, **Open in Terminal**, `FSEvents` live disk sync, and Trash with `⌘Z` undo.

### Full PDF Studio
- **Continuous Armed Tools (`Esc` to Exit)**: Highlight, Underline, Strikethrough, Sticky Note, Text Box (with inline font/size/style/alignment/paper-fill mini-pane), Freehand Ink, and saved Trackpad Signatures. Cycle colors live with `⌥↑` / `⌥↓`.
- **Drag-and-Drop Everything**: Reposition sticky notes, text boxes, stamps, ink strokes, and shapes within or across pages with live outlines and full `⌘Z` / `⌘⇧Z` Undo & Redo.
- **True Redaction & Page Composition**: Mark regions and **Export Redacted Copy** (rasterizes marked pixels cleanly and strips selectable text, annotations, and metadata while leaving the original untouched). Insert **Blank / Ruled / Grid** study pages, **Slide In** pages from other PDFs, **Merge** PDFs, embed images, rotate/delete pages, search inline (`⌘F`), and save atomically.
- **Glitch-Free Auto-Fit & History**: Per-tab Back/Forward history (`⌘←` / `⌘→`), Fit Width / Fit Height zoom modes that smoothly refit on window and split resize, and SHA-256 safe disk-conflict handling (**Overwrite** or seamless clean reload).

### Live Markdown, LaTeX, Mermaid, EPUB & Images
- **Distraction-Free `~80ch` Markdown + LaTeX Editor**: Syntax highlighting for headings, `==highlights==`, tags, callouts, footnotes, `$...$` / `$$...$$` math, wikilinks (`[[`), slash commands (`/h1`–`/hr`), smart list continuation, and LaTeX-aware spell check (ignores `\chevron`, math, code blocks, URLs, and wikilinks).
- **Split WebKit Preview & Offline Diagrams**: Switch seamlessly between **Edit**, **Split**, and **Preview** (`⌘⇧P`), drop images directly into `Attachments/`, render [Mermaid](https://mermaid.js.org/) diagrams offline ([MIT](Sources/PreviewMarkdown/Resources/Mermaid-LICENSE.txt)), and export crisp PDFs (`⌘⇧E`).
- **EPUB, Images & Privacy AI Toggle**: Built-in EPUB reader with ordered spine/chapter navigation, fast PNG/JPEG/HEIC/TIFF/GIF/WebP viewer with auto-fit & rotation, per-workspace `todo` / `doing` / `done` status tags, and a dedicated **AI Off / On** kill-switch.

## `ppp` CLI

`ppp` ships inside `Preview++.app` and is symlinked automatically on install:

```zsh
ppp                                      # Launch Preview++
ppp <file> [<file2> ...]                 # Open one or more files in one independent window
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

The source installer adds completions automatically. Generate them for a cask or manual install.

```zsh
mkdir -p ~/.local/share/zsh/site-functions
ppp --zsh-completion > ~/.local/share/zsh/site-functions/_ppp
```

Add the completion directory to `fpath` in `~/.zshrc` before `compinit` or before sourcing zsh-autocomplete. With zsh-autosuggestions, set `ZSH_AUTOSUGGEST_STRATEGY=(history completion)`. [Autocomplete setup](https://github.com/marlonrichert/zsh-autocomplete#installation--setup) · [Autosuggestions setup](https://github.com/zsh-users/zsh-autosuggestions#suggestion-strategy)

## Keyboard Shortcuts

### Windows, Tabs & Navigation
| Shortcut | Action |
| --- | --- |
| `⌘N` | New Window (with 5s workspace switcher) |
| `⌘⇧N` | New Independent Window |
| `⌘⌥N` | New Document (`.md` or `.pdf`) |
| `⌘O` / `⌘⇧O` | Open File / Open Workspace Folder |
| `⌘T` | Quick Open in New Tab (`⌫` switches to Mac-wide search) |
| `⌘W` | Close Active Tab *(closes independent window on last tab; closes window if empty)* |
| `⌘⇧T` | Reopen Closed Tab or Closed Window |
| `⌘S` / `⌘⇧S` | Save / Save As… |
| `⌘P` / `⌘⇧E` | Print / Export Markdown or PDF as PDF… |
| `⌘1`–`⌘9` | Switch to Tab 1–9 |
| `⌃Tab` / `⌃⇧Tab` | Open Tab Switcher (Next / Previous Tab) |
| `⌃⇧←` / `⌃⇧→` | Move Active Tab or Split Group Left / Right |
| `⌘←` / `⌘→` *(also `⌘ö` / `⌘ä`)* | Navigate Back / Forward (per-tab page, chapter & section history) |
| `⌘\` / `⌘⇧\` | Split Focused Pane / Close Focused Split Pane |
| `⌃⌘G` | New Group from Current Context |
| `⌃1` / `⌃2` / `⌃3` | Tag Active Document as `todo` / `doing` / `done` |
| `⌘B` / `⌘⌥B` | Toggle Left Island / Right Tools Inspector Island |
| `⌥1`–`⌥5` | Switch Left Island Space (Directory, PDF Pages, Notes, Outline, Vertical Tabs) |

### Zoom, Find, Undo & Sidebar File Ops
| Shortcut | Action |
| --- | --- |
| `⌘+` / `⌘-` | Zoom In / Zoom Out (PDF & Image) |
| `⌘0` / `⌘⌥W` | Zoom to Fit Width |
| `⌘⌥0` / `⌘⌥H` | Fit Height |
| `⌘L` / `⌘R` | Rotate Left / Rotate Right (PDF & Image) |
| `⌘F` / `⌘G` / `⌘⇧G` | Find / Find Next / Find Previous |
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
| `⌘⌥←` / `⌘⌥→` | Cycle PDF Display Mode *(or Previous / Next EPUB Chapter)* |
| `⌘⌥P` | Toggle PDF Page Thumbnails |
| `⌘⇧H` / `⌘⇧U` / `⌘⇧X` | Highlight / Underline / Strikethrough |
| `⌘⌥T` / `⌘⇧D` | Arm Text Box / Freehand Ink |
| `⌘⌥G` / `⌘⇧I` | Stamp Signature / Insert Image onto Page |
| `⌥↑` / `⌥↓` | Cycle Active Annotation Color |
| `⌘⌥2` / `⌘⌥3` | Insert Ruled / Grid Study Page |
| `⌘⌥S` / `⌘⌥M` | Slide In Pages from PDF / Merge PDF… |
| `⌘⌥⌫` | Delete Current PDF Page |
| `Esc` | Disarm Active Tool / Close Popover / Stay Independent |

### Markdown Editor
| Shortcut | Action |
| --- | --- |
| `⌘⇧P` | Cycle Edit / Split / WebKit Preview Mode |
| `⌘⇧F` | Auto-Format Document |
| `⌘⇧B` / `⌘I` / `⌘⇧C` | Bold / Italic / Inline Code |
| `⌘⇧L` / `⌘⇧K` | Insert Checklist (`- [ ] `) / Table |



## Build & Architecture

Modular Swift 6 targets (`PreviewCore`, `PreviewPDF`, `PreviewMarkdown`, `PreviewEPUB`, `PreviewImage`, `PreviewAI`, `PreviewApp`, `PreviewCLI`):

```zsh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```
