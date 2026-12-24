//! What is open in a workspace. Saved on every change, restored on the next visit.

mod fit;
mod history;
mod lost;
mod splits;
mod strip;
mod tabs;
mod zoom;

pub use fit::{MIN_PANE_WIDTH, fitting_panes, room_for_panes};
pub use history::{History, Location};
pub use lost::LostTab;
pub use strip::{Slot, drop_side, next_place, slots};
pub use zoom::Zoom;

use crate::{
    document::{DocumentKind, StatusTag},
    print::PrintOptions,
    settings::{Settings, ViewSettings},
    workspace::WorkspaceKind,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Session {
    pub tabs: Vec<Tab>,
    pub active_tab: Option<Uuid>,
    pub sidebar: SidebarState,
    /// Most recently closed last, for "Reopen closed tab".
    pub closed_tabs: Vec<Tab>,
    /// How notes were printed last.
    pub print: PrintOptions,
}

impl Session {
    /// What a workspace looks like when it is opened for the first time.
    pub fn starting(views: &ViewSettings, kind: WorkspaceKind) -> Self {
        let mut session = Self::default();
        session.apply_defaults(views, kind);
        session
    }

    /// Puts the islands where the settings want them.
    pub fn apply_defaults(&mut self, views: &ViewSettings, kind: WorkspaceKind) {
        self.sidebar.left_open = views.show_left;
        self.sidebar.right_open = views.show_right;
        self.sidebar.panel = if kind == WorkspaceKind::Solo { views.solo_space } else { views.space };
    }
}

/// One tab. A split view is a tab with more than one pane.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Tab {
    pub id: Uuid,
    pub panes: Vec<Pane>,
    pub focused_pane: Uuid,
    /// Pinned tabs stay in front and survive "Close Other Tabs".
    #[serde(default)]
    pub pinned: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Pane {
    pub id: Uuid,
    /// Relative to the workspace root. Empty for the graph.
    pub path: String,
    pub kind: DocumentKind,
    /// Share of the tab's width, relative to its siblings.
    pub weight: f64,
    #[serde(default)]
    pub view: ViewState,
}

/// Where the reader left off in a document.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ViewState {
    /// PDF page or EPUB chapter, counted from zero.
    pub page: usize,
    /// `None` until the document has been opened, whose settings decide then.
    pub zoom: Option<Zoom>,
    pub pdf_layout: PdfLayout,
    /// `None` follows the settings.
    pub dark_pages: Option<bool>,
    pub markdown_mode: MarkdownMode,
    pub content_width: ContentWidth,
    /// Quarter turns of a picture, clockwise.
    pub turns: u8,
}

impl ViewState {
    /// How the settings want documents to be shown.
    pub fn starting(settings: &Settings) -> Self {
        Self {
            pdf_layout: settings.views.pdf_layout,
            markdown_mode: settings.views.markdown_mode,
            content_width: settings.notes.content_width,
            ..Default::default()
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PdfLayout {
    Single,
    #[default]
    Continuous,
    TwoPages,
    TwoPagesContinuous,
}

impl PdfLayout {
    /// In the order "Change View" goes through them.
    pub const ALL: [Self; 4] = [Self::Single, Self::Continuous, Self::TwoPages, Self::TwoPagesContinuous];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Single => "Single Page",
            Self::Continuous => "Continuous Scroll",
            Self::TwoPages => "Two Pages",
            Self::TwoPagesContinuous => "Two Pages Continuous",
        }
    }

    /// Whether all pages follow each other, instead of one spread at a time.
    pub const fn is_continuous(self) -> bool {
        matches!(self, Self::Continuous | Self::TwoPagesContinuous)
    }

    pub const fn columns(self) -> usize {
        if matches!(self, Self::TwoPages | Self::TwoPagesContinuous) { 2 } else { 1 }
    }

    /// The next (`1`) or previous (`-1`) mode, going around at the ends.
    pub fn step(self, by: isize) -> Self {
        let index = Self::ALL.iter().position(|mode| *mode == self).unwrap_or_default() as isize;
        Self::ALL[(index + by).rem_euclid(Self::ALL.len() as isize) as usize]
    }
}

/// How wide the text of a note gets.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ContentWidth {
    #[default]
    Readable,
    FullWidth,
}

impl ContentWidth {
    pub const fn other(self) -> Self {
        match self {
            Self::Readable => Self::FullWidth,
            Self::FullWidth => Self::Readable,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarkdownMode {
    /// Up to version 0.2 there was a third mode with both next to each other.
    #[default]
    #[serde(alias = "split")]
    Edit,
    Read,
}

impl MarkdownMode {
    pub const ALL: [Self; 2] = [Self::Edit, Self::Read];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Edit => "Edit",
            Self::Read => "Read Only",
        }
    }
}

/// The two islands beside the documents.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SidebarState {
    pub left_open: bool,
    pub right_open: bool,
    /// In CSS pixels.
    pub left_width: f64,
    pub right_width: f64,
    pub panel: SidebarPanel,
    pub expanded_folders: Vec<String>,
    /// Only files with this tag are listed.
    pub tag_filter: Option<StatusTag>,
}

impl SidebarState {
    pub const MIN_WIDTH: f64 = 180.0;

    /// Keeps an island usable, and the documents next to it as well.
    pub fn fitting(width: f64, window: f64) -> f64 {
        width.clamp(Self::MIN_WIDTH, (window / 3.0).max(220.0))
    }

    /// Opens a folder of the file tree, or closes it.
    pub fn toggle_folder(&mut self, path: &str) {
        match self.expanded_folders.iter().position(|known| known == path) {
            Some(index) => drop(self.expanded_folders.remove(index)),
            None => self.expanded_folders.push(path.to_owned()),
        }
    }

    /// Opens or closes several folders at once.
    pub fn set_folders(&mut self, paths: &[String], is_open: bool) {
        self.expanded_folders.retain(|known| !paths.contains(known));
        if is_open {
            self.expanded_folders.extend_from_slice(paths);
        }
    }
}

impl Default for SidebarState {
    fn default() -> Self {
        Self {
            left_open: true,
            right_open: false,
            left_width: 244.0,
            right_width: 252.0,
            panel: SidebarPanel::Files,
            expanded_folders: Vec::new(),
            tag_filter: None,
        }
    }
}

/// The five spaces of the left island.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SidebarPanel {
    #[default]
    Files,
    /// The pages of a PDF.
    Pages,
    /// Highlights and notes of a PDF, outline and tasks of a note.
    #[serde(alias = "annotations")]
    Notes,
    /// The table of contents.
    #[serde(alias = "contents")]
    Sections,
    /// The open tabs, as a list.
    Tabs,
}

impl SidebarPanel {
    pub const ALL: [Self; 5] = [Self::Files, Self::Pages, Self::Notes, Self::Sections, Self::Tabs];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Files => "Files",
            Self::Pages => "Pages Grid",
            Self::Notes => "Highlights & Notes",
            Self::Sections => "Table of Sections",
            Self::Tabs => "Vertical Tabs",
        }
    }
}

impl Tab {
    pub fn new(pane: Pane) -> Self {
        Self { id: Uuid::new_v4(), focused_pane: pane.id, panes: vec![pane], pinned: false }
    }

    pub fn is_split(&self) -> bool {
        self.panes.len() > 1
    }

    pub fn focused(&self) -> Option<&Pane> {
        self.panes.iter().find(|pane| pane.id == self.focused_pane).or(self.panes.first())
    }
}

impl Pane {
    pub fn new(path: impl Into<String>, kind: DocumentKind) -> Self {
        Self { id: Uuid::new_v4(), path: path.into(), kind, weight: 1.0, view: ViewState::default() }
    }

    /// Whether it shows something on the disk.
    pub fn is_file(&self) -> bool {
        self.kind != DocumentKind::Graph
    }

    pub fn title(&self) -> &str {
        match self.kind {
            DocumentKind::Graph => "Graph View",
            _ => crate::file::file_name(&self.path),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// What versions before 0.3 have saved must still open.
    #[test]
    fn older_sessions_can_be_read() {
        let saved = |panel: &str| format!(r#"{{"tabs":[],"sidebar":{{"left_open":false,"panel":"{panel}"}}}}"#);
        let panel = |name| serde_json::from_str::<Session>(&saved(name)).unwrap().sidebar.panel;
        assert_eq!(panel("contents"), SidebarPanel::Sections);
        assert_eq!(panel("annotations"), SidebarPanel::Notes);
        let session: Session = serde_json::from_str(&saved("files")).unwrap();
        assert_eq!((session.sidebar.left_open, session.sidebar.left_width), (false, 244.0));
    }

    #[test]
    fn view_modes_go_around() {
        assert_eq!(PdfLayout::Single.step(-1), PdfLayout::TwoPagesContinuous);
        assert_eq!(PdfLayout::Continuous.step(1), PdfLayout::TwoPages);
    }

    #[test]
    fn folders_open_and_close() {
        let mut sidebar = SidebarState::default();
        sidebar.toggle_folder("a");
        sidebar.set_folders(&["a".into(), "a/b".into()], true);
        assert_eq!(sidebar.expanded_folders, ["a", "a/b"]);
        sidebar.toggle_folder("a/b");
        sidebar.set_folders(&["a".into()], false);
        assert!(sidebar.expanded_folders.is_empty());
    }

    #[test]
    fn islands_leave_room_for_the_documents() {
        assert_eq!(SidebarState::fitting(50.0, 1200.0), 180.0);
        assert_eq!(SidebarState::fitting(900.0, 1200.0), 400.0);
        assert_eq!(SidebarState::fitting(900.0, 480.0), 220.0);
    }
}
