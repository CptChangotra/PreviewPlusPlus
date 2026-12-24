//! What was marked in a book.

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    book::{BookDocument, dot, glyph},
    browser,
    steering::use_rows,
    widgets::{Glyph, Icon, IconButton, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    book::{BookMark, MarkKind},
    citation::quote,
    search::Place,
};

#[component]
pub fn BookMarks(document: BookDocument) -> impl IntoView {
    let app = document.app;
    let marks = Memo::new(move |_| {
        let listed = app.settings.with(|settings| settings.views.listed);
        let is_listed = |mark: &BookMark| if mark.kind == MarkKind::Note { listed.notes } else { listed.highlights };
        document.marks.with(|marks| marks.iter().filter(|mark| is_listed(mark)).cloned().collect::<Vec<_>>())
    });
    let is_empty = move || marks.with(Vec::is_empty);
    let copy_all = move |_| copy(document, &marks.get_untracked());
    let list = NodeRef::new();
    use_rows(app, list);
    view! {
        <SpaceHeader title="Highlights & Notes" count=Signal::derive(move || Some(marks.with(Vec::len)))>
            <Show when=move || !is_empty()>
                <IconButton glyph=Glyph::Copy label="Copy visible highlights and notes with sources" press=copy_all />
            </Show>
        </SpaceHeader>
        <div class="space-line"></div>
        <Show
            when=move || !is_empty()
            fallback=|| view! {
                <SpaceEmpty
                    glyph=Glyph::Brain
                    title="No Highlights or Notes"
                    text="Highlights, underlines, strikethroughs, and notes in this EPUB will appear here."
                />
            }
        >
            <div class="space-scroll cards" node_ref=list>
                {move || marks.get().into_iter().map(|mark| view! { <Card document mark /> }).collect_view()}
            </div>
        </Show>
    }
}

#[component]
fn Card(document: BookDocument, mark: BookMark) -> impl IntoView {
    let menu = PopupAt::new(None);
    let BookMark { id, chapter, kind, color, .. } = mark;
    let excerpt = mark.excerpt();
    let mark = StoredValue::new(mark);
    let show = move |edits: bool| mark.with_value(|mark| document.show_mark(mark, edits));
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    view! {
        <button
            type="button"
            class="card"
            class:current=move || document.editing.get() == Some(id)
            on:click=move |_| show(false)
            on:contextmenu=context_menu
        >
            <span class="card-head">
                <span class="card-dot" style:background=dot(kind, color)></span>
                <Icon glyph=glyph(kind) />
                {kind.label()}
                <span class="count">{format!("Ch. {}", chapter + 1)}</span>
            </span>
            <span class="card-text">{excerpt}</span>
        </button>
        <Menu at=menu>
            <MenuItem label="Copy with Source" press=move |()| copy(document, &[mark.get_value()]) />
            <MenuItem label=format!("Jump to Chapter {}", chapter + 1) press=move |()| show(false) />
            <MenuItem label="Edit Note" press=move |()| show(true) />
            <MenuLine />
            <MenuItem label="Delete" danger=true press=move |()| document.delete_mark(id) />
        </Menu>
    }
}

fn copy(document: BookDocument, marks: &[BookMark]) {
    let path = document.path.get_untracked();
    let quotes = marks.iter().map(|mark| quote(&mark.excerpt(), &path, Some(Place::Chapter(mark.chapter))));
    browser::copy_text(&quotes.collect::<Vec<_>>().join("\n\n"));
    document.app.tell("Copied as Markdown");
}
