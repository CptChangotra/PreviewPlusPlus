//! What was marked in a PDF, or how a note is built (Swift: NotesAndHighlightsSpaceView.swift).

mod annotations;
mod book_marks;
mod card;
mod outline;
mod tasks;

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    state::{OpenDocument, use_app},
    widgets::Glyph,
};
use annotations::Annotations;
use book_marks::BookMarks;
use leptos::prelude::*;
use model::document::DocumentKind;
use outline::Outline;

#[component]
pub fn Notes() -> impl IntoView {
    let app = use_app();
    move || {
        match app.focused_document() {
        Some(OpenDocument::Pdf(viewer)) => view! { <Annotations viewer /> }.into_any(),
        Some(OpenDocument::Note(editor)) if editor.document.kind == DocumentKind::Markdown => {
            view! { <Outline editor /> }.into_any()
        }
        Some(OpenDocument::Book(document)) => view! { <BookMarks document /> }.into_any(),
        Some(_) => view! {
            <SpaceHeader title="Highlights & Notes" />
            <div class="space-line"></div>
            <SpaceEmpty glyph=Glyph::Brain title="No Notes Available" text="Open a PDF, EPUB, or Markdown note to review highlights and notes." />
        }
        .into_any(),
        None => view! {
            <SpaceHeader title="Highlights & Notes" />
            <div class="space-line"></div>
            <SpaceEmpty glyph=Glyph::Brain title="Nothing Open" text="Open a PDF or Markdown note to inspect all highlights and notes." />
        }
        .into_any(),
    }
    }
}
