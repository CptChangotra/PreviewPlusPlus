//! Everything that can be done with the open document (Swift: RightInspectorView.swift).
//!
//! `section` and `row` are the building blocks, the other files hold what belongs to a kind of document.

mod book;
mod mentions;
mod note;
mod pdf;
mod section;
mod status;

use crate::{
    commands::Command,
    state::{OpenDocument, use_app},
};
use book::BookTools;
use leptos::prelude::*;
use mentions::LinkedMentions;
use model::document::DocumentKind;
use note::NoteTools;
use pdf::PdfTools;
use section::{ToolRow, ToolSection};
use status::{HistoryAndView, StatusTags};

#[component]
pub fn Tools() -> impl IntoView {
    let app = use_app();
    let kind = Memo::new(move |_| app.session.with(|session| session.focused().map(|pane| pane.kind)));
    let of_document = move || match app.focused_document() {
        Some(OpenDocument::Pdf(viewer)) => view! { <PdfTools viewer /> }.into_any(),
        Some(OpenDocument::Note(editor)) => view! { <NoteTools editor /> }.into_any(),
        Some(OpenDocument::Book(_)) => view! { <BookTools /> }.into_any(),
        Some(OpenDocument::Picture(_)) => view! {
            <ToolSection title="Image View">
                <ToolRow command=Command::ZoomIn />
                <ToolRow command=Command::ZoomOut />
                <ToolRow command=Command::ActualSize title="Reset Zoom (100%)" />
                <ToolRow command=Command::RotateLeft />
                <ToolRow command=Command::RotateRight />
            </ToolSection>
        }
        .into_any(),
        None => ().into_any(),
    };
    view! {
        <div class="tools">
            {move || match kind.get() {
                None => view! {
                    <p class="tool-hint">"Open a PDF, Markdown note, or image to see editing tools."</p>
                }.into_any(),
                Some(DocumentKind::Graph) => view! {
                    <ToolSection title="Knowledge Graph">
                        <p class="tool-hint">"Click any node to open the note. Ctrl+Click opens it in a background tab. Drag nodes to pin their layout."</p>
                    </ToolSection>
                }.into_any(),
                Some(kind) => view! {
                    <StatusTags />
                    <HistoryAndView kind />
                    {of_document}
                    <Show when=move || kind == DocumentKind::Markdown><LinkedMentions /></Show>
                }.into_any(),
            }}
        </div>
    }
}
