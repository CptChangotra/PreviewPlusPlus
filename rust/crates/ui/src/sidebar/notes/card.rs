use super::annotations::Entry;
use crate::{
    browser,
    pdf::Viewer,
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    citation::quote,
    pdf::{AnnotationShape, Figure, MarkupStyle},
    search::Place,
};

#[component]
pub fn Card(entry: Entry, viewer: Viewer) -> impl IntoView {
    let menu = PopupAt::new(None);
    let (page, bounds) = entry.place();
    let words = StoredValue::new(entry.words().map(str::to_owned));
    let (label, excerpt, color, glyph) = match &entry {
        Entry::Annotation(annotation) => {
            let shape = &annotation.shape;
            (shape.label().to_owned(), shape.excerpt().to_owned(), annotation.color.css(), glyph(shape))
        }
        Entry::Link(_) => ("Link".to_owned(), "Link".to_owned(), "var(--faint)".to_owned(), Glyph::Link),
    };
    let (id, target) = match entry {
        Entry::Annotation(annotation) => (Some((annotation.id, annotation.shape)), None),
        Entry::Link(link) => (None, Some(link.target)),
    };
    let is_text_box = matches!(id, Some((_, AnnotationShape::TextBox { .. })));
    let id = StoredValue::new(id.map(|(id, _)| id));
    let show = move || {
        viewer.reveal(page, bounds.y);
        if let Some(id) = id.get_value() {
            viewer.select_only(id);
        }
    };
    let edit = move |()| {
        show();
        viewer.edit_selected();
    };
    let open = move |_| match &target {
        Some(target) => viewer.follow(target),
        None if is_text_box => edit(()),
        None => show(),
    };
    let copy = move |()| {
        let path = viewer.document.path.get_untracked();
        if let Some(words) = words.get_value() {
            browser::copy_text(&quote(&words, &path, Some(Place::Page(page))));
            viewer.app.tell("Copied as Markdown");
        }
    };
    let delete = move |()| {
        if let Some(id) = id.get_value() {
            viewer.delete(&id);
        }
    };
    let context_menu = move |event: ev::MouseEvent| {
        event.prevent_default();
        menu.set(Some(browser::pointer(&event)));
    };
    let is_current = move || id.with_value(|id| id.as_ref().is_some_and(|id| viewer.is_selected(id)));
    view! {
        <button type="button" class="card" class:current=is_current on:click=open on:contextmenu=context_menu>
            <span class="card-head">
                <span class="card-dot" style:background=color></span>
                <Icon glyph />
                {label}
                <span class="count">{format!("p.{}", page + 1)}</span>
            </span>
            <span class="card-text">{excerpt}</span>
        </button>
        <Menu at=menu>
            {words.with_value(Option::is_some).then(|| view! { <MenuItem label="Copy with Source" press=copy /> })}
            <MenuItem label=format!("Jump to Page {}", page + 1) press=move |()| viewer.reveal(page, bounds.y) />
            {is_text_box.then(|| view! { <MenuItem label="Edit Text Box" press=edit /> })}
            {id.with_value(Option::is_some).then(|| view! {
                <MenuLine />
                <MenuItem label="Delete" danger=true press=delete />
            })}
        </Menu>
    }
}

const fn glyph(shape: &AnnotationShape) -> Glyph {
    match shape {
        AnnotationShape::Markup { style: MarkupStyle::Highlight, .. } => Glyph::Highlight,
        AnnotationShape::Markup { style: MarkupStyle::Underline, .. } => Glyph::Underline,
        AnnotationShape::Markup { style: MarkupStyle::Strikethrough, .. } => Glyph::Strike,
        AnnotationShape::Note { .. } => Glyph::NoteText,
        AnnotationShape::TextBox { .. } => Glyph::TextBox,
        AnnotationShape::Ink { .. } => Glyph::PenTip,
        AnnotationShape::Figure { figure: Figure::Rectangle, .. } => Glyph::Rectangle,
        AnnotationShape::Figure { figure: Figure::Ellipse, .. } => Glyph::Ellipse,
        AnnotationShape::Figure { figure: Figure::Line, .. } => Glyph::Line,
        AnnotationShape::Figure { figure: Figure::Arrow, .. } => Glyph::Arrow,
        AnnotationShape::Picture { .. } => Glyph::Picture,
        AnnotationShape::Other { .. } => Glyph::Document,
    }
}
