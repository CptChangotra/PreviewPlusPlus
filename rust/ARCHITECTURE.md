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
| Foundations | `library` | the files: safe paths, tree, saving, trash, watching |
| | `storage` | SQLite: workspaces, tabs, tags, settings |
| | `highlight` | colours source text |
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
