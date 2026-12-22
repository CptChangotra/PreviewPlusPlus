//! Lets the sidebars talk to whatever document has the focus.

use crate::{book::BookDocument, notes::NoteDocument, pdf::Viewer, state::use_app};
use leptos::prelude::*;
use std::collections::HashMap;
use uuid::Uuid;

#[derive(Clone, Copy)]
#[expect(clippy::large_enum_variant, reason = "there are only as many as views on screen")]
pub enum OpenDocument {
    Pdf(Viewer),
    Note(NoteDocument),
    Book(BookDocument),
}

/// The views on screen, by pane.
#[derive(Clone, Copy)]
pub struct OpenDocuments(RwSignal<HashMap<Uuid, OpenDocument>>);

impl OpenDocuments {
    pub fn provide() {
        provide_context(Self(RwSignal::new(HashMap::new())));
    }

    /// Called by each view for itself. The entry goes away together with the view.
    pub fn register(pane: Uuid, document: OpenDocument) {
        let Self(all) = expect_context();
        all.update(|all| {
            all.insert(pane, document);
        });
        on_cleanup(move || {
            all.try_update(|all| all.remove(&pane));
        });
    }

    pub fn focused() -> Signal<Option<OpenDocument>> {
        let app = use_app();
        let Self(all) = expect_context();
        let pane = Memo::new(move |_| app.session.with(|session| session.focused().map(|pane| pane.id)));
        Signal::derive(move || all.with(|all| all.get(&pane.get()?).copied()))
    }
}

impl From<Viewer> for OpenDocument {
    fn from(viewer: Viewer) -> Self {
        Self::Pdf(viewer)
    }
}

impl From<NoteDocument> for OpenDocument {
    fn from(note: NoteDocument) -> Self {
        Self::Note(note)
    }
}

impl From<BookDocument> for OpenDocument {
    fn from(book: BookDocument) -> Self {
        Self::Book(book)
    }
}
