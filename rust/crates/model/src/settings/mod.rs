//! Preferences that apply to every workspace (Swift: AppSettings.swift).

mod notes;
mod views;

pub use notes::{AttachmentFolder, LineNumbers, LinkFormat, NoteFont, NoteSettings};
pub use views::{Listed, OpenZoom, PageAppearance, ViewSettings};

use crate::{
    ask::AskSite, book::BookLook, document::DocumentKind, floating::FloatingSize, pdf::TextBoxSettings,
    terminal::TerminalSettings,
};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub theme: Theme,
    pub notes: NoteSettings,
    pub views: ViewSettings,
    pub terminal: TerminalSettings,
    /// How books look that have no look of their own.
    pub book_look: BookLook,
    /// How large the last Picture in Picture was, for each kind of document.
    pub floating: HashMap<DocumentKind, FloatingSize>,
    /// The formats that Quick Open and the search look for.
    pub search_kinds: Vec<DocumentKind>,
    /// Whether new windows offer the workspaces for a few seconds, and ask where files from other
    /// programs belong. Otherwise they are Solo windows at once.
    pub offer_workspaces: bool,
    /// Asks GitHub once a day whether there is a newer version of the app.
    pub check_for_updates: bool,
    pub ask_enabled: bool,
    /// The chat site Ask opens. `None` until one has been chosen.
    pub ask_site: Option<AskSite>,
    /// Width of the freehand pen, in points.
    pub brush_size: f64,
    pub eraser_mode: EraserMode,
    /// Width of the eraser when it rubs out parts, in points.
    pub eraser_size: f64,
    /// What text boxes look like.
    pub text_box: TextBoxSettings,
    /// Whether a new user has not been through the tour yet, nor skipped it.
    pub tour_pending: bool,
}

impl Settings {
    pub const DEFAULT_SEARCH_KINDS: [DocumentKind; 3] = [DocumentKind::Pdf, DocumentKind::Markdown, DocumentKind::Epub];

    /// Ask starts switched off. Its button shows until a first choice is made, then the switch decides.
    pub const fn shows_ask(&self) -> bool {
        self.ask_enabled || self.ask_site.is_none()
    }

    pub fn choose_ask_site(&mut self, site: AskSite) {
        self.ask_site = Some(site);
        self.ask_enabled = true;
    }

    /// Switching Ask on also needs a site to open.
    pub fn enable_ask(&mut self, is_on: bool) {
        self.ask_enabled = is_on;
        self.ask_site.get_or_insert_default();
    }

    /// Whether the search looks for files of this kind.
    pub fn searches(&self, kind: DocumentKind) -> bool {
        self.search_kinds.contains(&kind)
    }
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            theme: Theme::System,
            notes: NoteSettings::default(),
            views: ViewSettings::default(),
            terminal: TerminalSettings::default(),
            book_look: BookLook::default(),
            floating: HashMap::new(),
            search_kinds: Self::DEFAULT_SEARCH_KINDS.to_vec(),
            offer_workspaces: true,
            check_for_updates: true,
            ask_enabled: false,
            ask_site: None,
            brush_size: 2.5,
            eraser_mode: EraserMode::Stroke,
            eraser_size: 16.0,
            text_box: TextBoxSettings::default(),
            tour_pending: false,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Theme {
    #[default]
    System,
    Light,
    Dark,
}

impl Theme {
    pub const ALL: [Self; 3] = [Self::System, Self::Light, Self::Dark];

    pub const fn label(self) -> &'static str {
        match self {
            Self::System => "Follow system",
            Self::Light => "Always light",
            Self::Dark => "Always dark",
        }
    }
}

/// What the eraser takes away. Names as in the macOS app (Swift: PDFInkEraser.swift).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EraserMode {
    /// Everything that was drawn in one go.
    #[default]
    Stroke,
    /// Only what it touches.
    Partial,
}

impl EraserMode {
    pub const fn other(self) -> Self {
        match self {
            Self::Stroke => Self::Partial,
            Self::Partial => Self::Stroke,
        }
    }
}
