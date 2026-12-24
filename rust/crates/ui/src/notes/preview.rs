//! What a note looks like.

use super::{
    editor::{Editor, show_copied},
    embeds::is_in_embed,
    links::follow,
};
use crate::browser::{closest, copy_text};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::{file::file_stem, session::MarkdownMode};
use wasm_bindgen::prelude::*;

#[wasm_bindgen(module = "/js/typeset.js")]
extern "C" {
    /// Puts a rendered note on the page, with its formulas and diagrams drawn.
    #[wasm_bindgen(js_name = show)]
    pub async fn typeset(container: &web_sys::HtmlElement, html: &str, dark: bool);
}

#[component]
pub fn Preview(editor: Editor) -> impl IntoView {
    let (document, page) = (editor.document, editor.page);
    Effect::new(move || {
        let Some(page) = page.get() else { return };
        // Nobody sees it while the note is written.
        if document.mode() == MarkdownMode::Edit {
            return;
        }
        let (html, dark) = (document.rendered.with(|note| note.html.clone()), document.app.is_dark.get());
        spawn_local(async move {
            typeset(&page, &html, dark).await;
            editor.embeds.settle(editor, &page);
        });
    });
    let has_title = move || document.app.settings.with(|settings| settings.notes.show_title);
    view! {
        <Show when=has_title>
            <h1 class="note-title">{move || document.path.with(|path| file_stem(path).to_owned())}</h1>
        </Show>
        <article
            class="note-page rendered"
            class:titled=has_title
            node_ref=page
            on:click=move |event| clicked(editor, &event)
        ></article>
    }
}

fn clicked(editor: Editor, event: &ev::MouseEvent) {
    if is_in_embed(event.target()) {
        return;
    }
    if let Some(checkbox) = closest(event.target(), "input[data-line]") {
        // The note changes, and the new rendering ticks the box.
        event.prevent_default();
        editor.toggle_task(checkbox.get_attribute("data-line").and_then(|line| line.parse().ok()).unwrap_or(0));
    } else if let Some(button) = closest(event.target(), ".copy-code") {
        let code = button.parent_element().and_then(|block| block.query_selector("code").ok().flatten());
        copy_text(&code.and_then(|code| code.text_content()).unwrap_or_default());
        show_copied(&button);
    } else if let Some(link) = closest(event.target(), "a") {
        event.prevent_default();
        match link.get_attribute("href").and_then(|href| href.strip_prefix('#').map(str::to_owned)) {
            Some(footnote) => {
                scroll_to(editor.page, &footnote);
            }
            None => follow(editor.document, &link, event.ctrl_key() || event.meta_key()),
        }
    }
}

/// Shows a heading, in whichever half of the view is open.
pub fn go_to_heading(editor: Editor, slug: &str) {
    if !scroll_to(editor.page, slug) {
        let line = editor.document.rendered.with_untracked(|note| {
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
