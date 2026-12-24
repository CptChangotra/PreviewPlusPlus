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
| Documents | `pdf` | reads, renders, annotates, rearranges and redacts |
| | `markdown` | outline, links and tags of notes, and their HTML |
| | `epub` | reads books |
| | `ocr` | reads scans with Tesseract |
| | `links` | which document links to which |
| Updates | `update` | finds, downloads, checks and installs newer versions |
| Foundations | `library` | the files: safe paths, tree, saving, trash, watching |
| | `storage` | SQLite: workspaces, tabs, tags, settings |
| | `highlight` | colours source text |
| | `latex` | the library of symbols, puts them into notes, and checks formulas |
| | `model` | the types that server and interface exchange |

`xtask` builds the interface and collects the licenses of the libraries. `packaging` holds the Fedora package.

## Inside the interface

`crates/ui/src` has one folder per part of the window, and one file per part of that:

| Folder | Contents |
| :--- | :--- |
| `state` | what is open, and everything that changes it |
| `api` | one function per request to the server |
| `commands` | shortcuts |
| `shell`, `sidebar`, `details` | the frame around the documents |
| `pdf`, `notes`, `book`, `picture`, `graph` | one viewer each |
| `overlays` | dialogs, quick open, search |
| `widgets`, `browser` | small building blocks |

`styles` has one numbered file per part as well. They are joined in that order. `vendor` contains
MathJax and Mermaid, so that notes look the same offline.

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
| `install` | which kind of installation this is, and how `dnf` replaces it |
| `updater` | the step an update has come to. Everything goes through it |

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
