//! "New Document": a note or a PDF (Swift: NewDocumentPanel in Sheets.swift).

use crate::{
    state::use_app,
    widgets::{Dialog, Glyph, Icon},
};
use leptos::{ev, html, prelude::*};
use model::{
    file::{FileOperation, file_name},
    pdf::PageStyle,
};

#[component]
pub fn NewDocument(
    /// The absolute path of a folder, and a name.
    pdf_in: Option<(String, String)>,
) -> impl IntoView {
    let app = use_app();
    let is_pdf = RwSignal::new(pdf_in.is_some());
    let (elsewhere, given) = pdf_in.unzip();
    let style = RwSignal::new(PageStyle::Ruled);
    let name = RwSignal::new(given.unwrap_or_default());
    let field = NodeRef::<html::Input>::new();
    let home = || untrack(|| app.home()).filter(|home| home.has_folder()).map(|home| home.root);
    let folder = elsewhere.clone().or_else(home).map(|folder| file_name(&folder).to_owned());
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        app.close_overlay();
        let name = name.with_untracked(|name| name.trim().to_owned());
        let name = if name.is_empty() { "Untitled".to_owned() } else { name };
        let parent = elsewhere.clone().unwrap_or_else(|| app.note_folder());
        let operation = if is_pdf.get_untracked() {
            FileOperation::CreatePdf { parent, name, style: style.get_untracked() }
        } else {
            FileOperation::CreateNote { parent, name }
        };
        if elsewhere.is_some() { app.create_in_folder(operation) } else { app.create_document(operation) }
    };
    let choose = move |pdf: bool| {
        is_pdf.set(pdf);
        if let Some(field) = field.get_untracked() {
            let _ = field.focus();
        }
    };
    // Tab switches between the two. It has nothing else to do in a panel with one field.
    let on_key = move |event: ev::KeyboardEvent| {
        if event.key() == "Tab" && !event.shift_key() {
            event.prevent_default();
            event.stop_propagation();
            choose(!is_pdf.get_untracked());
        }
    };
    let card = move |pdf: bool, extension: &'static str, title: &'static str, glyph: Glyph| {
        view! {
            <button
                type="button"
                class="type-card"
                class:active=move || is_pdf.get() == pdf
                aria-pressed=move || (is_pdf.get() == pdf).to_string()
                on:click=move |_| choose(pdf)
            >
                <Icon glyph=glyph />
                <strong>{extension}</strong>
                <small>{title}</small>
            </button>
        }
    };
    view! {
        <Dialog label="New Document" class="new-document" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <header class="dialog-head">
                    <h2>"New Document"</h2>
                    {folder.map(|folder| view! { <span><Icon glyph=Glyph::Folder />{folder}</span> })}
                </header>
                <div class="type-cards">
                    {card(false, ".md", "Markdown Note", Glyph::Document)}
                    {card(true, ".pdf", "PDF Document", Glyph::RichDocument)}
                </div>
                <Show when=move || is_pdf.get()>
                    <div class="segmented" role="group" aria-label="Page Style">
                        {PageStyle::ALL.map(|option| view! {
                            <button type="button" class:active=move || style.get() == option on:click=move |_| style.set(option)>
                                {format!("{} Page", option.label())}
                            </button>
                        }).collect_view()}
                    </div>
                    <div class="page-preview" class:ruled=move || style.get() == PageStyle::Ruled class:grid=move || style.get() == PageStyle::Grid></div>
                </Show>
                <input
                    type="text"
                    class="name"
                    aria-label="Name"
                    autocomplete="off"
                    autofocus
                    placeholder=move || if is_pdf.get() { "PDF name (e.g., Scratchpad)" } else { "Note name (e.g., Lecture 5)" }
                    prop:value=name
                    node_ref=field
                    on:input=move |event| name.set(event_target_value(&event))
                    on:keydown=on_key
                />
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary">
                        {move || if is_pdf.get() { "Create .pdf" } else { "Create .md" }}
                    </button>
                </div>
            </form>
        </Dialog>
    }
}
