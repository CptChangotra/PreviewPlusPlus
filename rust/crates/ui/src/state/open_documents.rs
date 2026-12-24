//! Lets menus, islands and pills talk to whatever document has the focus.

use super::App;
use crate::{
    book::BookDocument,
    find::Find,
    notes::{Editor, scroller_of},
    pdf::Viewer,
    picture::PictureDocument,
};
use leptos::prelude::*;
use std::collections::HashMap;
use uuid::Uuid;

/// The graph is missing here, because nothing outside of it controls it.
#[derive(Clone, Copy)]
#[expect(clippy::large_enum_variant, reason = "there are only as many as views on screen")]
pub enum OpenDocument {
    Pdf(Viewer),
    Note(Editor),
    Book(BookDocument),
    Picture(PictureDocument),
}

impl OpenDocument {
    /// The bar that finds words, in documents that have one.
    pub const fn find(self) -> Option<Find> {
        match self {
            Self::Pdf(viewer) => Some(viewer.find),
            Self::Note(editor) => Some(editor.find),
            Self::Picture(picture) => Some(picture.find),
            Self::Book(book) => Some(book.find),
        }
    }

    pub fn step_match(self, by: isize) {
        match self {
            Self::Pdf(viewer) => viewer.step_match(by),
            Self::Note(editor) => editor.step_match(by),
            Self::Picture(picture) => picture.step_match(by),
            Self::Book(book) => book.step_match(by),
        }
    }

    /// What scrolls when the document does.
    pub fn scroller(self) -> Option<web_sys::Element> {
        match self {
            Self::Pdf(viewer) => viewer.container.get_untracked().map(Into::into),
            Self::Note(editor) => scroller_of(editor),
            Self::Book(book) => book.page()?.scrolling_element(),
            Self::Picture(picture) => picture.area.get_untracked().map(Into::into),
        }
    }
}

/// The views on screen, by pane, each with a name of its own.
pub type OpenDocuments = HashMap<Uuid, (Uuid, OpenDocument)>;

impl App {
    /// Called by each view for itself. The entry goes away together with the view.
    pub fn register(self, pane: Uuid, document: OpenDocument) {
        let view = Uuid::new_v4();
        self.documents.update(|all| {
            all.insert(pane, (view, document));
        });
        on_cleanup(move || {
            // A pane that moves into a split view has its new view before the old one goes.
            let is_shown = |all: &OpenDocuments| all.get(&pane).is_some_and(|(shown, _)| *shown == view);
            if self.documents.try_with_untracked(is_shown).unwrap_or(false) {
                self.documents.update(|all| {
                    all.remove(&pane);
                });
            }
        });
    }

    pub fn focused_pane(self) -> Option<Uuid> {
        self.session.with(|session| session.focused().map(|pane| pane.id))
    }

    /// The view of a pane, if it has been on screen.
    pub fn document(self, pane: Uuid) -> Option<OpenDocument> {
        self.documents.with(|all| all.get(&pane).map(|(_, document)| *document))
    }

    /// Every view on screen.
    pub fn shown_documents(self) -> Vec<OpenDocument> {
        self.documents.with_untracked(|all| all.values().map(|(_, document)| *document).collect())
    }

    pub fn focused_document(self) -> Option<OpenDocument> {
        self.document(self.focused_pane()?)
    }

    pub fn focused_pdf(self) -> Option<Viewer> {
        match self.focused_document()? {
            OpenDocument::Pdf(viewer) => Some(viewer),
            _ => None,
        }
    }

    pub fn focused_note(self) -> Option<Editor> {
        match self.focused_document()? {
            OpenDocument::Note(editor) => Some(editor),
            _ => None,
        }
    }
}
