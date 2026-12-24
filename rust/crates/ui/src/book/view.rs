use super::{BookDocument, mark_card::MarkCard, page::Page, toolbar::Toolbar};
use crate::{
    browser::{is_editable, on_window_key},
    find::FindBar,
    state::{OpenDocument, use_app},
    widgets::{Glyph, Unavailable},
};
use leptos::{ev, prelude::*};
use uuid::Uuid;

#[component]
pub fn BookView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let document = BookDocument::open(app, project, pane, path);
    app.moved_to(pane, document.chapter.get_untracked(), false);
    app.register(pane, OpenDocument::Book(document));
    on_window_key(move |event| {
        let is_mine = untrack(|| app.is_focused(pane)) && app.overlay.with_untracked(Option::is_none);
        if is_mine && !event.default_prevented() && !is_editable(event.target()) && document.key(&event) {
            event.prevent_default();
        }
    });
    let is_empty = move || document.book.with(|book| book.as_ref().is_some_and(|book| book.chapters.is_empty()));
    view! {
        <div class="book" style:background=move || document.palette().background>
            <Show when=move || !is_empty() fallback=|| view! {
                <Unavailable glyph=Glyph::Book title="Empty EPUB" text="">""</Unavailable>
            }>
                <Page document />
            </Show>
            <FindBar find=document.find busy="Searching…" step=move |by| document.step_match(by) />
            <Toolbar document />
            <MarkCard document />
        </div>
    }
    .into_any()
}

impl BookDocument {
    /// Whether the key meant something here.
    fn key(self, event: &ev::KeyboardEvent) -> bool {
        if event.ctrl_key() || event.meta_key() || event.shift_key() {
            return false;
        }
        let (key, alt) = (event.key(), event.alt_key());
        match key.as_str() {
            // With a tool in hand, these choose its colour.
            "ArrowUp" if alt && self.tool.with_untracked(Option::is_some) => self.step_color(-1),
            "ArrowDown" if alt && self.tool.with_untracked(Option::is_some) => self.step_color(1),
            "ArrowLeft" if !alt => self.step(-1),
            "ArrowRight" if !alt => self.step(1),
            "Escape" if self.editing.with_untracked(Option::is_some) => self.editing.set(None),
            "Escape" if self.tool.with_untracked(Option::is_some) => self.put_tool_away(),
            _ => return self.scroll_with(&key, alt),
        }
        true
    }
}
