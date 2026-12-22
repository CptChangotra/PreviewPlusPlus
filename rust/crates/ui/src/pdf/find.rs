//! Finding words in one PDF.

use super::{document::PdfDocument, viewer::Viewer};
use crate::{
    browser::Debounce,
    widgets::{Glyph, IconButton},
};
use leptos::{ev, html, prelude::*, task::spawn_local};
use model::pdf::PageMatch;

#[derive(Clone, Copy)]
pub struct Find {
    document: PdfDocument,
    pub is_open: RwSignal<bool>,
    pub query: RwSignal<String>,
    pub matches: RwSignal<Vec<PageMatch>>,
    /// Position in `matches`.
    pub current: RwSignal<usize>,
}

impl Find {
    pub fn new(document: PdfDocument) -> Self {
        Self {
            document,
            is_open: RwSignal::new(false),
            query: RwSignal::new(String::new()),
            matches: RwSignal::new(Vec::new()),
            current: RwSignal::new(0),
        }
    }

    pub fn close(self) {
        self.is_open.set(false);
        self.matches.set(Vec::new());
    }
}

impl Viewer {
    fn search(self, query: String) {
        let find = self.find;
        if query.trim().is_empty() {
            return find.matches.set(Vec::new());
        }
        let path = find.document.path.get_untracked();
        spawn_local(async move {
            let result = find.document.project.pdf_search(&path, &query).await;
            if find.query.try_get_untracked().as_ref() != Some(&query) {
                return;
            }
            match result {
                Ok(matches) => {
                    // Starts at the page in view, not at the beginning of the book.
                    let page = self.view.with_untracked(|view| view.page);
                    let first = matches.iter().position(|found| found.page >= page).unwrap_or(0);
                    find.matches.set(matches);
                    self.show_match(first);
                }
                Err(error) => self.app.report(error),
            }
        });
    }

    fn show_match(self, index: usize) {
        self.find.current.set(index);
        if let Some(found) = self.find.matches.with_untracked(|matches| matches.get(index).cloned()) {
            self.reveal(found.page, found.bounds.y);
        }
    }

    fn step_match(self, by: isize) {
        let count = self.find.matches.with_untracked(Vec::len) as isize;
        if count > 0 {
            self.show_match((self.find.current.get_untracked() as isize + by).rem_euclid(count) as usize);
        }
    }
}

#[component]
pub fn FindBar(viewer: Viewer) -> impl IntoView {
    let find = viewer.find;
    let field = NodeRef::<html::Input>::new();
    let debounce = Debounce::new(180);
    Effect::new(move || {
        if let Some(field) = field.get() {
            request_animation_frame(move || {
                let _ = field.focus();
                field.select();
            });
        }
    });
    let count = move || {
        let total = find.matches.with(Vec::len);
        match (find.query.with(|query| query.trim().is_empty()), total) {
            (true, _) => String::new(),
            (_, 0) => "Not found".to_owned(),
            _ => format!("{} of {total}", find.current.get() + 1),
        }
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "Enter" => viewer.step_match(if event.shift_key() { -1 } else { 1 }),
        "Escape" => find.close(),
        _ => {}
    };
    let on_input = move |event| {
        let query = event_target_value(&event);
        find.query.set(query.clone());
        debounce.run(move || viewer.search(query));
    };
    // Opening the bar again repeats the last search.
    if find.query.with_untracked(|query| !query.is_empty()) {
        viewer.search(find.query.get_untracked());
    }
    view! {
        <div class="find-bar" role="search">
            <input type="search" aria-label="Find in this PDF" placeholder="Find" node_ref=field prop:value=find.query on:input=on_input on:keydown=on_key />
            <span class="find-count" aria-live="polite">{count}</span>
            <IconButton glyph=Glyph::Back label="Previous (Shift+Enter)" press=move |_| viewer.step_match(-1) />
            <IconButton glyph=Glyph::Forward label="Next (Enter)" press=move |_| viewer.step_match(1) />
            <IconButton glyph=Glyph::Close label="Close (Esc)" press=move |_| find.close() />
        </div>
    }
}
