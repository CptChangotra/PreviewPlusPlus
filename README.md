<p align="center">
  <img src="resources/icon/dark/AppIcon-dark.iconset/icon_128x128@2x.png" alt="Preview++ dark-mode app icon" width="128" height="128" />
</p>

<h1 align="center">Preview++</h1>

<p align="center">
  <strong>What if Apple Preview and Obsidian had a kid? Preview++.</strong>
</p>

<p align="center">
  Annotate slides on the left, write Markdown, LaTeX or Mermaid notes on the right. <strong>No app switching.</strong><br />
  Reads EPUBs and images too. Remembers every course and the files you had open.<br />
  Love <strong>agents</strong>? There's a CLI: <code>ppp</code>.<br />
  Fully <strong>native</strong>. Built in <strong>Swift 6</strong>. Less juggling, more studying.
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

See [Install](#install) for requirements, updates and building from source.  
Not on macOS? Check out the [Rust version 🦀](https://github.com/M-Akram-H/PreviewPlusPlus-Rust) maintained by my friend.

## Why

Apple Preview lacks Markdown notes and persistent workspaces.  
Obsidian lacks PDF annotation, ships ~525 MiB of Electron overhead, and requires vault setup.

**Preview++** does both in one native app. It opens PDFs faster than Apple Preview, at about a tenth of Obsidian's size.

<table>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/full_feat.png" alt="Terminal, AI and CLI" width="100%" /><br />
      <sub><strong>Terminal and agents</strong> — Work with coding agents beside your files.</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="resources/pip_full.png" alt="Hover over & Picture-in-Picture to save context switches" width="100%" /><br />
      <sub><strong>Hover and Picture in Picture</strong> — Check another file without leaving this one.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/tab-switcher.webp" alt="Ctrl+Tab Switcher when you have too many tabs open up" width="94.5%" /><br />
      <sub><strong>Tab switcher</strong> — Find the right tab when you have too many.</sub>
    </td>
    <td align="center" valign="top" width="50%">
      <img src="resources/readme/tour/split.webp" alt="Side-by-Side Split Panes & Subdivided Tabs" width="100%" /><br />
      <sub><strong>Split panes</strong> — PDF on one side, notes on the other.</sub>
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
| Open Source | ✅ | ❌ | ❌ | 
| App bundle size (`du -sk`) | ~50 MiB univ. | ~7.6 MiB | ~525 MiB |
| Cold open PDF to window (3-run median) | **~344 ms** | ~457 ms | vault required |
| Resident memory (RSS) | **~150 MiB** | ~190 MiB | ~259 MiB |

<sub>*Bundle size (`du -sk`), cold-open median (3 runs from launch to window), and RSS are local macOS measurements that vary by machine and document size.*</sub>

## Install

Use the [Homebrew commands](#quick-install) above, or build from source:

```zsh
./scripts/install.sh
```

- **Requires:** macOS 26.0 (Tahoe) or newer, on Apple Silicon or Intel.
- **Signing:** Community builds are ad-hoc signed, not notarized by Apple. The Homebrew cask clears the macOS quarantine flag (`com.apple.quarantine`) for you.
- **Updates:** From 2.1 on, Homebrew installs check at launch and update when you quit. Change this in **Settings → Updates**. On 2.0 or older, run `brew update && brew upgrade --cask previewplusplus` once.
- **Raycast:** Jump to your workspaces and groups with the [Raycast & Tinycast extension](https://www.raycast.com/cptchangotra/previewplusplus).

## Features

### Workspace
- **Solo windows or workspaces**: Open one file on its own, or keep each course in a numbered workspace with groups.
- **Workspaces in the Dock**: Right-click the Dock icon to jump to a workspace, even while Preview++ is closed. Choose which ones appear in **Settings → Workspaces** with **Show in Dock's Right Click for Quick Access**. While it is closed, this needs Preview++ to be kept in the Dock, and after installing it can take until your next login to appear.
- **Split panes**: Drag a tab to the side of a document, or press `⌘\`. Three or four fit on a wide screen.
- **Focus Mode (`⌃⌘B`)**: Hides everything but the document. Point at the top edge for your tabs and controls.
- **Move tabs between windows**: Drag a tab onto another window, or pull it out into its own. Unsaved edits and undo history go with it. Also in the tab's right-click menu under **Move to Window**.
- **Find anything**: Quick Open (`⌘T`), search inside every file (`⌘O`), hold `⌘` over a file to preview it, or over a link in a PDF to see where it leads.
- **Pods**: Add a folder from outside a workspace, such as your book library, to search it and link to its files.
- **Finder previews**: Press space on a Markdown file or an EPUB in Finder. Notes show formatted, with math and diagrams. Books show their cover, title, author and first chapter. Open Preview++ once after installing to turn this on.
- **Terminal (`⌘J`)**: Your own shell below or beside the document, with `ppp` ready for coding agents.
- **All your highlights in one list (`⌥3`)**: Search the highlights, notes and bookmarks from every PDF and EPUB in a workspace, and copy them with links back to the source.
- **Picture in Picture (`⌃⌘P`)**: Float any document while you work elsewhere.
- **Picks up where you left off**: `⌘⇧T` reopens closed tabs and windows, even after a restart.

### PDF
- **Annotate**: Highlights, notes, text boxes, ink, shapes, images and signatures, all with undo.
- **Fill in forms**: Type into fields, tick boxes and use switches that show or hide parts of a page. It is all saved in the PDF.
- **Bookmarks (`⌃⌘⇧B`)**: Right-click a page to mark it, and find it again in Highlights & Notes (`⌥3`). Bookmarks are saved in the PDF, so other readers show them too. In an EPUB, right-click a paragraph.
- **Password-protected PDFs**: Unlock one to annotate it, if its author allows that. It keeps its password.
- **Edit pages**: Merge, reorder, rotate or delete pages, or add blank, ruled and grid ones.
- **True redaction**: Exports a copy with the marked content actually removed. The original stays untouched.
- **Search scans**: On-device OCR finds text in scanned PDFs and images.

### Notes
- **Markdown and LaTeX**: Live editor with slash commands. Math, tables and images show up right where you write them.
- **Math autocomplete**: Type `\frac`, or plain English such as `/belongs to`, and pick from the list. `Tab` jumps from blank to blank, and the finished equation appears below.
- **Vim motions**: Modes, counts, text objects and `.` in notes, text, RTF and JSON files, with a cursor in your workspace's colour. Off by default, like line numbers: **Settings → Markdown**.
- **Works offline**: [MathJax](https://www.mathjax.org/) ([Apache-2.0](Sources/PreviewMarkdown/Resources/MathJax-LICENSE.txt)) math, [Mermaid](https://mermaid.js.org/) ([MIT](Sources/PreviewMarkdown/Resources/Mermaid-LICENSE.txt)) diagrams and embedded PDFs.
- **Linked notes**: `[[wikilinks]]` with file suggestions at the cursor, backlinks, `#tags` and a knowledge graph (`⌘⌥⇧G`). Links keep working after you rename, move or tag a file in the app.
- **Drop in any file**: PDFs, pictures, sound, video and other notes show inside the note. Other files become links.
- **Links to a heading or paragraph**, note aliases, unlinked mentions, daily notes, templates, folding, comments and footnotes, all written the way Obsidian does.
- **Record a lecture (`⌃⌘R`)**: The recording goes into your note with a timestamped transcript, made on your Mac. Ask a coding agent in the terminal (`⌘J`) to turn it into short notes; the recording stays.
- **Present as Slides (`⌥⌘P`)**: Shows a note full screen, with a new slide at every `---` or heading.
- **Copy with Source (`⌃⌘C`)**: Paste a quote into a note with a link back to its page, or to the passage in a book.

### And more
- **EPUBs and images**: Read and view them in the same window. Books can't run scripts or go online.
- **Crop and rotate images**: Crop in the right island, or rotate and press `⌘S`. `⌘Z` brings the original back.
- **Code and CSV files**: Open as plain text.
- **Status tags**: Mark files `todo`, `doing` or `done`.
- **Ask ChatGPT, Claude or Gemini**: Copies your document's text and opens the site. No API key, and nothing is sent until you paste. Can be turned off in **Settings**.
- **Translate a PDF, note, text file or RTF**: Opens the translation in its own tab, made on your Mac by Apple's translator. Put it beside the original and the two scroll together. Nothing is saved as a file unless you choose **Save…**. Turn on AI features in **Settings** to see it.

## `ppp` CLI

`ppp` ships inside `Preview++.app` and is symlinked automatically on install:

```zsh
ppp                                      # Launch Preview++
ppp <file> [<file2> ...]                 # Open one or more files in one Solo window
ppp list [folder]                        # List supported files as JSON
ppp search <text> [folder] [--ocr]       # Find text in a folder's files as JSON (--ocr reads scans)
ppp read <file>                          # Read document text as JSON
ppp ocr <file>                           # Recognize text in a PDF or image as JSON
ppp annotations <file>                   # List PDF annotations or book highlights as JSON
ppp <file>... -g [-t] [-<workspace>]     # Open files as an (optionally temporary) group, standalone or in a workspace
ppp [<dir>] -w [-t]                      # Open current or given directory as a persistent (-w) or temporary (-w -t) workspace
ppp --workspace-id <uuid> [--new-window] # Open an existing saved workspace by ID
ppp --group-id <uuid> [--new-window]     # Open an existing saved group by ID
ppp -n pdf [name]                        # Create a new PDF here (opens background picker)
ppp -n md [name]                         # Create a new Markdown note here
ppp --zsh-completion                     # Print the Zsh completion function
ppp -h | --help                          # Show CLI help
```

<details>
<summary><strong>Search and highlights for scripts and agents</strong></summary>

`ppp search "spaced repetition" ~/Notes` searches the files `ppp list` shows, up to 8 folder levels deep. Give it one file to search only that file. Letter case is ignored, and words match across a line break.

```json
{"matches":[{"chapter":3,"kind":"epub","path":"/Users/me/Notes/Learning.epub","snippet":"…"}],"needsOCR":{"images":2,"pdfPages":0},"truncated":false,"unreadable":[]}
```

- A match has a `page` in a PDF, a `chapter` in a book, or a `line` in a text file. They start at 1 and are the numbers in the app's `#page=`, `#chapter=`, and `#line=` links. A `chapter` counts the book's files in reading order, so it can differ from the printed chapter number. For rich text, a `line` is a paragraph. A match in an image has no number.
- Up to 100 matches are listed. `truncated` is `true` when there are more, so search a smaller folder or a longer phrase.
- `needsOCR` counts the images and the PDF pages without text that were skipped. Blank pages count too. `--ocr` reads them, which is slower.
- `unreadable` lists the files and folders that couldn't be searched, with the reason. They are also reported on stderr, and the exit code stays 0.

`ppp annotations <book.epub>` lists the highlights and notes you made in Preview++, each with its `chapter`, `type`, `text`, and `note`. They belong to the place where you opened the book, so a book moved in Finder has an empty list.

</details>

<details>
<summary><strong>Zsh completion</strong></summary>

The source installer adds completions automatically. Generate them for a cask or manual install:

```zsh
mkdir -p ~/.local/share/zsh/site-functions
ppp --zsh-completion > ~/.local/share/zsh/site-functions/_ppp
```

Add the completion directory to `fpath` in `~/.zshrc` before `compinit` or before sourcing `zsh-autocomplete`. With `zsh-autosuggestions`, set `ZSH_AUTOSUGGEST_STRATEGY=(history completion)`. [Autocomplete setup](https://github.com/marlonrichert/zsh-autocomplete#installation--setup) · [Autosuggestions setup](https://github.com/zsh-users/zsh-autosuggestions#suggestion-strategy)

</details>

## Keyboard Shortcuts

Press `⌘K` or choose **Help → Keyboard Shortcuts** to search every command and shortcut, and press `↩` to run one.

Edits autosave automatically across documents.

<details>
<summary><strong>Full shortcut reference</strong></summary>

### Windows, Tabs & Navigation
| Shortcut | Action |
| --- | --- |
| `⌘N` | New Window (with 5s workspace switcher) |
| `⌘⇧N` | New Solo Window |
| `⌘⌥N` | New Document (`.md` or `.pdf`) |
| `⌘⇧O` | Open File or Workspace. Files open in Solo windows, a folder as a workspace |
| `⌘T` | Quick Open in New Tab (`⌫` switches to Mac-wide search) |
| `⌘W` | Close Active Tab *(closes Solo window on last tab; closes window if empty)* |
| `⌘⇧T` | Reopen Closed Tab or Closed Window |
| `⌘S` | Save now (documents also save themselves; keeps the rotation of an image) |
| `⌘P` | Print… (in an EPUB, the chapter) |
| `⌘⇧E` | Export a PDF document as PDF… |
| `⌘1`–`⌘9` | Switch to Tab 1–9 |
| `⌃Tab` / `⌃⇧Tab` | Open Tab Switcher (Next / Previous Tab) |
| `W` / `S` in the Tab Switcher | Close the Highlighted Tab / Open It in a Split Pane |
| `⌃⇧←` / `⌃⇧→` | Move Active Tab or Split Group Left / Right |
| `⌘⌥←` / `⌘⌥→` | Previous / Next Tab |
| `⌘←` / `⌘→` *(also `⌘ö` / `⌘ä`)* | Navigate Back / Forward (per-tab page, chapter & section history) |
| `⌘\` / `⌘⇧\` | Split Focused Pane / Close Focused Split Pane |
| `⌃⌘G` | New Group from Current Context |
| `⌘⇧1` / `⌘⇧2` / `⌘⇧3` | Tag Active Document as `todo` / `doing` / `done` |
| `⌘B` / `⌘⌥B` | Toggle Left Island / Right Island (tools or terminal) |
| `⌃⌘B` | Focus Mode (tabs and controls return at the top edge) |
| `⌥1`–`⌥5` | Switch Left Island Space (Files, Pages Grid, Highlights & Notes, Table of Sections, Vertical Tabs) |
| `⌘⌥⇧G` | Open Workspace Knowledge Graph |
| `⌘J` / `⌥⌘J` / `⌥⌘T` | Terminal at the Bottom / Terminal on the Right / New Terminal Tab |
| `⌃⌘P` | Picture in Picture |
| `⌃⌘R` | Record Audio into the note / Stop Recording |
| `⌥⌘P` | Present a note as slides (arrows, space or a click turn them, `Esc` ends) |

### Zoom, Find, Undo & Sidebar File Ops
| Shortcut | Action |
| --- | --- |
| `⌘+` / `⌘-` | Zoom In / Zoom Out (Markdown text size too) |
| `⌘0` / `⌘⌥W` | Zoom to Fit Width (100% in Markdown & EPUB) |
| `⌘⌥0` / `⌘⌥H` | Fit Height |
| `⌘L` / `⌘R` | Rotate Left / Rotate Right (PDF & Image) |
| `⌘F` / `⌘G` / `⌘⇧G` | Find (starts with the selected text) / Find Next / Find Previous |
| `⌥⌘F` | Find and Replace (notes, text, RTF and JSON) |
| `⌘O` | Find in Workspace (`⌫` with an empty query searches this Mac). Filter by format, select with ↑/↓, open with Return or use ⌘Return for a new tab |
| `⌃⌘C` | Copy a PDF or EPUB selection or the selected search result as Markdown with its source |
| `⌘Z` / `⌘⇧Z` | Undo / Redo (Markdown editor, PDF annotations/pages, image crops & Trash) |
| `↩` | Open Selected File in Sidebar |
| `⌃⌘N` / `⌘D` / `⌘⌫` | New Folder / Duplicate / Move Selected Sidebar Items to Trash |
| `⌘C` / `⌘V` | Copy / Paste Selected Sidebar Files (Finder compatible) |
| `⌥⌘C` / `⌥⌘R` | Copy Path / Reveal in Finder |

### PDF Studio
| Shortcut | Action |
| --- | --- |
| `⌘↑` / `⌘↓` | Previous / Next PDF Page *(or EPUB Chapter)* |
| `←` / `→` | Previous / Next PDF Page |
| `⌃G` | Go to Page |
| `⌃⌘⇧B` | Add / Remove Bookmark on This PDF Page |
| `↑` / `↓` | Scroll up / down in continuous layouts, previous / next page in paginated layouts |
| `⌘⌥↑` / `⌘⌥↓` | Change View: single, continuous, two pages, two pages continuous |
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
| `⌘⌥↑` / `⌘⌥↓` *(or `⌘⇧P`)* | Switch Edit / Read Only |
| `⌘⌥⇧F` | Auto-Format Document |
| `⌘⇧B` / `⌘I` / `⌘⇧C` | Bold / Italic / Inline Code |
| `⌘⇧L` / `⌘⇧K` | Insert Checklist (`- [ ] `) / Table |
| `↑` / `↓`, then `↩` or `⇥` | Pick a Suggestion (math, `[[` links and `/` commands). `Esc` closes the list |
| `⇥` / `⇧⇥` in an equation | Next / Previous Blank |

</details>

## Contributing

Free and open source. Fork it, fix it, open a pull request. You'll be helping students study better.

**Contributors**

- [Eugene Moy](https://github.com/wushugene): translation, pods, and intense bug hunting
- [Akram](https://github.com/M-Akram-H): maintaining the [Windows and Linux version](https://github.com/M-Akram-H/PreviewPlusPlus-Rust)

Preview++ is a modular Swift 6 package built on Apple's own frameworks. [Architecture.md](Architecture.md) has the module map and technical decisions, [CONTRIBUTING.md](CONTRIBUTING.md) the PR guidelines, and [AGENTS.md](AGENTS.md) the rules for coding agents.

```zsh
swift build -c release
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## License

- **v2.0 and later:** Licensed under [GPL-3.0-or-later](LICENSE).
- **Up to v1.4.0 (Build 4):** These versions, up to commit [`f602116`](https://github.com/CptChangotra/PreviewPlusPlus/commit/f602116e50704c6548a982181608a66ae923d9cb), remain under the MIT License.
- **Trademarks:** The Preview++ name, logo, and app icon are reserved. See [TRADEMARKS.md](TRADEMARKS.md).
- **Third-party libraries:** Includes `swift-markdown` (Apache 2.0). See [NOTICE.md](NOTICE.md).
