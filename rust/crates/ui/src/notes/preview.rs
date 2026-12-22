//! What a note looks like.

use super::{document::NoteDocument, editing, editor::Editor};
use crate::browser::{closest, open_externally};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::file::{FileOperation, file_stem, parent_of};
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/typeset.js")]
extern "C" {
    async fn show(container: &web_sys::HtmlElement, html: &str, dark: bool);
}

#[component]
pub fn Preview(document: NoteDocument, editor: Editor, page: NodeRef<html::Article>) -> impl IntoView {
    Effect::new(move || {
        let Some(page) = page.get() else { return };
        let (html, dark) = (document.rendered.with(|note| note.html.clone()), document.app.is_dark.get());
        spawn_local(async move { show(&page, &html, dark).await });
    });
    view! {
        <article
            class="note-page"
            style:font-size=move || document.app.settings.with(|settings| format!("{}px", settings.editor_font_size + 1))
            node_ref=page
            on:click=move |event| clicked(document, editor, page, &event)
        ></article>
    }
}

/// Everything clickable in a note carries what it means in its `data-` attributes.
fn clicked(document: NoteDocument, editor: Editor, page: NodeRef<html::Article>, event: &ev::MouseEvent) {
    if let Some(checkbox) = closest(event.target(), "input[data-line]") {
        // The note changes, and the new rendering ticks the box.
        event.prevent_default();
        let line = checkbox.get_attribute("data-line").and_then(|line| line.parse().ok()).unwrap_or(0);
        if let Some(change) = document.text.with_untracked(|text| editing::toggle_task(text, line)) {
            let mut text = document.text.get_untracked();
            text.replace_range(change.range, &change.text);
            // Works in reading mode as well, where there is no text field to type into.
            document.typed(text);
            document.replaced.update(|count| *count += 1);
        }
        return;
    }
    let Some(link) = closest(event.target(), "a") else { return };
    event.prevent_default();
    let app = document.app;
    let anchor = link.get_attribute("data-anchor");
    if let Some(tag) = link.get_attribute("data-tag") {
        app.tag.set(Some(tag));
        app.session.update(|session| session.sidebar.right_open = true);
    } else if let Some(path) = link.get_attribute("data-path") {
        if path == document.path.get_untracked() {
            if let Some(anchor) = anchor {
                go_to_heading(document, editor, page, &anchor);
            }
        } else if event.ctrl_key() || event.meta_key() {
            app.open_beside(&path);
        } else {
            app.open_link(&path, anchor);
        }
    } else if let Some(target) = link.get_attribute("data-target") {
        create(document, &target);
    } else if link.class_list().contains("external") {
        open_externally(&link.get_attribute("href").unwrap_or_default());
    } else if let Some(id) = link.get_attribute("href").and_then(|href| href.strip_prefix('#').map(str::to_owned)) {
        // Footnotes.
        scroll_to(page, &id);
    }
}

/// Shows a heading, in whichever half of the view is open.
pub fn go_to_heading(document: NoteDocument, editor: Editor, page: NodeRef<html::Article>, slug: &str) {
    if !scroll_to(page, slug) {
        let line = document.rendered.with_untracked(|note| {
            note.headings.iter().find(|heading| heading.slug == slug).map(|heading| heading.line)
        });
        if let Some(line) = line {
            editor.go_to_line(line);
        }
    }
}

/// Whether there was such an element.
pub fn scroll_to(page: NodeRef<html::Article>, id: &str) -> bool {
    let Some(page) = page.get_untracked() else { return false };
    let Ok(Some(target)) = page.query_selector(&format!("[id=\"{}\"]", id.replace(['"', '\\'], ""))) else {
        return false;
    };
    target.scroll_into_view();
    true
}

/// A link to a note that does not exist yet creates it, beside the note that mentions it.
fn create(document: NoteDocument, target: &str) {
    let target = target.split('#').next().unwrap_or_default().trim_end_matches(".md");
    let name = file_stem(&format!("{target}.md")).to_owned();
    let parent = parent_of(&document.path.get_untracked()).to_owned();
    let app = document.app;
    app.operate(FileOperation::CreateNote { parent, name }, move |path| app.open(&path.unwrap_or_default()));
}
