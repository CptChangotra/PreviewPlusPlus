# Changelog

All notable changes to **Preview++** are documented in this file.

## [Unreleased]

### Fixed
- **Answers open again**: A question with a hidden answer (`<details>`) opens and closes with a click in Live Preview, also in lists, quotes and with empty lines in it. So does a callout whose title takes several lines. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Code and lists inside an answer** stay in one piece, and an answer inside another no longer spills out of it. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **All callouts are drawn**: Types such as `[!my-note]` or `[!question|wide]`, and callouts in lists. Pictures in callouts are shown. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Links** to addresses with brackets, such as many Wikipedia pages, open the right page. `<https://…>`, plain web addresses, `[text][name]` and `<a>` are links in Live Preview. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Live Preview shows what the reading view shows**: Underlined headings, `## Title ##`, `* * *`, numbered tasks, nested quotes, `<sub>`, `<kbd>` and similar, colored text, and code or links that go on in the next line. Comments are hidden while reading. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Bold in headings** keeps the size of the heading, and italic within bold stays bold. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **`H<sub>2</sub>O`** and other numbers between tags are no longer garbled. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Code in a list** no longer swallows the rest of the note when it is indented by one space. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Line breaks** (`<br>`) end the line in Live Preview, also amid a sentence, in lists and in tables. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Very long notes** are drawn in full while reading. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Typing `* * *`** no longer adds a fourth star. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Notes with thousands of `>` or `**` in a row** no longer crash the app. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **A link in a pinned tab** opens in a new tab, so the pinned tab keeps its file. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Large pictures** land where you pasted them, also when you keep typing. Before, they could replace what you typed. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Pictures in a new note** are kept when saving it fails and you try again. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Language names** in messages about translating and transcribing are in English like the rest of the app. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Files dropped from outside the workspace are copied**: The original stays in its folder. Notes, pictures and books used to be moved. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Renaming a file updates more links**: `[name]: Note.md`, `<a href="Note.md">`, `<img src="chart.png">` and links with code or a picture in their text. They also count as backlinks. — by [Vaasu Changotra](https://github.com/CptChangotra)

## [2.3.2] - 01-01-2027

### Fixed
- **Text boxes in PDFs are never lost**: What you are still typing is kept when you open another file, close the tab or window, or quit. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **The right book opens**: `Dune [1].epub` could show `Dune 1.epub` instead. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Search in books finds more**: Words with hidden hyphens, words with accents, and words in tables and lists. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Characters such as ’ and é** in books are read correctly everywhere. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Bookmarks of deleted PDF pages** are no longer saved as bookmarks that lead to page 1. Undo brings them back. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Saving keeps Finder tags** and the date a file was created. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Undo after moving to the Trash** brings the file back, in the right order with your other edits. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Notes with a dot in their name**, such as `[[Release 1.2]]` or `[[Node.js]]`, can be linked, and clicking a missing one creates it. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Underlined headings** are in the outline and start a new slide. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Tables right under a line of text** are drawn in the reading view. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Many small fixes while writing**: Lists, links, bold and italic, footnotes, formulas, Vim keys, templates and the colors of code. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Pinned tabs** stay pinned when you reopen them, and opening a file no longer replaces one. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **The graph** shows a missing note once, however it is linked. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **`ppp`** opens and reads books stored as folders. — by [Vaasu Changotra](https://github.com/CptChangotra)

## [2.3.1] - 01-01-2027 (Build 2)

### New in Build 2
- **Drop a file anywhere in an open folder** to put it there, not only on the folder's name. The folder's files are tinted while you drag. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Mermaid diagrams in Live Preview**: A `mermaid` block draws as you edit, as in the reading view. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Clearer state diagrams**: State names are centred and arrows no longer strike through their labels. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Dragging from Finder keeps working**: A drag that ended over an open PDF could stop later drops until you restarted. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **No more grey window** after clicking a glass panel from another app. — by [Vaasu Changotra](https://github.com/CptChangotra)

## [2.3.1] - 30-12-2026

### Fixed
- **Sharper dark pages**: Text in dark PDFs is now white and as crisp as on light pages. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Highlights, underlines, selected text and search results on dark pages** are clearly visible, and their text stays white. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Black text boxes, drawings and shapes on dark pages** are shown in white. The file keeps its colors. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **New text boxes with a dashed border** show up in the right place on cropped and rotated pages. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Text boxes move live**: The text follows the pointer, not just the outline. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Text boxes from other apps keep their look**: Moving one changes nothing, and editing starts from the font, size and color you see. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Faster launch**: The first window no longer waits for iCloud to answer about files that were moved or deleted. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Less memory**: Switching between PDFs needs about 40–50% less memory at its peak, and about 40–70 MB less once it settles. — by [Vaasu Changotra](https://github.com/CptChangotra)

## [2.3.0] - 30-12-2026

### New shortcuts
| Shortcut | What it does |
| --- | --- |
| `⌘O` | Search inside every file in the workspace (was `⌘⇧F`, now removed). `⌫` with an empty query searches your whole Mac |
| `⌘⇧O` | Open files in Solo windows, or a folder as a workspace |
| `⌃⌘R` | Start or stop recording into the open note |
| `⌥⌘P` | Present the note as slides |
| `⌘K` | Now also runs commands: type a name, press `↩` |

### Record a lecture, present a note
- **Record Audio (`⌃⌘R`)**: Records into the open note while you write or switch tabs. The recording lands at the end of the note and survives a crash. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Transcripts**: What was said appears under the recording, with times, so an agent in the terminal can turn it into notes. Apple's speech models do it on your Mac. Pick the language while recording or in **Settings → Markdown**. Needs AI features turned on, which picking a language does for you. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Transcribe Recording** in the Markdown menu does the same for any sound file in a note. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Present as Slides (`⌥⌘P`)**: `---` between blank lines starts a new slide. Without any, each heading gets one. — by [Vaasu Changotra](https://github.com/CptChangotra)

### Notes, now complete
- **Drop any file into a note**: PDFs, pictures, sound and video show right there. Everything else, such as Word files, ZIPs and other notes, becomes a link. Files from outside are copied into the workspace. `⌘V` works too. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Notes inside notes**: `![[Note]]`, `![[Note#Heading]]` and `![[Note#^block]]` show that note, section or paragraph. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Link to a paragraph**: Type `[[Note#` for its headings or `[[Note#^` for its paragraphs. Aliases and `#tags` are suggested as well. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Links to other apps' files** open in their app. Scripts and apps are only shown in Finder. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Daily notes and templates**: Open today's note from the File menu and insert templates from the Markdown menu. Set both up in **Settings → Markdown**. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Move a selection to a new note**, with a link left in its place. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Fold headings** with the arrow beside them. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Outgoing links, unlinked mentions and all tags** are in the right sidebar. One click turns a mention into a link. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **`⌘K` runs commands**: Search for any menu command and press `↩`. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Comments and quick footnotes**: `%%only for you%%` and `^[written in place]`. — by [Vaasu Changotra](https://github.com/CptChangotra)

| Type this | To get |
| --- | --- |
| `![[Note]]` | Another note shown inside this one |
| `![[Note#Heading]]` | Only that section |
| `[[Note#` | Suggestions for its headings |
| `[[Note#^` | Suggestions for its paragraphs |
| `#` and a letter | Tag suggestions |
| `%%text%%` | A comment only you see while editing |
| `^[text]` | A quick footnote |

## [2.2.0] - 30-12-2026 (Build 4)

### New in Build 4: your workspaces in the Dock
- **Open a workspace from the Dock**: Right-click the Dock icon and pick a workspace, even while Preview++ is closed. Choose which ones appear in **Settings → Workspaces**. For the closed app, keep Preview++ in the Dock; after updating, the menu can take until your next login to appear. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Blue glass in the app icon**, in light and dark. — by [Vaasu Changotra](https://github.com/CptChangotra)

### New in Build 3: a new icon
- **A new app icon**: The `++` now sits inside a bigger, all-metal magnifying glass, in light and dark. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **No more icon inside an icon**: macOS 26 drew the old one as a small tile on a bigger tile. The new one fills the whole tile. — by [Vaasu Changotra](https://github.com/CptChangotra)

### New in Build 2: the basics, now complete
- **PDF forms are saved**: What you type or tick in a form is now kept in the file. Before, it was lost when you closed the tab. Fields are shaded light blue so you can see where to type; the shading is never saved or printed. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Forms with switches**: Buttons that show or hide parts of a PDF now work, such as the holidays in a calendar. They keep working after you save, also in other PDF readers. Fields under such a part can be typed into directly. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Find and Replace (`⌥⌘F`)**: Replace one match or all of them in notes, text, RTF and JSON files. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Go to Page (`⌃G`)**: Type a page number, or click it in the page control. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Bookmarks**: Right-click a PDF page or a paragraph in a book to mark it, then find it in Highlights & Notes (`⌥3`). `⌃⌘⇧B` marks the current PDF page. PDF bookmarks are saved in the file, so other readers show them too. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Password-protected PDFs**: Annotate them once unlocked, if their author allows it. The password stays. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Crop images**, or rotate one and press `⌘S` to keep it that way. `⌘Z` brings the original back. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Open Recent** is in the File menu. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Code and CSV files** open as plain text. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Translate notes and text files**: Markdown, text and RTF files can now be translated beside the original, like PDFs. — thanks to [Eugene Moy](https://github.com/wushugene) [#50](https://github.com/CptChangotra/PreviewPlusPlus/pull/50)

### Now on Windows and Linux too
- **A Rust version of Preview++**: [Get it here](https://github.com/M-Akram-H/PreviewPlusPlus-Rust). — thanks to [Akram](https://github.com/M-Akram-H)

### Your shortcuts have moved
`⌘⌥←` / `⌘⌥→` now switch tabs. Changing the PDF view, and switching Edit / Read Only, is now `⌘⌥↑` / `⌘⌥↓`. Book chapters are still on `⌘↑` / `⌘↓`. — by [Vaasu Changotra](https://github.com/CptChangotra) [3e221fc](https://github.com/CptChangotra/PreviewPlusPlus/commit/3e221fc)

### Read a PDF in another language
- **Translate PDF**: The translation opens in its own tab, made on your Mac with Apple's translator. Drag it beside the original and the two scroll together. Turn AI features on first, in **Settings → AI**. — thanks to [Eugene Moy](https://github.com/wushugene) [#29](https://github.com/CptChangotra/PreviewPlusPlus/pull/29)
- **Coming in 2.2.1**: Translation for EPUB and other formats.

### Books, notes and folders stay connected
- **Pods**: Add a trusted folder from outside your workspace. Search and Quick Open include it, and your notes can link into it. Click **Add Pod** at the top of the sidebar. — thanks to [Eugene Moy](https://github.com/wushugene) [#26](https://github.com/CptChangotra/PreviewPlusPlus/pull/26)
- **Rename without breaking links**: Rename, move or tag a file and every `[[link]]` to it changes with it. — thanks to [Eugene Moy](https://github.com/wushugene) [#30](https://github.com/CptChangotra/PreviewPlusPlus/pull/30)
- **Your highlights move with the book**: A renamed or moved book keeps its highlights, notes and reading place. — thanks to [Eugene Moy](https://github.com/wushugene) [#12](https://github.com/CptChangotra/PreviewPlusPlus/pull/12)
- **Links to the exact passage**: `⌃⌘C` now works on text in an EPUB, and the copied link opens that very passage. — thanks to [Eugene Moy](https://github.com/wushugene) [#3](https://github.com/CptChangotra/PreviewPlusPlus/pull/3), [#9](https://github.com/CptChangotra/PreviewPlusPlus/pull/9)
- **Quotes name the real chapter**: A copied quote uses the chapter's title in the book. — thanks to [Eugene Moy](https://github.com/wushugene) [#27](https://github.com/CptChangotra/PreviewPlusPlus/pull/27)
- **Back returns you to your line**: Following a link inside a book changes the chapter, and Back returns to the exact spot. — thanks to [Eugene Moy](https://github.com/wushugene) [#8](https://github.com/CptChangotra/PreviewPlusPlus/pull/8)

### Tabs and focus
- **Drag tabs between windows**: Move a tab to another window, or pull it out into a new one. It arrives with its page, zoom, unsaved edits and undo history. — by [Vaasu Changotra](https://github.com/CptChangotra) [#43](https://github.com/CptChangotra/PreviewPlusPlus/pull/43)
- **Focus Mode (`⌃⌘B`)**: Hides the tabs, side panes and buttons. Point at the top edge to bring them back. — by [Vaasu Changotra](https://github.com/CptChangotra) [#44](https://github.com/CptChangotra/PreviewPlusPlus/pull/44)

### Light and dark, your way
- **A look for each kind of file**: Choose Light, System or Dark for PDFs, Markdown, text files, images and EPUBs, in **Settings → Views**. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **A smooth wave**: Switching between light and dark now sweeps down the page in PDFs, EPUBs and notes. — by [Vaasu Changotra](https://github.com/CptChangotra) [#42](https://github.com/CptChangotra/PreviewPlusPlus/pull/42), [#45](https://github.com/CptChangotra/PreviewPlusPlus/pull/45)
- **No more white flash**: Dark PDF pages no longer flash white when you scroll or switch tabs. — by [Vaasu Changotra](https://github.com/CptChangotra) [#41](https://github.com/CptChangotra/PreviewPlusPlus/pull/41)

### Find things faster
- **Every highlight in one list**: **Highlights & Notes** (`⌥3`) can now show the whole workspace, not just the open file. — thanks to [Eugene Moy](https://github.com/wushugene) [#15](https://github.com/CptChangotra/PreviewPlusPlus/pull/15)
- **Peek at a PDF link**: Hold `⌘` and point at a link to a figure, footnote or citation to see it without leaving your page. — thanks to [Eugene Moy](https://github.com/wushugene) [#14](https://github.com/CptChangotra/PreviewPlusPlus/pull/14)
- **Buttons tell you their names**: Rest the pointer on an icon button to see what it does and its shortcut. — thanks to [Eugene Moy](https://github.com/wushugene) [#17](https://github.com/CptChangotra/PreviewPlusPlus/pull/17)
- **Search from the terminal**: `ppp search` finds text across a folder, and `ppp annotations` now lists book highlights too. — thanks to [Eugene Moy](https://github.com/wushugene) [#16](https://github.com/CptChangotra/PreviewPlusPlus/pull/16)

### Changed & Fixed
- `⌘P` prints EPUB chapters, text and JSON files. — by [Vaasu Changotra](https://github.com/CptChangotra)
- `⌘S` now answers with "Saved" in PDFs and notes. — by [Vaasu Changotra](https://github.com/CptChangotra)
- `⌘F` starts with the text you selected. — by [Vaasu Changotra](https://github.com/CptChangotra) [#53](https://github.com/CptChangotra/PreviewPlusPlus/issues/53)
- A note no longer jumps to the bottom when its file changes on disk. — by [Vaasu Changotra](https://github.com/CptChangotra) [#52](https://github.com/CptChangotra/PreviewPlusPlus/issues/52)
- The pointer no longer flickers over checkboxes in notes, or over fields and pictures in PDFs. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **Settings are tidier**: Panels and Views are now separate, and AI has its own tab. — by [Vaasu Changotra](https://github.com/CptChangotra)
- **About** lists the people who built Preview++. — by [Vaasu Changotra](https://github.com/CptChangotra)
- Pages no longer flicker when a side pane opens or closes. — by [Vaasu Changotra](https://github.com/CptChangotra) [a0a66c8](https://github.com/CptChangotra/PreviewPlusPlus/commit/a0a66c8)
- Returning to a PDF tab draws its pages at once. — by [Vaasu Changotra](https://github.com/CptChangotra) [19e42c6](https://github.com/CptChangotra/PreviewPlusPlus/commit/19e42c6)
- Tabs no longer get stuck after you reorder them. — by [Vaasu Changotra](https://github.com/CptChangotra) [#36](https://github.com/CptChangotra/PreviewPlusPlus/pull/36)
- A PDF layout picked by right-clicking stays when you scroll. — by [Vaasu Changotra](https://github.com/CptChangotra) [#34](https://github.com/CptChangotra/PreviewPlusPlus/pull/34)
- The colour dot shows as soon as you pick a tool. — by [Vaasu Changotra](https://github.com/CptChangotra) [#51](https://github.com/CptChangotra/PreviewPlusPlus/pull/51)
- Fixed a crash after leaving full screen. — by [Vaasu Changotra](https://github.com/CptChangotra) [#46](https://github.com/CptChangotra/PreviewPlusPlus/pull/46)
- Fixed PDF links that could stop working for good after you clicked them or listed them. — thanks to [Eugene Moy](https://github.com/wushugene) [#18](https://github.com/CptChangotra/PreviewPlusPlus/pull/18)
- `⌘F` works in EPUBs, and EPUBs have a thinner scrollbar. — by [Vaasu Changotra](https://github.com/CptChangotra) [2c2585f](https://github.com/CptChangotra/PreviewPlusPlus/commit/2c2585f), [3e221fc](https://github.com/CptChangotra/PreviewPlusPlus/commit/3e221fc)
- Vim search works in visual mode, `Esc` closes the find bar, and headings keep their space above. — by [Vaasu Changotra](https://github.com/CptChangotra) [4c31dd9](https://github.com/CptChangotra/PreviewPlusPlus/commit/4c31dd9)
- `\$` and other escaped symbols no longer show the backslash in Markdown. — thanks to [Eugene Moy](https://github.com/wushugene) [#28](https://github.com/CptChangotra/PreviewPlusPlus/pull/28)
- The full file name no longer opens behind a right-click menu. — thanks to [Eugene Moy](https://github.com/wushugene) [#21](https://github.com/CptChangotra/PreviewPlusPlus/pull/21)

## [2.1] - 21-12-2026 (Build 1)

**Updating from 2.0 or older? Do it by hand one last time:** `brew update && brew upgrade --cask previewplusplus`. A bug kept Preview++ from ever updating itself. It is fixed from this version on.

### Write math without remembering LaTeX
- **Suggestions while you type**: Inside `$…$`, type `\frac`, `/frac` or just `frac`, and a list opens at the cursor. Pick with `↑` / `↓` and `Return`.
- **Plain English works too**: `/belongs to` finds `\in`, and `/multiply` finds `\times` and `\cdot`. More than 600 commands are in there, all offline.
- **Fill in the blanks**: Empty spots show as small boxes. `Tab` takes you to the next one, also in a fraction inside a root inside a sum, and `⇧Tab` goes back.
- **See it before you leave**: Once every spot is filled, the finished equation appears below with "equation ready!".

### Faster notes
- **Link suggestions at the cursor**: Type `[[` and pick a file from the same list, now with the keyboard. `/` commands and checkboxes use it too.
- **No more stray characters**: Typing `)`, `]`, `*` or `$` steps over the one that is already there. `f(x)` stays `f(x)`, and `* item` stays a list.
- **A Vim cursor you can find**: Flat, solid and in the colour of your workspace.

### Preview notes and books in Finder
- **Press space on a Markdown file** to see it formatted, with math and diagrams.
- **Press space on an EPUB** to see its cover, title, author and first chapter.
- Open Preview++ once after updating to turn this on.

### Safer files
- **Books stay books**: EPUBs can no longer run scripts, load anything from the internet, or point to files outside the book. Books that would unpack to an abnormal size are refused.
- **PDF links stay in your workspace**: A link to another file opens in Preview++ if the file is in the same workspace, and nowhere else. Web and mail links work as before.
- **Embedded PDFs** in a workspace note only show files from that workspace.

### Changed & Fixed
- Updates through Homebrew are now found and installed when you quit. A check that fails is repeated at the next launch.
- The start screen says "Solo" instead of "independent", like the rest of the app.

## [2.0] - 20-12-2026 (Build 2)

### Your documents, your agents, one window
- **Terminal (`⌘J`)**: A real terminal opens right under your document, already in your workspace folder. Click the new terminal button above your document, or press `⌥⌘T` for another tab.
- **Put the terminal where you like it**: `⌘J` opens it at the bottom and `⌥⌘J` on the right. You can also drag its top row from one side to the other. Right-clicking the terminal works too. Preview++ remembers the place. The pencil and terminal buttons above your document switch between your tools and the terminal.
- **Bring your own agent**: Run the coding agent you already use beside your lecture slides and notes. It works on the same files you have open, and your note updates while it writes.
- **Built for agents**: The `ppp` command is ready in every terminal, so your agent can work with Preview++ too.

### Ask ChatGPT, Claude or Gemini, for free
- **Ask button**: Stuck on something you are reading? Click the new button beside the terminal. Preview++ copies your document and opens ChatGPT, Claude or Gemini in your browser. Press `⌘V` and type your question. No API key needed.
- **Works with every file**: You get the whole PDF if it is short and the chapter you are in if it is long, the chapter of your book, your whole note or text file, or the words in your image. Scans work too.
- **Select text to ask about it**: Your selection is added to the copied text, so the answer is about that part and still knows the rest.
- **You decide what is sent**: Nothing leaves your Mac until you paste it. Pick the site or turn Ask off in **Settings**.

### Markdown, redesigned in Liquid Glass
- **Your note is the whole page**: Text runs from top to bottom, and every button floats above it in small pieces of Liquid Glass.
- **One pane instead of two**: No more source on the left and preview on the right. Math, tables, images, and code blocks show up right where you write them. Switch between **Edit** and **Read Only** with `⌘⌥←` / `⌘⌥→`.
- **Paste from chatbots without the mess**: Read Only closes up the extra blank lines. Your file stays as it is.
- **Peek at a linked note**: Hold `⌘` and point at a `[[link]]` to see the file without opening it, just like in the left pane.
- **Click a `#tag`** to see every file that uses it.
- **Line numbers and Vim motions**: Both are off by default. Turn them on in **Settings → Markdown**. Vim works in notes, text, RTF and JSON files, scrolls your PDFs, books and images, and moves between panes and folders. `⌘K` lists every key.

### Less switching between apps
- **Picture in Picture (`⌃⌘P`)**: Keep your lecture slides in a small floating window while you work in another app. You can scroll and resize it.
- **New in Build 2**: Open Picture in Picture from the right-click menu of a file or tab. The full file name popup has a cleaner shape.
- **Split panes by dragging**: Pull a tab to the left or right side of your document to read both side by side. In `⌃Tab`, press `S` to split or `W` to close.

### Easier PDFs
- **Better dark mode**: Photos keep their real colours, and dark mode only changes the tab you are in.
- **Sign with a picture**: Import your signature from a PNG, photo, or scan. The paper background is removed for you.
- **Change View**: One click switches between single page, two pages, and continuous scrolling.

### A calmer look
- **Liquid Glass tabs**: The tab bar is now real glass, and your open tab flows straight into your document.
- **More room for your document**: PDFs, books and images fill the window from top to bottom too, with narrower scroll bars.
- **Search that feels the same everywhere**: `⌘⇧F`, `⌃Tab` and `⌘T` now look consistent to each other.
- **New Document (`⌘⌥N`)** opens in the same Liquid Glass panel.
- **Knowledge Graph button** at the top of the left sidebar.

### Changed & Fixed
- The PDF Text Box shortcut is now `⌃⌘T`, because `⌥⌘T` opens a new terminal tab.
- The New Document button now shows its real shortcut, `⌘⌥N`.
- Three and four split panes fit the window properly, and their tab names stay readable.
- Math no longer disappears in split panes, and it lines up with the text in headings.
- Clicking a `[[wikilink]]` opens the note again.
- Switching tabs is faster.
- Preview++ now tells you when something could not be saved, such as a book highlight, signature, tag or group, and warns you at launch if it cannot open your library.
- Preview++ is now licensed under GPL-3.0-or-later. Versions up to 1.4.0 (Build 4) stay under MIT.

## [1.4.0] - 19-12-2026 (Build 4)

### Performance & Energy Efficiency
*Measured locally on Apple M4 Pro (macOS 26.7.4, arm64 Release).*
- **Lower CPU on opening scanned PDFs**: Across alternating release trials on an 18-page image-only PDF, opening CPU dropped from `5.86–6.72 s` to `1.37–2.23 s`.
- **Faster indexing & autocomplete**: Reading prepared autocomplete names for 500 notes dropped from `13.24 ms` to `<0.01 ms`; verifying an unchanged 500-note index dropped from `16.17 ms` to `2.76 ms` (0 revision churn across 4 unchanged scans vs. 4).
- **Bounded dark PDF thumbnail cache**: Retained `8` thumbnails instead of `40` across 40 large dark PDF requests (~`23.6 MiB` vs. ~`118.0 MiB` estimated pixel storage).
- **Quieter file watcher**: Produced `0` refreshes for 12 Git metadata writes and `1` refresh on an atomic note save.

### Interactive Knowledge Graph (`⌘⌥⇧G`)
- **Responsive hover & motion**: Nearby nodes gently react to your pointer and spring back, grow smoothly with magnetic hover before settling steady when targeted, and shift aside dynamically to reveal the focused neighborhood.
- **Connection pulses & label priority**: Hovering a node sends a golden pulse along connected edges while prioritizing labels for the focused note and its direct connections.
- **Idle-friendly, accurate & accessible**: Animation stops consuming frames once motion settles, hit testing tracks animated node positions, and **Reduce Motion** preserves highlighting without movement.
- **Faster dense-graph rendering**: Median offscreen hover-rendering improved from `20.50 ms` to `1.50 ms` (**13.7× faster**) at 600 nodes and `8.77 ms` to `4.94 ms` (**1.8× faster**) at 2,400 nodes (`0.98 ms` → `0.97 ms` at 36 nodes).

### Markdown Editor, Citations & Search
- **Refined Dark-mode math & code blocks**: Lowered dark-mode code block contrast (`white` at `0.045` alpha instead of `#0D1017` at `0.75`), softened dark-mode inline code background (`0.065` alpha) and desaturated code syntax colors, and gave math blocks muted lavender text and tint while keeping Light mode unchanged.
- **Spell check ignores math & code on initial open**: Overrode `MarkdownNSTextView.setSpellingState(_:range:)` and synced cached ignored ranges so AppKit's background spell checker never draws red underlines under math, code blocks, inline code, LaTeX commands, wikilinks, or URLs—even before clicking to edit.
- **Copy with Source (`⌃⌘C`)**: Copy PDF/EPUB annotations from **Highlights & Notes**, PDF selections, or workspace search results as Markdown citations with links back to the page, chapter, or line. Independent files use relative filenames; external files use plain source labels.
- **Outline & Tasks & Find in Workspace (`⌘⇧F`)**: Jump to headings or tasks and toggle checkboxes directly in Edit/Split mode with Undo support; filter workspace search results by format, navigate with `↑`/`↓`, and open with `Return` or `⌘Return` for a new tab.
- **Plain text (`.txt`) & formatted JSON (`.json`) support**: Open, edit, search, hover-preview, and `ppp read` `.txt` and `.json` files natively. Valid JSON auto-opens in a syntax-highlighted, pretty-printed **Formatted** view (non-destructive) with a **Formatted / Raw** toggle, inline error indicator for invalid JSON, and in-place **Format** (`⌘⌥⇧F`) with Undo and autosave.
- **Unified Split-pane scroll & flicker-free live preview**: Edit + Preview Split mode now uses a single native `NSScrollView` and scrollbar so both panes scroll together seamlessly with zero ping-pong, while incremental DOM diffing and cached offline MathJax/Mermaid renderers eliminate edit-time preview flicker.
- **Code blocks, blockquotes & copy button polish**: Preview code blocks display their language label aligned with a muted native `doc.on.doc` SVG copy icon (hidden on print); `>` blockquotes now stand out with a saturated blue fill and accent bar in both Edit and Preview; unclosed code fences/backticks stay plain text until matched; inline backticks stay softly muted instead of vanishing; and dead-key IME composition (e.g., German keyboard backticks) is no longer clobbered mid-keystroke.
- **Shared-storage transition & New Document cleanup**: Fixed blank editor on `Edit ↔ Split` transitions by detaching only the departing view's `NSLayoutManager`, and restored the streamlined two-card Markdown / PDF layout in the New Document sheet (existing RTF files remain openable).


## [1.3.1] - 17-12-2026 (Build 5)

- **Reduced RAM consumption to half** in a before-and-after check. Reopening an unchanged note reuses its cached HTML.
- **Quick Open focuses the search field** when you press ⌘T. Press ⌘T again to bring the cursor back without clearing your query.
- **Sidebar file names appear after 0.7 seconds** of hovering, including the extension. Hold ⌘ to switch from the name to the file preview without moving the pointer.

## [1.3.0] - 17-12-2026

### Window & Pane Resizing, Performance & Persistence
- **Smooth 60/120 Hz window & divider resizing**: Gated PDFKit tile re-rasterization and zoom write-backs during live window/divider drags, eliminated per-pixel `TitleBarHitRegion` preference storms and redundant cursor-rect invalidations, isolated sidebar width drag state, and debounced WebKit/embedded-PDF resize reflows.
- **Persistent window frames, on-demand workspace restore & recents tables**: Remembers each workspace/group window's frame (clamped onto visible displays when external monitors disconnect), full-screen state, and sidebar/inspector widths. Cold launch opens a lightweight independent window; selecting a workspace or letting the existing 5-second countdown expire restores that workspace's saved tabs and visible documents.
- Independent empty windows display disjoint **Recent files** and **Books** tables with muted remove buttons (`×`)—kept hidden inside workspace windows—and pressing `B` (or clicking the keycap hint) switches the countdown to **Books** and resets the timer.
- **Faster responsiveness & cache-clear recovery**: Moved heavy file-tree scanning, EPUB unpacking, hover-preview decoding, and large-file SHA-256 hashing off the main thread; added cache-clear reindexing progress and status feedback; restored smooth tab-close animations; and eliminated window traffic-light flicker on tab switches.
- Recent files and books are no longer checked during startup or refresh. If a saved item is missing when opened or revealed, Preview++ reports it and removes it from its recent list.

### Markdown Previews & PDF Export
- **Cmd+P paginated Export as PDF**: Opens an offline export sheet with live paginated preview, paper sizes, orientation, margins, title/H1 deduplication, table scaling, code line wrapping, Light/Match App/Print-friendly themes, page numbers/headers, metadata, URL footnotes, and per-workspace remembered options.
- **GitHub-flavoured HTML & table styling**: Renders sanitized HTML blocks (`<details>`, `<div align="center">`, `<kbd>`, `<img>`, tables, etc.) with remote content gated off by default, rounded 8 pt table corners, and a muted **Readable** / **Full width** (`⌃⌘W`) pill toggle remembered per file.

### EPUB Reader, Themes & Annotations
- **Fast single-chapter reader & keyboard navigation**: Displays each EPUB chapter as a full vertically scrolling reading column with chapter, scroll-offset, and CFI position restore across tab switches, reloads, resizes, and relaunches (without jumping when toggling annotation tools). Press `↑` / `↓` to scroll within the chapter, `←` / `→` (or `⌘↑` / `⌘↓`) to switch chapters, and `⌘+` / `⌘-` / `⌘0` to adjust or reset text zoom.
- **Apple Books-inspired themes & appearance**: Added the `Aa` popover with 9 themes (all verified ≥ 4.5:1 text/highlight contrast), font family, size, line spacing, margins, justification, hyphenation, book-style toggle, and per-book persistence across relaunches.
- **EPUB highlights, underlines, strikethroughs & notes**: Reuses PDF markup tools and shortcuts (`⌘⇧H` Highlight, `⌘⇧U` Underline, `⌘⇧X` Strikethrough, `⌘⇧M` Sticky Note, `⌥↑` / `⌥↓` color cycle, `Esc` disarm) with select-or-arm creation, inline note editing/recoloring, full `⌘Z` / `⌘⇧Z` Undo/Redo, SQLite persistence, and chapter jumping from the left **Highlights & Notes** sidebar.
- **Broader EPUB archive compatibility & cache recovery**: Opens EPUBs with nested wrapper folders, case/backslash path variants, missing `META-INF/container.xml` (falling back to the `.opf` package), exploded Apple Books `.epub` directory bundles, non-fatal `unzip` archive warnings, and automatically re-extracts when external cache cleaners prune unpacked chapter or metadata files.

## [1.2.2] - 15-12-2026

### Faster native Command-hover previews
- **Powered by Preview++'s own engines**: Command-hovering files in the sidebar or PDF links in Markdown now renders in-process with Preview++'s native PDF, image, and Markdown/LaTeX/Mermaid renderers instead of macOS Quick Look, making previews appear immediately.
- **Buffer tracking zone & hands-free scrolling**: Moving the pointer from a file across the gap onto the preview keeps the popover open, and once over the preview you can release Command to scroll and read comfortably, with smooth fade-in and fade-out animations (respecting Reduce Motion).

### Split panes, PDF tools & embedded fit
- **Split-pane click & drop behavior**: Single-clicking a file (sidebar, search, Quick Open, or note links) or dropping it onto a pane now opens it in the active/target split pane after silently autosaving any dirty edits or untitled notes, while keeping per-pane Back/Forward history. Clicking a file already open in the other pane focuses that pane, and Command-click, middle-click, or Command-Return opens a new tab.
- **Clean tool deselection**: Re-clicking any active annotation tool (such as Eraser after Text Box), pressing the eraser shortcut, or pressing Escape always returns to default browse/select mode rather than restoring the previous tool.
- **No zoom flash on tab close**: Closing zoomed PDF tabs, split tabs, embedded PDFs, or middle-clicked background tabs hides the closing view immediately before switching selection so no 100% zoom frame flashes.
- **Orientation-aware inline PDF embeds**: Inline PDFs inside Markdown notes now fit height for portrait pages and fit width for landscape or square pages (based on the first displayed page and its rotation), preserve manual zoom across resizes, and refit on double-click or clicking **Fit**.

## [1.2.1] - 14-12-2026

### Paste images straight into notes and PDFs
- **Markdown notes**: Copy a screenshot, photo, or image file and press Command-V in your note to save it cleanly beside your document and insert a standard `![image](...)` link. Unsaved notes hold pasted images temporarily and move them into place with updated links the moment you save. Live preview updates smoothly without jumping your scroll position.
- **PDFs**: Press Command-V on any PDF page to place an image right in view. Drag to move, nudge with the arrow keys, resize from any edge or corner (hold Shift to stretch freely or Option to resize from the center), and rotate freely (or turn 90 degrees at a time with Command-Option-L / Command-Option-R).
- **Non-destructive PDF cropping**: Double-click a pasted image or press Return to crop it. The trimmed-away edges stay tucked inside the saved file so you can readjust or reset the crop even after closing and reopening the PDF. Transparency, wide-color (Display P3) images, large JPEGs, and rotated pages all save and look identical when reopened.

### Faster, smarter PDF Text Box panel
- **Always ready when you need it**: The Text Box panel opens whenever the Text tool is active or one or more text boxes are selected, updating changes across multiple boxes at once and showing mixed indicators when boxes differ.
- **Fonts, sizes, and presets**: Pick from any font installed on your Mac in a searchable dropdown where each font appears in its own typeface, with recent fonts at the top and a shortcut to the Mac Font Panel (`More Fonts…`). Adjust size with `-` / `+` buttons (hold to repeat; Option for half-point steps, Shift for jumps of 10), and save favorite styles with **Set as new default** (`Custom 1`, `Custom 2`, and so on).
- **Readable colors & alignment**: Choose text and fill colors from vertical swatch lists (plus **None** for transparent boxes) with support for transparency and the Mac Color Panel. Preview++ automatically prevents your text color and fill color from matching or blending together, adjusting the contrasting color for you in a single Undo step with a small note explaining why. Alignment offers Left, Center, and Right buttons while leaving any existing justified boxes as they are until changed.
- **Borders & dashes**: Toggle box borders on or off, step border thickness smoothly (remembering your last width when toggled back on), and switch between solid and crisp dashed borders that render consistently across Preview++ and other PDF viewers.

### Changed & Fixed
- **Gallery delete & page tools now always act on the right pages**: Deleting, rotating, duplicating, extracting, or reordering pages in the PDF thumbnail grid now targets the exact pages you clicked or multi-selected—never a neighboring or wrong page—and selects the next page afterward with full Undo/Redo support.
- **Slide in, merge, and gallery drops always copy**: Combining PDFs via **Slide PDF In**, **Merge PDF**, or dropping PDFs into the page gallery now copies pages cleanly without ever moving, modifying, or deleting your original files, and skips or asks for a password on locked files.
- **Drag-and-drop PDFs anywhere else without cluttering folders**: Dropping a PDF on the tab bar, sidebar, or window opens it in a new tab inside that workspace or group without copying the file into your workspace folder. If you close a dropped external PDF, delete the original file on your Mac, and press Command-Shift-T to reopen it, Preview++ still brings it back from a hidden temporary session backup and prompts you to choose a new save location. Non-PDF files continue to behave just as before.

## [1.2.0] - 10-12-2026

### Find what you need
- Press Command-F to find text in a document, or Command-Shift-F to search filenames and contents across your workspace. Results show the matching text and take you to it. Search can match case, match whole words, use patterns, or ignore accents and spacing.
- Search for and select text in scanned PDFs and images. Text recognition runs on your Mac.
- Files and search results sort in the order you’d expect, with File 2 before File 10.

### Take notes and mark up PDFs
- Edits save automatically. New Markdown notes start blank and go into the selected folder, or the workspace’s main folder if none is selected.
- Embed a PDF directly in a Markdown note, choose its starting page, zoom with its own controls, and drag to resize it. Math from Obsidian notes renders offline, including aligned equations, matrices, and custom commands.
- Convert Markdown to PDF and back on your Mac. PDFs exported from Preview++ keep the original Markdown, including headings, lists, code, and equations.
- Preview sticky notes as you type. Text boxes grow to fit, can be resized from either side or the bottom corner, and support named presets. Adjust the drawing brush size, snap annotations into alignment, and erase annotations with Undo. Highlight the same text again to remove the highlight.
- Annotation shortcuts use Control. Press Control-Shift-N for a sticky note. The redaction tool uses a crosshair and covers marked content with solid black in the exported copy.

### Keep your workspace organized
- Tags appear before the file extension. When a file belongs to a workspace, Preview++ can ask where to open it.
- Windows show the active filename, and each tab remembers its own layout. Use Option-Tab or Control-Tab to cycle through open sessions, Command-hover to preview a sidebar file, and Settings to choose what the left pane shows.
- Dock window menus identify each window by its active file, with workspace/group prefixes and only the active split-pane filename.
- The `ppp` command can list files, read text, recognize text in scans, and list PDF annotations. Results are available as JSON for scripts.

### Changed & Fixed
- Tinted both side islands’ Liquid Glass black in dark mode and white in light mode for consistent appearance beside split PDF views.
- Previewed text-box resizing in the live editor without committing bounds until mouse-up, and restored the resize cursor over side handles.
- Let manually resized text boxes grow vertically when text overflows while preserving their width; kept FreeText annotations clickable through scanned-page text selection overlays.
- Matched text-box sizing and editor wrapping, preserved manual sizing across PDF saves, and included bounds and sizing state in edit/resize undo.
- Committed text-box edits on click-away without consuming the click, and placed the caret at the clicked text position when editing an existing box.
- Moved the text-format pane below the full-screen tab toolbar while editing a PDF annotation.
- Entered Text Box mode when clicking an existing text box, while keeping drag-to-move behavior.

## [1.1.0] - 07-12-2026

### Added
- **Inline Markdown Images & Smart Workspace Attachments**:
  - Render workspace-relative Markdown images (`![alt|300](<path>)`), Obsidian embeds (`![[image.png|300]]`), animated GIFs (respecting Reduce Motion), and SVGs inline in both WebKit Preview and live beneath syntax lines in Edit mode (**Settings → Markdown → Live preview in edit mode**), with double-click / Spacebar Quick Look and right-click actions (`Open in New Tab`, `Copy Image Path`, `Reveal in Finder`, `Select Image Syntax`).
  - Drag or paste images directly into workspace notes (or onto the rendered preview): copies atomically into your configured folder (default `attachments/`, or custom folder / same folder as note), links in your preferred format (`![[filename.ext]]` or relative Markdown), deduplicates matching SHA-256 files, resolves collisions (` 1`, ` 2`), avoids copying files already inside the workspace, handles `> 5 MB` transfers off the main thread with undo-safe cancellation, and leaves copied files intact on `⌘Z`.
  - Added **Markdown** settings controls for attachment folder location, link format, Edit-mode live previews, and remote HTTP/HTTPS image loading (blocked by default via dynamic WebKit CSP).
- **Wikilinks, Heading Jumps & Backlinks ("Linked Mentions")**:
  - Indexed workspace notes and attachments off the main thread (`WorkspaceLinkIndex` with `FSEvents` incremental updates and Application Support JSON caching) to resolve `[[Note]]`, `[[Note#Heading]]`, `[[Note|Alias]]`, and `[text](Note.md#heading)` deterministically.
  - Plain click opens/replaces in-tab with per-tab `NavigationHistoryStack` (`⌘[` / `⌘]`) history across notes and `#Heading` jumps, and creates missing `.md` targets on unresolved `[[wikilink]]` clicks; `⌘Click` focuses an existing open tab or opens a new tab.
  - Added a collapsible **Linked Mentions** backlinks section in the Right Inspector (`⌘⌥B`) grouped by source note with line numbers and click / `⌘Click` jumping.
- **Interactive Knowledge Graph (`⌃⇧G`)**:
  - Added native Canvas **Graph View** (**View / Sidebar menu / Workspace context menu** or `⌃⇧G`) supporting Global and Local (`depth 1–3`) neighborhood modes, live search, filter chips (Orphans, Attachments, Unresolved, Top-level folders), Fit All, node drag pinning persisted per workspace, hover neighbor highlighting, keyboard navigation, and a VoiceOver-accessible table toggle.
- **Ayu MiDas Code Syntax Highlighting**:
  - Shared pure-Swift syntax highlighter applying the **Ayu MiDas** palette (`#0d1017` code surface, `#ff8f40` keywords, `#ffb454` Midas gold functions, `#59c2ff` types, `#aad94c` strings, `#d2a6ff` numbers/booleans/nil, `#f07178` tags/properties, `#636d7a` italic comments) in both the live Markdown editor (with Light/Dark appearance adaptation) and rendered HTML/PDF output across Swift, Python, JS/TS, Rust, Go, C/C++, Java/Kotlin, Shell, SQL, JSON, YAML/TOML, and HTML/XML.

### Changed & Fixed
- **Strict Independent-File Boundary**: Enforced `WorkspaceScopeGate` (symlink-resolved and live-evaluated) so independent files outside an open workspace leave image syntax as plain text, keep Graph View disabled with an explanatory tooltip, block external attachment drops/paste with a non-stacking `"Not available for independent files"` prompt (`Open Folder as Workspace` + `OK`), and surface a one-time notice per file when clicking `[[wikilinks]]`.
- **Complete Code-Block Spellcheck Exclusion**: Upgraded `MarkdownSyntaxHighlighter` and editor delegate filtering so macOS spell checking, grammar checking, and auto-correction ignore fenced (` ``` ` and `~~~`, top-level or indented inside lists), standalone indented code blocks, and multi-backtick inline spans—clearing stale `.spellingState` squiggles immediately while keeping nested list item prose spell-checked.

## [1.0.0] - 06-12-2026

### Added
- **macOS 26 Liquid Glass Redesign**: Rebuilt the workspace shell onto native macOS 26 Tahoe Liquid Glass (`GlassEffectContainer`, `ConcentricRectangle` floating left/content/right islands, `.glassEffect(.regular, ...)` overlays and HUD pills) with full dynamic Light & Dark appearance, High Contrast, and Reduce Transparency support, plus automatic system Light/Dark Dock & About icon detection (`AppIcon.icon`).
- **Floating Navigation & Zoom Pill**: Added a per-tab Back/Forward and interactive `Fit · XX%` Zoom pill in the content island header (`⌘←` / `⌘→` and `⌘ö` / `⌘ä`, scoped strictly per tab across PDF pages, EPUB chapters, and Markdown sections).
- **Live Auto-Fit on Resize**: Added persistent per-tab `TabZoomMode` (`.fitWidth`, `.fitPage`, `.custom`) across PDFs and Images with smooth window/sidebar/split resize refit (`⌘0` Fit Width, `⌘⌥0` Fit Page, `⌘⌥1` Actual Size) and stabilized initial PDF window sizing.
- **Draggable PDF Annotations**: Drag and reposition sticky notes, text boxes, stamps, ink strokes, and native shapes across the same page or across pages with live outline feedback and `⌘Z` / `⌘⇧Z` Undo/Redo.
- **Independent Window Auto-Close**: Closing the last open tab on an independent window now closes the window automatically (and quits when it is the last window), while persistent workspace windows stay open.

### Changed & Fixed
- **Undo & Redo (`⌘Z` / `⌘⇧Z`)**: Fixed Markdown editor `NSTextView` responder-chain undo/redo menu routing, live `UndoManager` state syncing, inline FreeText edit undo, and atomic PDF annotation undo grouping.
- **Safer File Conflict & External Sync**: Replaced volatile metadata timestamp checks in `DocumentFileVersion` with SHA-256 content digests to eliminate false `"changed on disk"` errors, auto-reloading clean tabs when disk changes occur and adding **Overwrite** (`forceSaveDocument`) for real dirty conflicts.
- **Subtle Split-Pane Sub-Tabs**: Muted inactive split sub-tabs so the active sub-tab stands out subtly alongside the top pane accent bar.
- **LaTeX-Aware Markdown Spell Check & Centered Writing**: Spell check now ignores LaTeX commands (e.g. `\chevron`), math blocks, code blocks, wikilinks, and URLs, and centered editor padding keeps notes readable around `~80ch`.
- **`ppp` CLI & Tab Strip Layout**: Fixed `ppp` multi-file launch opening an extra/default workspace window (now opens files together in a clean independent window), fixed persistent service initialization & `windowKey` routing, and fixed horizontal tab strip clipping past the titlebar midpoint.

## [0.5.0] - 06-12-2026

### Added
- **60fps Live Tab Drag & Reorder**: Drag tabs smoothly across the strip with real-time spring neighbor sliding, split-cluster and sub-tab reordering, edge auto-scrolling when tabs overflow, `Esc` to cancel and restore order, first-click-through from inactive windows, `⌃⇧←` / `⌃⇧→` and VoiceOver move actions, and empty-strip window dragging & system double-click actions without interrupting content scroll/zoom/page state.
- **Native Right-Click Context Menus & File Operations**: Added full macOS context menus across workspace root, folders, files, tabs, and split panes:
  - **File & Folder Management**: Inline New File / New Folder (supporting nested `a/b/c` paths), New Markdown File, inline Rename (selecting basename only and updating open tabs/folders live without losing state), Finder-style Duplicate (`copy`, `copy 2`), Copy/Paste interoperating with Finder, `Open With`, native Finder **Get Info**, file-anchored **Share…**, **Open in Terminal** using your system default terminal, and **Move to Trash** with `⌘Z` undo.
  - **Scoped Search, Multi-Select & Live Disk Sync**: Added **Find in Folder…** scoped Quick Open chip, `⇧+Click` range / `⌥+Click` toggle multi-select with sidebar shortcuts (`↩`, `⌘⌫`, `⌘D`, `⌘C`/`⌘V`, `⌥⌘C`, `⌥⌘R`, `⌃⌘N`), Expand/Collapse All, and a debounced `FSEvents` directory watcher.
  - **Tab & Split Controls**: Added **Pin Tab / Unpin Tab** (keeping pinned tabs grouped on the left), **Close Other Tabs**, **Close Tabs to the Right**, **Close All Tabs**, **Equalize Pane Sizes**, **Reveal in Sidebar**, and **Close Workspace**.
- **Grouped Split Tabs & Configurable Left Spaces**: Split tabs stay together while switching tabs, click either split tab to restore saved pane widths, and configure the five left-pane spaces (including Vertical Tabs) with muted sidebar typography and lowercase extension badges.

### Changed & Fixed
- **Focused Pane & Titlebar Hit-Testing**: Clicking a document focuses its pane (highlighted with a thin accent line) for Markdown view-mode shortcuts (`⌘⇧P`), and gaps between tabs no longer trigger accidental window drags.
- **New Document Sheet**: Press `Tab` inside the New Document popup to switch between Markdown and PDF.

## [0.4.0] - 06-12-2026

### Added
- **Restore Closed Tabs & Sessions (`⌘⇧T`)**: Browser-style LIFO undo for closed tabs (preserving tab order, PDF page/zoom/scroll, and EPUB chapter) and closed windows/sessions, persisted in SQLite across app restarts.
- **EPUB Search & Search Format Controls**: Added `.epub` support to Quick Open (`⌘T`) across workspace, group, and Mac-wide searches, plus a new **Search** tab in Settings (`⌘,`) to toggle `PDF`, `Markdown`, `EPUB`, and `Images` results.
- **PDF Redaction & Inline Find**: Added redaction marking with rasterized `Export Redacted Copy` output (removing underlying text, annotations, and metadata), inline PDF search bar, and Portrait/Landscape **Default PDF Open Zoom** settings.
- **Markdown Local Images & Offline Mermaid Diagrams**: Dropped images copy cleanly into a workspace `Attachments/` folder with relative links, local images render inline via `MarkdownLocalImages`, and fenced `mermaid` code blocks render offline in Split, Preview, and PDF export.
- **Left Pane Drag-and-Drop & Move**: Dragging external files from Finder into the left pane adds them directly to the workspace without an outside-vault prompt; dragging workspace files into sidebar folders highlights targets with a blinking border and keeps open/dirty tabs and tags synced.

### Changed & Fixed
- **Workspace Switcher Alignment**: Fixed the top overlay safe-area offset so the workspace switcher hugs the workspace pill and overlaps the directory header bar with zero gap.
- **Stable Workspace Numbering**: Workspace `1–9` numbers now persist across reordering and deletion in SQLite.
- **EPUB & Document Safety**: Added EPUB arrow/chapter keyboard navigation, safe atomic document version checks (`DocumentFileVersion`), fixed a Swift 6 concurrency warning in `MarkdownLocalImages`, and moved PDF **Text Box** shortcut from `⌘⇧T` to `⌘⌥T`.
- **Homebrew Cask**: Migrated [`Casks/previewplusplus.rb`](Casks/previewplusplus.rb) from deprecated `postflight` to `postflight_steps` (`brew style` clean).

---

## [0.3.0] - 05-12-2026

- Added **Workspace Management & Settings (`⌘,`)**, panel/view defaults, right-click workspace deletion, and **About Preview++**.
- Added right-click **Open in New Window (Independent)** across files, folders, tabs, and groups, with stationary `80×56 pt` staggered window placement.
- Added collapsible nested outline trees, remembered sidebar scroll positions, PDF `Fit Width` / `Fit Height` zoom, Markdown PDF export, `previewplusplus://` deep links, `ppp` ID-based opening, Finder "Open With" routing fixes, and dark/light AppIcon support.

---

## [0.2.1] - 05-12-2026

- Fixed CI build issues and updated Homebrew Cask packaging.

---

## [0.2.0] - 05-12-2026

- Added Mac-wide Spotlight search (`⌘T` + `⌫`), dynamic split panes, Homebrew distribution cask, and MIT license.

---

## [0.1.0] - 05-12-2026

- Initial working prototype of Preview++ with persistent folder-backed workspaces, independent groups, PDF viewing & annotation, and Markdown live editing/preview.
