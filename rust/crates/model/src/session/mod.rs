//! What is open in a workspace. Saved on every change, restored on the next visit.

mod tabs;

use crate::document::DocumentKind;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// Four panes is the most that stays readable on a wide screen.
pub const MAX_PANES: usize = 4;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Session {
    pub tabs: Vec<Tab>,
    pub active_tab: Option<Uuid>,
    pub sidebar: SidebarState,
    /// Most recently closed last, for "Reopen closed tab".
    pub closed_tabs: Vec<Tab>,
}

/// One tab. A split view is a tab with more than one pane.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Tab {
    pub id: Uuid,
    pub panes: Vec<Pane>,
    pub focused_pane: Uuid,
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
    pub zoom: Zoom,
    pub pdf_layout: PdfLayout,
    pub dark_pages: bool,
    pub markdown_mode: MarkdownMode,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Zoom {
    #[default]
    FitWidth,
    FitPage,
    Scale(f64),
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PdfLayout {
    #[default]
    Continuous,
    Single,
    TwoPages,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarkdownMode {
    Edit,
    #[default]
    Split,
    Read,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct SidebarState {
    pub left_open: bool,
    pub right_open: bool,
    pub panel: SidebarPanel,
    pub expanded_folders: Vec<String>,
}

impl Default for SidebarState {
    fn default() -> Self {
        Self { left_open: true, right_open: false, panel: SidebarPanel::Files, expanded_folders: Vec::new() }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SidebarPanel {
    #[default]
    Files,
    /// The outline of a note or book, or the pages of a PDF.
    Contents,
    /// The annotations of a PDF.
    Annotations,
}

impl Tab {
    pub fn new(pane: Pane) -> Self {
        Self { id: Uuid::new_v4(), focused_pane: pane.id, panes: vec![pane] }
    }

    pub fn focused(&self) -> Option<&Pane> {
        self.panes.iter().find(|pane| pane.id == self.focused_pane).or(self.panes.first())
    }
}

impl Pane {
    pub fn new(path: impl Into<String>, kind: DocumentKind) -> Self {
        Self { id: Uuid::new_v4(), path: path.into(), kind, weight: 1.0, view: ViewState::default() }
    }

    pub fn title(&self) -> &str {
        match self.kind {
            DocumentKind::Graph => "Graph",
            _ => crate::file::file_name(&self.path),
        }
    }
}
