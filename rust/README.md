# Preview++

Read and annotate PDFs, and write linked notes next to them. Preview++ opens a folder of PDFs,
Markdown notes, EPUB books and pictures as one workspace. Everything stays on your computer and
works without an internet connection.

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
system's trash. Scanned pages can be read when `tesseract` is installed.

### Updates

Once a day the app asks GitHub for the list of releases, and shows a strip at the lower edge when
there is a newer version, pre-releases included. “Download and install” does the rest: it downloads
while you go on working, checks the file, asks for your password, and starts again with the same
documents. If something is unsaved or unfinished, it waits for you to press “Restart and install”.

- **Asking right away:** the menu at the top left, “Check for updates”.
- **Turning it off:** Settings, “Check for updates each day”. Then the app never asks by itself.
- **What GitHub sees:** a request like that of any browser, with the version of the app. Nothing about
  you or your documents is sent.

In a container, or when built from source, the app only says that there is something newer. Get the
new source and run the command from above again. Versions 0.1.0 and 0.2.0 cannot update themselves
yet, so the first version that can has to be installed by hand.

## Formulas without knowing LaTeX

- **From the library:** press `∑` above a note and click on a symbol. There are about 850, from `√` to
  chemical formulas, and the search finds them by what they are called: “root”, “implies”, “for all”.
- **While typing:** write `/` and a word, such as `/fraction`. Inside a formula the word alone is enough.
- **Filling it in:** boxes show what is still missing. Tab goes to the next one, Shift+Tab back.
- **Mistakes** are marked, with a sentence that says what is wrong and mostly a button that corrects
  it: “\frac needs 2 parts in { }: top and bottom. The bottom is missing.”

Notes contain ordinary LaTeX between `$` signs, so other Markdown apps show the same formulas.

## On the command line

```text
ppp lecture.pdf notes/     open documents and folders in the desktop app
ppp list notes/            list the documents in a folder, as JSON
ppp read lecture.pdf       print a document's text, as JSON
ppp ocr scan.pdf           recognise the text of a scan (needs tesseract)
ppp annotations a.pdf      list highlights, notes and drawings, as JSON
ppp new md "Week 3"        create a note, or a PDF with `new pdf`
ppp serve --help           run the browser version without Docker
```

## What differs from the macOS app

- **Redaction** writes a copy in which every page is a picture. Nothing hidden is left in it, and
  its text can no longer be selected.
- **Text boxes** show western letters only. Others appear as `?` on the page.
- **Saving** rewrites the whole PDF, so a digital signature in it is no longer valid afterwards.
- **Encrypted PDFs** can be read but not changed.
- **Not included yet:** Vim keys, picture in picture, RTF, HEIC and TIFF files, Quick Look, the
  built-in terminal, and temporary workspaces.
- **Windows:** the code is written with Windows in mind and compiles for it. It has not been run
  there, and there is no installer.

## Working on the code

[ARCHITECTURE.md](ARCHITECTURE.md) explains how the parts fit together. You need Rust 1.92 or newer,
a C compiler, and once:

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
