# How far the port is

Preview++ for Fedora is meant to be the same app as the one for macOS: the same design, the same
names, the same behaviour, written in Rust. This list compares the two, part by part. It is the place
to look before calling something finished, and to tick off what gets done.

- **Same**: carried over from the Swift source and compared with it.
- **Works**: does its job, but has not been compared in detail yet.
- **Partly**: works, but something named here is missing.
- **Missing**: there is nothing yet.

## The window

| Part | Swift, in `Sources/PreviewApp` | Rust, in `crates/ui/src` | State |
| :--- | :--- | :--- | :--- |
| Islands, colours, light and dark | `ThemeHelpers`, `WorkspaceWindowView` | `shell`, `styles` | Same, see “Stand-ins” |
| Tab strip and tab menu | `TopTabBarView`, `TabStripDragController`, `ContextMenuBuilders` | `shell/tabs` | Works, with dragging, dropping into a split view, overflow and groups |
| Split panes, panes without room | `WorkspaceWindowView+Layout`, `SplitPaneLayoutCalculator` | `shell/panes`, `state/splits`, `model/session` | Same |
| Tab switcher | `TabSwitcherOverlayView` | `overlays/switcher`, `state/switcher` | Same. Browsers keep Ctrl+Tab for themselves |
| Pills above a document | `NavigationPillView`, `WorkspaceDocumentControls` | `shell/pills` | Same |
| Menus and shortcuts | `PreviewCommands` | `commands` | Same, but for the list under “Decided differently” |
| Quick open | `QuickOpenAddressBar` | `overlays/quick_open` | Works, with the search on the whole computer |
| Search in the workspace | `WorkspaceContentSearchView` | `overlays/search` | Works, with options, file types and copying |
| Shortcut guide | `ShortcutGuideView` | `overlays/shortcuts` | Same |
| Settings, six tabs | `SettingsView` | `overlays/settings` | Same |
| Ask | `AskButton`, `+Ask` | `ask` | Works |
| Welcome screen | `WorkspaceWindowView+Startup` | `shell/welcome` | Works, with recent files, books and the countdown |
| Bar and islands in full screen | `WorkspaceWindowView+FullScreen` | `shell/frame/full_screen` | Works |
| Several windows, windows without a workspace | `AppCoordinator+Windows` | `state/window`, `desktop/window` | Works |
| Tab groups | `NewGroupSheet`, `WorkspaceStore+Groups` | `state/groups`, `shell/workspaces` | Works |
| Terminal | `PreviewTerminal`, `TerminalPanelView` | `terminal` | Works, in the desktop app only |
| Picture in Picture | `PictureInPictureView` | `shell/floating` | Works: details not compared |
| Tour | `TutorialCardView` | `tour` | Works |
| Own window frame with buttons in the island | `WindowChromeConfigurator` | `shell/frame`, `desktop/window/frame` | Works |
| Files dropped on the window | `WorkspaceWindowView`, `SidebarDropTargets` | `state/dropped` | Works |

## The left island

| Part | Swift, in `Views/Sidebar` | Rust, in `crates/ui/src/sidebar` | State |
| :--- | :--- | :--- | :--- |
| Files | `SidebarFileTreeRows` | `files` | Works, without Share, and Open With has no app icons |
| Pages | `PDFPagesGridSpaceView` | `pages` | Same |
| Highlights and notes | `NotesAndHighlightsSpaceView` | `notes` | Same |
| Sections | `TableOfSectionsSpaceView` | `sections` | Same |
| Tabs | `VerticalTabsSpaceView` | `tabs` | Works: rows swap while dragging, the original draws a line |
| Moving through a list with the keyboard | `SidebarKeyList` | `steering` | Works |

## Notes

| Part | Swift, in `Sources/PreviewMarkdown` | Rust | State |
| :--- | :--- | :--- | :--- |
| Editor that shows the finished note while typing | `Editor/MarkdownEditorCoordinator+Live`, `MarkdownSyntaxHighlighter` | `live`, `ui/notes/editor` | Same |
| PDFs inside a note | `EmbeddedPDF`, `EmbeddedPDFWebBridge` | `ui/notes/embeds` | Works, with resizing, selecting and highlighting |
| Lists, pairs, completion | `MarkdownList`, `MarkdownPairs`, `MarkdownAutocompleteEngine` | `ui/notes` | Same |
| Reading view, callouts, tables, code colours | `Rendering`, `CodeSyntaxHighlighter` | `markdown`, `highlight` | Same |
| Formulas | `Math` | `latex`, `ui/notes/math` | Same, and more: library and checker |
| Print and export as PDF | `MarkdownPrintSheetView`, `MarkdownPDFExporter` | `ui/print`, `desktop/window/printer` | Same, without the field for an author |
| Vim keys | `VimKeys`, `VimMotions`, `VimTextView` | `vim`, `steering` | Works |

## PDF

| Part | Swift, in `Sources/PreviewPDF` | Rust | State |
| :--- | :--- | :--- | :--- |
| Reading, zoom, dark pages, selection | `PDFCanvas` | `pdf`, `ui/pdf` | Works |
| Highlight, underline, strike through, notes, ink, eraser | `PDFDocumentEngine+Annotations`, `PDFInkEraser` | `pdf/annotations`, `ui/pdf` | Works |
| Text boxes | `TextBoxController`, `TextBoxSettingsView` | `fonts`, `ui/pdf` | Works, with fonts, styles, frames, fills and defaults |
| Pictures on a page | `ImageObjectController` | `ui/pdf` | Works, with rotating, cropping and layers |
| Signatures | `SignaturePadView`, `SavedSignature` | `overlays/signature`, `state/signatures` | Works |
| Pages: add, delete, move, merge, extract, slide in | `PDFDocumentEngine+Pages` | `pdf/pages` | Works |
| Redaction | `PDFRedaction` | `pdf`, `ui/pdf/redaction` | Works |
| Export flattened, convert to Markdown | `WorkspaceSessionController+DocumentExport` | `pdf`, `state` | Works |
| Rail with thumbnails | `MarkdownWorkspaceView`, settings | `ui/pdf` | Works |

## Books, pictures, graph, other files

| Part | Swift | Rust | State |
| :--- | :--- | :--- | :--- |
| Books | `EPUBReaderView`, `EPUBAppearancePanelView` | `epub`, `ui/book` | Works, with the search through a whole book and Copy with Source |
| Pictures | `ImageViewerView` | `pictures`, `ui/picture` | Works, HEIC and TIFF included |
| Graph | `WorkspaceGraphView`, `GraphLayoutEngine` | `graph`, `ui/graph` | Same |
| Rich text | `RTFDocument` | `rtf`, `ui/notes/rich` | Works. Files with tables or footnotes are read-only |
| JSON | `PlainTextDocumentView` | `ui/notes/json` | Works |
| Previews in the file manager | `PreviewQuickLook` | `glance`, `packaging/fedora` | Works: tried without a real file manager |

## Command line and system

| Part | Swift | Rust | State |
| :--- | :--- | :--- | :--- |
| `ppp` | `PreviewCLI` | `cli` | Same, and `ppp serve` |
| Links that start with `previewplusplus:` | `AppCoordinator+DeepLinks` | `desktop/handover` | Works: not tried on a real desktop yet |
| Updates | | `update` | Only here |

## Stand-ins

What only exists on a Mac, and what takes its place:

| On macOS | On Fedora |
| :--- | :--- |
| ⌘, ⌥, ⌃⌘X | Ctrl, Alt, Alt+Shift+X |
| Shortcuts that browsers keep for themselves | a second one with Alt, shown in the browser version only |
| Menu bar | the button at the top left, with the same menus |
| Liquid Glass | the same colours with a blurred background |
| SF Symbols | icons that show the same, drawn anew, because Apple's are for Apple's systems only |
| San Francisco, New York | Adwaita Sans, and the system's serif font |
| The system's accent colour in links | a quiet blue |
| Reveal in Finder | Show in Files, or Download in a browser |
| ⌥⌘←/→, taken by other uses of Ctrl+Alt | Alt+Shift+←/→ |

## Decided differently

Everywhere:
- A workspace always has a folder. On macOS it can do without.
- A tag becomes part of a file's name, as on macOS: “Essay #todo.md”. Here, links still find such a note
  by its name without the tag.
- Shift+Click chooses several files in a row, Alt+Click single ones, the middle button opens a new tab.
- Hidden islands wait in the outermost 6 pixels, not 14, because scroll bars are always visible here.
- On a phone, in the browser version, the islands lie on top of the document for want of room.
- Split views stop where a pane would get too narrow, and say so.
- In full screen the bar opens at the very top, because there is no menu bar above it.
- The window has the buttons of other windows on GNOME, on the right: minimize, maximize and close. Full
  screen is F11 and in the View menu.
- The window can be moved by every empty spot at its upper edge, and some of it stays empty however many
  tabs there are. A double click there maximizes it.
- The search on the whole computer looks at documents, desktop and downloads first, then at the rest of
  the home folder, four folders deep. In a container it stays in the documents.

PDFs:
- Slide In copies the chosen PDF into the workspace first.
- Whatever makes a new file asks for its name and folder in one dialog. A name that is taken gets a number.
- Colours are chosen in a small window of the app. “More Fonts…” is left out.
- Fonts that are missing are replaced by similar ones.
- Marks can be selected and deleted by clicking on them.

Notes and rich text:
- Printing asks for a title but not for an author, which a printer's dialog cannot store.
- The width in `![[file.pdf|300]]` only changes the picture that is shown before the PDF is loaded.
- Rich text with tables or footnotes opens read-only. On macOS, saving it loses them.
- Vim keeps Ctrl+W, D, U, F, B and R only while nothing is being typed.

Books:
- Three clicks and a highlight mark that paragraph only. On macOS, the first words of the next one
  are marked as well.

Pictures:
- HEIC needs a decoder from RPM Fusion, `libheif-freeworld`. Without it the app says so.
- Text in SVG pictures is not recognised.

Files from elsewhere:
- The desktop app opens dropped PDFs where they lie. Other kinds are copied into the workspace. A
  browser copies everything, because it is never told where a file comes from.
- There is no “Share…”, and copied files can be pasted into other programs in the desktop app only.

## Not there

- “Author” in the print sheet, “Share…”, “More Fonts…” and app icons in Open With, for the reasons above.
- A copy of files from elsewhere, for when the original is gone. macOS keeps one in a cache. Here such a
  tab says that its file is missing.

## Only here

The library of formulas and the checker, text recognition from the menu, updates from inside the app, a
switch in the settings that opens new windows in Solo without the countdown, rectangles, ellipses, lines
and arrows as tools of their own, the choice between light and dark, and the version for the browser.
