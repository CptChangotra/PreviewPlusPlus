//! Picture in Picture: one document in a small window that floats over every app
//! (Swift: WorkspaceSessionController+PictureInPicture.swift).
//!
//! It stays on its document when the tab moves on to another file or closes.

use crate::{
    document::DocumentKind,
    session::{MarkdownMode, Pane, Session, Tab, ViewState, Zoom},
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Floating {
    /// Also the id of the window that shows it.
    pub id: Uuid,
    /// The window it was lifted out of. Its links open there, and it closes together with it.
    pub owner: Uuid,
    /// The workspace, group or Solo window that `pane.path` belongs to.
    pub place: Uuid,
    pub pane: Pane,
    /// The line at the top of a note, as its tab showed it.
    pub line: Option<usize>,
    pub size: FloatingSize,
}

impl Floating {
    pub fn new(owner: Uuid, place: Uuid, path: &str, kind: DocumentKind, view: &ViewState) -> Self {
        let view = ViewState {
            page: view.page,
            // A picture starts whole, everything else as wide as the window.
            zoom: Some(if kind == DocumentKind::Image { Zoom::FitPage } else { Zoom::FitWidth }),
            dark_pages: view.dark_pages,
            markdown_mode: MarkdownMode::Read,
            turns: view.turns,
            ..Default::default()
        };
        let pane = Pane { id: Uuid::new_v4(), path: path.to_owned(), kind, weight: 1.0, view };
        Self { id: Uuid::new_v4(), owner, place, pane, line: None, size: FloatingSize::DEFAULT }
    }

    /// Whether this is about the file, as the place calls it.
    pub fn shows(&self, place: Uuid, path: &str) -> bool {
        self.place == place && self.pane.path == path
    }

    /// What its window has open. It is never saved.
    pub fn session(&self) -> Session {
        let tab = Tab { id: self.id, panes: vec![self.pane.clone()], focused_pane: self.pane.id, pinned: false };
        Session { active_tab: Some(tab.id), tabs: vec![tab], ..Default::default() }
    }
}

/// A click in the floating window that leads back to the window it belongs to.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Followed {
    Document {
        path: String,
        /// A heading, or something like `page=3`.
        anchor: Option<String>,
    },
    /// Looks for something in the workspace, such as a tag.
    Search(String),
    /// "Back to Tab", which closes the floating window.
    Return(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct FloatingSize {
    pub width: f64,
    pub height: f64,
}

impl FloatingSize {
    pub const MIN: Self = Self { width: 200.0, height: 130.0 };
    const DEFAULT: Self = Self { width: 380.0, height: 480.0 };
    /// A page or picture starts no higher than this.
    const MAX_HEIGHT: f64 = 560.0;

    /// How large the window opens. `known` is how the user left the last one with a document of
    /// this kind, `ratio` the height of the page or picture for a width of one.
    pub fn starting(kind: DocumentKind, known: Option<Self>, ratio: Option<f64>, screen: (f64, f64)) -> Self {
        let known = known.filter(|known| known.width >= Self::MIN.width);
        let mut size = known.unwrap_or(Self::DEFAULT);
        if let Some(ratio) = ratio.filter(|_| kind == DocumentKind::Image || known.is_none()) {
            let height = size.width * ratio;
            let shrink = (Self::MAX_HEIGHT / height).min(1.0);
            size = Self { width: size.width * shrink, height: height * shrink };
        }
        let fit = |size: f64, least: f64, screen: f64| size.max(least).min(screen * 0.8).round();
        Self { width: fit(size.width, Self::MIN.width, screen.0), height: fit(size.height, Self::MIN.height, screen.1) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCREEN: (f64, f64) = (1920.0, 1080.0);

    fn size(width: f64, height: f64) -> FloatingSize {
        FloatingSize { width, height }
    }

    #[test]
    fn pages_and_pictures_start_whole() {
        let starting = |kind, known, ratio| FloatingSize::starting(kind, known, ratio, SCREEN);
        assert_eq!(starting(DocumentKind::Markdown, None, None), size(380.0, 480.0));
        assert_eq!(starting(DocumentKind::Pdf, None, Some(1.25)), size(380.0, 475.0));
        assert_eq!(starting(DocumentKind::Pdf, None, Some(4.0)), size(200.0, 560.0), "never narrower than this");
        // The user's own size counts, but a picture keeps its shape.
        let own = Some(size(500.0, 300.0));
        assert_eq!(starting(DocumentKind::Pdf, own, Some(1.25)), size(500.0, 300.0));
        assert_eq!(starting(DocumentKind::Image, own, Some(0.5)), size(500.0, 250.0));
        assert_eq!(FloatingSize::starting(DocumentKind::Text, own, None, (400.0, 300.0)), size(320.0, 240.0));
    }

    #[test]
    fn it_begins_where_the_tab_is_and_cannot_be_written_in() {
        let (owner, place) = (Uuid::new_v4(), Uuid::new_v4());
        let view = ViewState { page: 7, zoom: Some(Zoom::Scale(3.0)), turns: 1, ..Default::default() };
        let floating = Floating::new(owner, place, "a/b.pdf", DocumentKind::Pdf, &view);
        assert!(floating.shows(place, "a/b.pdf") && !floating.shows(owner, "a/b.pdf"));
        let session = floating.session();
        let shown = &session.focused().unwrap().view;
        assert_eq!((shown.page, shown.zoom, shown.turns), (7, Some(Zoom::FitWidth), 1));
        assert_eq!(shown.markdown_mode, MarkdownMode::Read);
    }
}
