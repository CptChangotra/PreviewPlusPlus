# Changelog

All notable changes to **Preview++** are documented in this file.

## [0.5.0] - 2026-12-06

- Split tabs stay together while you switch to another tab. Click either split tab to restore the layout and its saved widths, or use the tab menu to add, swap, or separate panes.
- Drag tabs to reorder them in the tab strip or vertical list. Split groups move together, and dragging within a split reorders its panes. Drag empty space in the tab bar to move the window.
- The left pane has five configurable spaces, including an eye button for vertical tabs. Create folders directly in the file list, and press Tab in the new-document sheet to switch between Markdown and PDF.
- Click a document to focus its pane. The focused pane has a thin accent line and receives the Markdown view-mode shortcut (⌘⇧P). The tab strip also handles pane switching and closing.
- File and folder names, thumbnail captions, section titles, notes, and inspector labels use muted text. File extensions appear in lowercase badges. Folder rows use disclosure chevrons, and status tags retain their colors. The open file has no selection highlight in the sidebar.

## [0.4.0] - 2026-12-06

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

## [0.3.0] - 2026-12-05

- Added **Workspace Management & Settings (`⌘,`)**, panel/view defaults, right-click workspace deletion, and **About Preview++**.
- Added right-click **Open in New Window (Independent)** across files, folders, tabs, and groups, with stationary `80×56 pt` staggered window placement.
- Added collapsible nested outline trees, remembered sidebar scroll positions, PDF `Fit Width` / `Fit Height` zoom, Markdown PDF export, `previewplusplus://` deep links, `ppp` ID-based opening, Finder "Open With" routing fixes, and dark/light AppIcon support.

---

## [0.2.1] - 2026-12-05

- Fixed CI build issues and updated Homebrew Cask packaging.

---

## [0.2.0] - 2026-12-05

- Added Mac-wide Spotlight search (`⌘T` + `⌫`), dynamic split panes, Homebrew distribution cask, and MIT license.

---

## [0.1.0] - 2026-12-05

- Initial working prototype of Preview++ with persistent folder-backed workspaces, independent groups, PDF viewing & annotation, and Markdown live editing/preview.
