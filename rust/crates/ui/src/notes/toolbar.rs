use super::{
    document::{NoteDocument, Status},
    editing,
    editor::Editor,
};
use crate::widgets::{Glyph, IconButton};
use leptos::prelude::*;
use model::session::MarkdownMode;

#[component]
pub fn Toolbar(document: NoteDocument, editor: Editor, mode: Memo<MarkdownMode>) -> impl IntoView {
    let modes = [(MarkdownMode::Edit, "Write"), (MarkdownMode::Split, "Both"), (MarkdownMode::Read, "Read")];
    let line_start = move |prefix: &'static str| {
        editor.edit(move |text, selection| editing::toggle_prefix(text, selection.start, prefix))
    };
    let has_library = move || document.app.settings.with(|settings| settings.formula_library);
    view! {
        <div class="toolbar" role="toolbar" aria-label="Note tools">
            <div class="segmented">
                {modes.map(|(option, label)| view! {
                    <button
                        type="button"
                        class:active=move || mode.get() == option
                        aria-pressed=move || (mode.get() == option).to_string()
                        on:click=move |_| document.app.update_view(document.pane, |view| view.markdown_mode = option)
                    >{label}</button>
                }).collect_view()}
            </div>
            <Show when=move || mode.get() != MarkdownMode::Read>
                <span class="toolbar-line"></span>
                <button type="button" class="letter-button" title="Bold (Ctrl+B)" on:click=move |_| editor.edit(|text, selection| editing::toggle_around(text, selection, "**"))><b>"B"</b></button>
                <button type="button" class="letter-button" title="Italic (Ctrl+I)" on:click=move |_| editor.edit(|text, selection| editing::toggle_around(text, selection, "*"))><i>"I"</i></button>
                <button type="button" class="letter-button" title="Heading" on:click=move |_| line_start("## ")>"H"</button>
                <button
                    type="button"
                    class="letter-button"
                    class:active=has_library
                    title="Formulas and symbols"
                    aria-pressed=move || has_library().to_string()
                    on:mousedown=|event| event.prevent_default()
                    on:click=move |_| document.app.change_settings(|settings| settings.formula_library = !settings.formula_library)
                >"∑"</button>
                <IconButton glyph=Glyph::List label="List" press=move |_| line_start("- ") />
                <IconButton glyph=Glyph::Check label="Task" press=move |_| line_start("- [ ] ") />
                <IconButton glyph=Glyph::Link label="Link (Ctrl+K)" press=move |_| editor.edit(editing::link) />
            </Show>
            <span class="toolbar-space"></span>
            <SaveStatus document />
        </div>
    }
}

/// Quiet while everything is saved.
#[component]
pub fn SaveStatus(document: NoteDocument) -> impl IntoView {
    let text = move || match document.status.get() {
        Status::Unsaved => "Saving…",
        Status::Saved => "Saved",
        Status::Loading | Status::Conflict | Status::Unreadable(_) => "",
    };
    view! { <span class="save-status" aria-live="polite">{text}</span> }
}

#[component]
pub fn Problems(document: NoteDocument) -> impl IntoView {
    move || match document.status.get() {
        Status::Conflict => Some(
            view! {
                <div class="document-problem" role="alert">
                    <p>"Another program changed this file while you were writing."</p>
                    <button type="button" on:click=move |_| document.load()>"Load the other version"</button>
                    <button type="button" class="primary" on:click=move |_| document.keep_mine()>"Keep mine"</button>
                </div>
            }
            .into_any(),
        ),
        Status::Unreadable(problem) => {
            Some(view! { <p class="document-problem" role="alert">{problem}</p> }.into_any())
        }
        _ => None,
    }
}
