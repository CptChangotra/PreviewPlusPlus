# Architecture

One server, one interface, two ways to show it:

```text
   browser ──────────┐                       ┌── ppp serve        (crates/cli, in a container)
                     ├── HTTP ── crates/server
   desktop window ───┘                       └── previewplusplus  (crates/desktop, own window)
        │
   crates/ui, compiled to WebAssembly
```

The desktop app is a window around the same server, on a port and with a secret that only it knows.
So there is one interface to maintain, and both versions look and behave alike. What differs is
described by `server::Config`: who may sign in, where deleted files go, and whether there are native
file dialogs.

## The crates

Each has one job. Arrows only point downwards: nothing in a lower row knows about a higher one.

| | Crate | Job |
| :--- | :--- | :--- |
| Programs | `cli` | the `ppp` command |
| | `desktop` | the window, native dialogs, opening files in the running app |
| | `ui` | everything you see. Talks to `server` over HTTP only |
| Server | `server` | routes, access control, open workspaces, undo history |
| | `shell` | a login shell for the terminal |
| | `glance` | the page that a file manager shows of a note or a book |
| Documents | `pdf` | reads, renders, annotates, rearranges and redacts |
| | `fonts` | finds fonts and turns text into shapes for text boxes |
| | `markdown` | outline, links and tags of notes, and their HTML |
| | `live` | draws a note while it is being edited, line by line |
| | `find` | looks for words, with the options of the find bar |
| | `epub` | reads books |
| | `rtf` | reads, changes and writes rich text |
| | `pictures` | turns TIFF and HEIC into what browsers know |
| | `ocr` | reads scans with Tesseract |
| | `links` | which document links to which |
| | `graph` | where the points of the graph lie and how they move |
| | `terminal` | which character is where on a terminal |
| | `vim` | what Vim's keys mean |
| Updates | `update` | finds, downloads, checks and installs newer versions |
| Foundations | `library` | the files: safe paths, tree, saving, trash, watching |
| | `storage` | SQLite: workspaces, tabs, tags, settings |
| | `highlight` | colours source text |
| | `latex` | the library of symbols, puts them into notes, and checks formulas |
| | `model` | the types that server and interface exchange |

`xtask` builds the interface and collects the licenses of the libraries. `packaging` holds the Fedora
package and the plugin for previews in GNOME's file manager. `run.sh` compiles in the same container as
the package and opens the app from `target`.

## Inside the interface

`crates/ui/src` has one folder per part of the window, and one file per part of that:

| Folder | Contents |
| :--- | :--- |
| `state` | what is open, and everything that changes it |
| `api` | one function per request to the server |
| `commands` | what menus and shortcuts do, their names and keys |
| `shell` | the frame around the documents: window buttons, islands, tabs, panes, pills, full screen |
| `sidebar`, `tools` | the left and the right island |
| `pdf`, `notes`, `book`, `picture`, `graph` | one viewer each |
| `terminal`, `tour`, `print` | the terminal, the tour for new users, notes on paper |
| `steering` | moving through lists and pages with the keyboard, and Vim outside of notes |
| `hover` | the preview of what a link leads to |
| `find`, `ask` | the find bar, and questions to a chat site |
| `overlays` | dialogs, quick open, search, settings, tab switcher |
| `widgets`, `browser` | small building blocks |

`styles` has one numbered file per part as well. They are joined in that order. `vendor` contains
MathJax and Mermaid, so that notes look the same offline.

Most files name the Swift file they were carried over from, as in “Swift: TopTabBarView.swift”.
[PARITY.md](PARITY.md) lists what is still missing.

## Places and windows

A `Workspace` (`model/src/workspace.rs`) is any place that has tabs: a folder, a group of files, or a
Solo window with files from anywhere. Each has a session of its own, which says what is open where.

- **A window** has an id in its address, and tells the server which place it shows (`server/src/windows.rs`).
  So `ppp`, links and “Reopen Closed Window” can find it, and two windows do not fight over a session.
- **What is asked from outside** is a `Wish` (`model/src/window.rs`), whether it comes from `ppp`, a
  link or the file manager. `server/src/opening.rs` fulfils it. The desktop app hands it to the instance
  that is running already (`desktop/src/handover.rs`).
- **Files outside of a workspace** can only be read by a place that has them on its list. The server
  checks that for every request.
- **Tabs, panes and split groups** are plain data with rules, in `model/src/session`. The interface
  shows them and says what was dragged where.
- **Picture in Picture** is a small window with a page of its own. On Linux it is an X11 window, because
  Wayland has no way of staying above the others.

## The window of the desktop app

The page draws everything, also the buttons that close the window. It sends words such as `drag` to
the window (`ui/src/browser/frame.rs`, `desktop/src/window/frame.rs`), and hears in events how the
window is shown. Printing goes the same way: the page prepares the sheets, and the window opens the
system's dialog, because WebKit does not let a page print that is still listening to its server.

The terminal is a shell of the server's crate `shell`. Its characters travel over a web socket,
`crates/terminal` keeps the screen, and the interface draws it. Only the desktop app has it.

## The note editor

The text on screen is always the text of the file. Formatting only adds to it, or hides signs such as
`**` until the cursor comes near.

1. `ui/src/notes/editor` turns keys, mouse and clipboard into changes of the text. The browser changes
   nothing by itself.
2. `live::parse` finds the parts of the note, `live::draw` makes one row of HTML of each line.
   Formulas, tables, pictures and other blocks take the place of their lines while the cursor is away.
3. `editor/page.rs` swaps the rows that have changed and puts the cursor back. `js/editor.js` translates
   between places on the page and places in the text.

What cannot be drawn on the page itself, such as an embedded note, is asked from the server once and
kept.

## Other documents

- **Books** are shown chapter by chapter in a frame. Scripts in a book never run: its pages carry a
  policy of their own. `js/book.js` marks passages, follows links and passes on keys and the pointer.
- **Rich text** is a text with stretches of looks (`crates/rtf`). The interface edits both
  together, and writes the file from them.
- **PDFs in a note** are the ordinary viewer in a smaller frame (`ui/src/pdf/embedded`).
- **Previews in the file manager** come from `ppp glance`, which `packaging/sushi` calls.

## Formulas

`crates/latex` knows LaTeX and nothing about the interface. It works on the text of a note:

| Folder | Job |
| :--- | :--- |
| `library` | the symbols one can choose from, and the search |
| `generate` | puts a symbol where the cursor is, with braces, dollar signs and boxes where they are needed |
| `read` | goes through a formula like a compiler, checks every part against its type, and says what is wrong |
| `knowledge` | which commands and tables there are, and which parts they take |

What it knows is in text files in `data`, so a symbol can be added without knowing Rust: one line in
`data/library`, written as `library/item.rs` explains. `ui/src/notes/math` shows all of it: panel,
boxes and messages.

The checker has to agree with MathJax, which draws the formulas. `data/compare.html` gives thousands
of correct and broken ones to both and lists where they differ. Use it after changing `read` or
updating MathJax.

## Updates

`crates/update` is the only code that talks to the internet by itself, and only to GitHub.

| File | Job |
| :--- | :--- |
| `github`, `release`, `version` | the list of releases, and what counts as newer |
| `schedule` | once a day, also when the app is started ten times |
| `folder`, `download` | fetches a package to a folder only the user can open, and checks it |
| `patience` | how long a download waits before it tries to go on without a connection |
| `install` | which kind of installation this is, and how `dnf` replaces it |
| `updater` | the step an update has come to. Everything goes through it |

A download can be paused, and waits by itself when the connection is lost. What has arrived stays, and
only the rest is asked for. The checksum at the end is still that of the whole file. When GitHub is
there but nothing gets on, the download has failed, and the strip offers to start it again.

The server passes each step on to the windows as an event, and `ui/src/shell/update_strip.rs` shows it.
Whatever a restart would interrupt takes a `Hold` (`ui/src/state/holds.rs`). While there is one, the
app only starts again when the user says so. New features that work in the background need one, too.

`desktop/src/restart.rs` starts the new version, which waits until the old one is gone.

## Rules that must hold

**Files are safe.**
- Paths inside a workspace go through `library::Folder`, which refuses everything that leads outside,
  symbolic links included.
- Every change names the version of the file it was made for, a fingerprint of its content. If the
  file has changed since, the server answers with a conflict and writes nothing.
- Files are written next to the original and then swapped in, so that a crash leaves the old one.
- What comes from outside is copied, never moved. What is deleted goes to a trash.

**Nobody else gets in.**
- Without a password, the server only answers to local names and refuses to start on a public address.
- Requests that change something must come from the app's own page.
- The interface may load nothing from the internet. Its content security policy enforces that.

**Updates are only installed when they are certain to be ours.**
- Lists and packages come over HTTPS, from this project's releases and nowhere else.
- A package without a SHA-256 from GitHub is refused, like one that does not match it.
- `--updated-from` and the last word of `--version` stay as they are. Versions that people have
  installed rely on them to start the next one.

**Positions in a PDF** are in points from the top left corner of the page as displayed. Only
`pdf::space` knows about rotation, and that PDF files count from the bottom.

**Changing the database** means appending to `MIGRATIONS` in `storage`. Published entries never change.

## Following a highlight through the app

1. `ui/src/pdf/pointer/` turns the mouse movement into a text selection, `actions.rs` into a `Draft`.
2. `ui/src/pdf/document.rs` shows it at once and queues it. `api/pdfs.rs` sends it with the version it
   was made for.
3. `server/src/routes/pdfs.rs` checks the version and passes it to `pdf::annotations`, which writes a
   standard annotation that other PDF readers show as well.
4. `library` swaps the new file in. The watcher notices, and `/api/events` tells every open window.
