# Obsidian features Preview++ does not have yet

A reference for agents and contributors. **Nothing here is planned or approved.** Build one only when the user asks for it, and follow [CLAUDE.md](CLAUDE.md) (native Swift, offline, simple to use) and [Architecture.md](Architecture.md).

Audio recording and slides were on this list and are now built. See `Sources/PreviewApp/Recording/` and `Sources/PreviewMarkdown/Slides/`.

| Feature | Native in Swift? | Size | Recommendation |
| --- | --- | --- | --- |
| [Bases](#bases) | Yes | Medium | Next, if anything |
| [Canvas](#canvas) | Yes | Big | Only if it would really be used |
| [Web clipper](#web-clipper) | Partly | Medium | Later |
| [Publish](#publish) | Partly | Medium | Skip hosting; a folder export is possible |
| [Sync](#sync) | Yes | Big, risky | Skip. iCloud Drive covers it |
| [Plugins](#plugins) | Not really | Very big | Skip |

## Bases

**What it does:** Shows notes as a table or cards, like a small database. Notes are filtered and sorted by the properties at their top, for example every book with `status: reading`. Obsidian keeps a view in a `.base` file (YAML).

**How it could be built:**
- `WorkspaceLinkIndex` already reads each note's tags and aliases. It would have to keep every property. `MarkdownFrontMatter` parses them for display.
- A SwiftUI `Table` for the view. A changed cell goes back into the note through `AppCoordinator.editNote(at:_:)`, which handles open tabs and changes on disk.
- Read `.base` files, so that views work in both apps.

**Hard parts:** Obsidian's filter and formula language. Start with simple filters (is, is not, contains, before, after) and show what is not understood instead of dropping it.

## Canvas

**What it does:** An endless board for notes, PDFs, pictures and text cards, connected with arrows.

**How it could be built:**
- The file format is open JSON ([JSON Canvas](https://jsoncanvas.org)), so a board can work in both apps. Unknown fields must survive saving.
- A new `DocumentKind` with its own view. The knowledge graph (`Views/Graph/`) already zooms and pans, and could be a start.
- A first version that only shows boards would be much smaller than one that edits them.

**Hard parts:** Smooth zooming with many live documents, editing cards in place, undo, and drag and drop.

## Web clipper

**What it does:** A browser extension that saves a web page as a note.

**How it could be built:** A macOS Share extension in Swift that receives the page from Safari and writes Markdown into a chosen workspace. It would be assembled and signed in `scripts/install.sh`, as `PreviewQuickLook` is.

**Hard parts:** Browser extensions need some JavaScript, which the project rules leave out. Finding the article on a page and turning HTML into Markdown is the real work. Pictures would have to be downloaded, while the app is otherwise offline.

## Publish

**What it does:** Puts notes online as a website. A paid service at Obsidian.

**How it could be built:** Export a folder of HTML files. `MarkdownHTMLRenderer` already makes the pages; links between notes and copied attachments are missing. The user uploads the folder, for example to GitHub Pages.

**Hard parts:** Hosting needs a server or an account elsewhere. Notes can be private, so an export must show exactly which files it contains.

## Sync

**What it does:** Keeps notes the same on every device, encrypted. A paid service at Obsidian.

**How it could be built:** CloudKit. It needs a paid developer account and a signed app, and Preview++ is signed ad hoc.

**Hard parts:** Two devices changing the same note. A mistake here loses notes. A workspace folder in iCloud Drive already syncs today, and `DocumentFileVersion` notices changes from outside.

## Plugins

**What it does:** Lets anyone add features. Obsidian's plugins are JavaScript and use its internals.

**Why not:** They depend on Obsidian's own app and Electron, so they can't run here. An own system would need an API that has to stay stable for years, and would run other people's code next to private notes. Coding agents in the terminal (`⌘J`) with `ppp` cover many of the same wishes.
