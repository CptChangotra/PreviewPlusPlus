# Preview++

Read and annotate PDFs, and write linked notes next to them. Preview++ opens a folder of PDFs,
Markdown notes, EPUB books, rich text and pictures as one workspace. Everything stays on your computer
and works without an internet connection.

This is Preview++ for **Fedora 45** and for the **browser**, written in Rust. The macOS app is in the
[folder above](../README.md).

## In the browser, with Docker Compose

```bash
docker compose up --detach --build
```

Then open <http://localhost:8080>. The first build downloads a compiler and takes a while, later
ones only a few minutes.

### Where your data lives

| In the container | On your computer | Contains |
| :--- | :--- | :--- |
| `/documents` | the folder in `PREVIEWPLUSPLUS_DOCUMENTS`, at first `./documents` | your files, exactly as they are. Deleted files wait in `.trash` inside it |
| `/data` | the volume `previewplusplus_data` | open tabs, tags, settings and recognised text |

Both survive `docker compose down`, updates and restarts. Only `docker compose down --volumes`
deletes the second one. Your documents are never part of the container.

### Settings

Copy `.env.example` to `.env`, change it, and run `docker compose up --detach` again.

| Setting | Default | Meaning |
| :--- | :--- | :--- |
| `PREVIEWPLUSPLUS_DOCUMENTS` | `./documents` | The folder to work in. It has to exist |
| `PREVIEWPLUSPLUS_UID`, `PREVIEWPLUSPLUS_GID` | `1000` | The owner of new files, see `id` |
| `PREVIEWPLUSPLUS_PORT` | `8080` | The port in the address bar |
| `PREVIEWPLUSPLUS_PUBLISHED_ON` | `127.0.0.1` | `0.0.0.0` lets other devices in, and needs a password |
| `PREVIEWPLUSPLUS_PASSWORD` | none | Asked for when opening the app |

The app refuses to start when other computers could reach it without a password. The connection
itself is not encrypted, so put a web server with HTTPS in front before opening it to the internet.

## On the desktop, on Fedora 45

This builds a package inside a container, so no compiler is needed on your computer:

```bash
docker build --file packaging/fedora/Dockerfile --output packages .
```

```bash
sudo dnf install ./packages/previewplusplus-*.rpm
```

The package is made on your computer and carries no signature, so `dnf` mentions that and `rpm -i`
refuses it. The build takes about ten minutes the first time.

The desktop app keeps its own data in `~/.local/share/previewplusplus` and moves deleted files to the
system's trash. Scanned pages can be read when `tesseract` is installed. In GNOME's file manager, the
space bar shows notes and books at a glance.

### Updates

Once a day the app asks GitHub for the list of releases, and shows a strip at the lower edge when
there is a newer version, pre-releases included. “Download and install” does the rest: it downloads
while you go on working, checks the file, asks for your password, and starts again with the same
documents. If something is unsaved or unfinished, it waits for you to press “Restart and install”.

- **Asking right away:** the menu at the top left, File, “Check for Updates…”.
- **While it downloads:** “Pause” and “Resume” do what they say. If the internet goes away, the
  download waits and goes on by itself. What has arrived is kept until the app is closed.
- **Turning it off:** Settings, Updates, “Automatically check for updates”. Then the app never
  asks by itself.
- **What GitHub sees:** a request like that of any browser, with the version of the app. Nothing about
  you or your documents is sent.

In a container, or when built from source, the app only says that there is something newer. Get the
new source and run the command from above again. Versions 0.1.0 and 0.2.0 cannot update themselves
yet, so the first version that can has to be installed by hand.

## Formulas without knowing LaTeX

- **From the library:** choose “Formulas and Symbols” in the menu or beside a note, and click on
  a symbol. There are about 850, from `√` to chemical formulas, and the search finds them by what they are
  called: “root”, “implies”, “for all”.
- **While typing:** write `/` and a word, such as `/fraction`. Inside a formula the word alone is enough.
- **Filling it in:** boxes show what is still missing. Tab goes to the next one, Shift+Tab back.
- **Mistakes** are marked, with a sentence that says what is wrong and mostly a button that corrects
  it: “\frac needs 2 parts in { }: top and bottom. The bottom is missing.”

Notes contain ordinary LaTeX between `$` signs, so other Markdown apps show the same formulas.

## On the command line

The same commands as on macOS, and `serve`. `ppp --help` lists them all.

```text
ppp lecture.pdf notes.md   open documents in a window of their own
ppp lecture.pdf notes.md -g  open them as a group of tabs
ppp notes/ -w              open a folder as a workspace, with `-t` for this once
ppp -n md "Week 3"         create a note here, or with `pdf` or `rtf` something else
ppp list notes/            list the documents in a folder, as JSON
ppp read lecture.pdf       print a document's text, as JSON
ppp ocr scan.pdf           recognise the text of a scan (needs tesseract)
ppp annotations a.pdf      list highlights, notes and drawings, as JSON
ppp serve --help           run the browser version without Docker
```

`ppp --zsh-completion` prints what Zsh needs to complete all this.

## What differs from the macOS app

- **Redaction** writes a copy in which every page is a picture. Nothing hidden is left in it, and
  its text can no longer be selected.
- **Saving** rewrites the whole PDF, so a digital signature in it is no longer valid afterwards.
- **Encrypted PDFs** can be read but not changed.
- **Rich text** with tables or footnotes can be read but not changed. macOS loses them when saving.
- **Photos in HEIC** need a decoder that Fedora does not include: `libheif-freeworld` from RPM Fusion.
- **In a browser** there is no terminal, and files are copied to the server before they are opened.
- **The design** is that of the macOS app. Fonts, icons and glass effects that belong to Apple are
  replaced by similar ones, and ⌘ becomes Ctrl.
- [PARITY.md](PARITY.md) compares both apps part by part.
- **Windows:** the code is written with Windows in mind and compiles for it. It has not been run
  there, and there is no installer.

## Working on the code

[ARCHITECTURE.md](ARCHITECTURE.md) explains how the parts fit together. This compiles the app and opens
it, with test data of its own, and needs no compiler on Fedora but only Docker:

```bash
./run.sh
```

`./run.sh --help` says what else it can do. For everything below you need Rust 1.92 or newer, a C
compiler, and once:

```bash
rustup target add wasm32-unknown-unknown
```

```text
cargo test                       all tests that run anywhere
cargo test -p ui                 the interface's own logic
cargo xtask ui --debug           build the interface, quickly
cargo run -p cli -- serve --documents documents --data target/data
cargo run -p desktop             needs `webkit2gtk4.1-devel`
cargo clippy --all-targets       hints, there should be none
cargo fmt --all                  formatting
```

[RELEASING.md](packaging/fedora/RELEASING.md) says how to publish a new version, so that installed
apps find it.

## License

GPL-3.0-or-later, like the original. See [LICENSE](LICENSE) and [NOTICE.txt](NOTICE.txt).
