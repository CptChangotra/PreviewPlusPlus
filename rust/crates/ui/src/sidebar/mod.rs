//! The left side: files, and what is in the open document.

mod annotations;
mod contents;
mod file_menu;
mod file_rows;
mod files;
mod open_documents;
mod pages;

pub use open_documents::{OpenDocument, OpenDocuments};

use crate::{
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::prelude::*;
use model::session::SidebarPanel;

#[component]
pub fn Sidebar() -> impl IntoView {
    let app = use_app();
    let wanted = Memo::new(move |_| app.session.with(|session| session.sidebar.panel));
    let document = OpenDocuments::focused();
    // Falls back to the files when the open document has no such panel.
    let panel = Memo::new(move |_| match (wanted.get(), document.get()) {
        (SidebarPanel::Contents, Some(_)) => SidebarPanel::Contents,
        (SidebarPanel::Annotations, Some(OpenDocument::Pdf(_))) => SidebarPanel::Annotations,
        _ => SidebarPanel::Files,
    });
    let tabs = [
        (SidebarPanel::Files, "Files", Glyph::Folder),
        (SidebarPanel::Contents, "Contents of this document", Glyph::List),
        (SidebarPanel::Annotations, "Annotations in this PDF", Glyph::Highlight),
    ];
    let is_available = move |panel: SidebarPanel| match panel {
        SidebarPanel::Files => true,
        SidebarPanel::Contents => document.with(Option::is_some),
        SidebarPanel::Annotations => matches!(document.get(), Some(OpenDocument::Pdf(_))),
    };
    view! {
        <aside class="sidebar" aria-label="Files and contents">
            <div class="sidebar-tabs">
                {tabs.map(|(option, label, glyph)| view! {
                    <IconButton
                        glyph
                        label
                        active=Signal::derive(move || panel.get() == option)
                        disabled=Signal::derive(move || !is_available(option))
                        press=move |_| app.session.update(|session| session.sidebar.panel = option)
                    />
                }).collect_view()}
            </div>
            {move || match panel.get() {
                SidebarPanel::Files => view! { <files::Files /> }.into_any(),
                SidebarPanel::Contents => view! { <contents::Contents document /> }.into_any(),
                SidebarPanel::Annotations => view! { <annotations::Annotations document /> }.into_any(),
            }}
        </aside>
    }
}
