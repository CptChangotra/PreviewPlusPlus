//! Where the links of a note lead.

use super::document::NoteDocument;
use crate::{
    browser::open_externally,
    state::{Jump, Overlay},
};
use leptos::prelude::*;
use model::{
    file::{FileOperation, file_stem, parent_of},
    floating::Followed,
};

/// Follows a link that the server has rendered. It carries what it means in its `data-` attributes.
pub fn follow(document: NoteDocument, link: &web_sys::HtmlElement, is_beside: bool) {
    let anchor = link.get_attribute("data-anchor");
    if let Some(tag) = link.get_attribute("data-tag") {
        let query = format!("#{tag}");
        if !document.app.leads_outside(Followed::Search(query.clone())) {
            document.app.show_overlay(Overlay::Search { query });
        }
    } else if let Some(path) = link.get_attribute("data-path") {
        open(document, &path, anchor, is_beside);
    } else if let Some(target) = link.get_attribute("data-target") {
        create_note(document, &target);
    } else if link.class_list().contains("external") {
        open_externally(&link.get_attribute("href").unwrap_or_default());
    }
}

/// Follows a link by what is written in the note.
pub fn follow_target(document: NoteDocument, target: &str, is_beside: bool) {
    let known = document.rendered.with_untracked(|note| note.links.iter().find(|link| link.target == target).cloned());
    match known {
        Some(link) if link.is_external => open_externally(target),
        Some(link) => match link.path {
            Some(path) => open(document, &path, link.anchor, is_beside),
            None => create_note(document, target),
        },
        // It was only just written.
        None if target.contains("://") => open_externally(target),
        None => {}
    }
}

pub fn open(document: NoteDocument, path: &str, anchor: Option<String>, is_beside: bool) {
    let app = document.app;
    if path == document.path.get_untracked() {
        if let Some(anchor) = anchor {
            app.jump.set(Some((document.pane, Jump::Heading(anchor))));
        }
    } else if is_beside {
        app.open_beside(path);
    } else {
        app.open_link(document.pane, path, anchor);
    }
}

/// A link to a note that does not exist yet creates it, beside the note that mentions it.
pub fn create_note(document: NoteDocument, target: &str) {
    let target = target.split('#').next().unwrap_or_default().trim_end_matches(".md");
    let name = file_stem(&format!("{target}.md")).to_owned();
    let parent = parent_of(&document.path.get_untracked()).to_owned();
    let app = document.app;
    app.operate(FileOperation::CreateNote { parent, name }, move |path| app.open(&path.unwrap_or_default()));
}
