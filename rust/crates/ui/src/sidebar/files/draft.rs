use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::{ev, html, prelude::*};
use model::file::file_stem;

/// A row in which a name is typed. Enter accepts it, Escape and leaving it empty do not.
#[component]
pub fn NameField(depth: usize, value: String, hint: &'static str) -> impl IntoView {
    let app = use_app();
    let field = NodeRef::<html::Input>::new();
    let stem = file_stem(&value).encode_utf16().count() as u32;
    Effect::new(move || {
        if let Some(field) = field.get() {
            // The extension usually stays.
            browser::take_keyboard(field.clone().into(), move |_| drop(field.set_selection_range(0, stem)));
        }
    });
    let accept = move || {
        let name = field.get_untracked().map(|field| field.value()).unwrap_or_default();
        app.finish_draft(&name);
    };
    let on_key = move |event: ev::KeyboardEvent| {
        match event.key().as_str() {
            "Enter" => accept(),
            "Escape" => app.draft.set(None),
            _ => return,
        }
        event.prevent_default();
        event.stop_propagation();
    };
    view! {
        <li class="name-field" style:--depth=depth.to_string()>
            <input
                type="text"
                aria-label="Name"
                placeholder=hint
                autocomplete="off"
                spellcheck="false"
                value=value
                node_ref=field
                on:keydown=on_key
            />
            <IconButton glyph=Glyph::Check label="Accept (Enter)" press=move |_| accept() />
            <IconButton glyph=Glyph::Close label="Cancel (Esc)" press=move |_| app.draft.set(None) />
        </li>
    }
}
