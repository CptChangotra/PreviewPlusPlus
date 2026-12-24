//! "Linked Mentions": the notes that link to the open one (Swift: MentionRows.swift).

use crate::{
    state::{Jump, use_answers, use_app},
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::{file::file_stem, link::Mention, search::Place};

#[component]
pub fn LinkedMentions() -> impl IntoView {
    let app = use_app();
    let is_open = RwSignal::new(true);
    let path = move || {
        app.session.with(|session| session.focused().map(|pane| pane.path.clone())).filter(|path| !path.is_empty())
    };
    let mentions = use_answers(path, |project, path| async move { project.backlinks(&path).await });
    let row = move |mention: Mention| {
        let (path, line) = (mention.path.clone(), mention.line);
        view! {
            <li>
                <button type="button" title=mention.path.clone() on:click=move |_| app.open_at(&path, Some(Jump::Place(Place::Line(line))))>
                    <strong>{file_stem(&mention.path).to_owned()}</strong>
                    <span>{mention.snippet}</span>
                </button>
            </li>
        }
    };
    let arrow = Signal::derive(move || if is_open.get() { Glyph::ChevronDown } else { Glyph::ChevronRight });
    view! {
        <section class="tool-section">
            <button
                type="button"
                class="mentions-head"
                aria-expanded=move || is_open.get().to_string()
                on:click=move |_| is_open.update(|is_open| *is_open = !*is_open)
            >
                <Icon glyph=arrow />
                "LINKED MENTIONS"
                <span>{move || mentions.with(Vec::len)}</span>
            </button>
            <Show when=move || is_open.get()>
                <ul class="mentions">{move || mentions.get().into_iter().map(row).collect_view()}</ul>
                <Show when=move || mentions.with(Vec::is_empty)>
                    <p class="tool-hint">"No notes in this workspace link here yet."</p>
                </Show>
            </Show>
        </section>
    }
}
