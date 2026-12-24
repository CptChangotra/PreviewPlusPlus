//! The frame with the open chapter.

use super::{
    BookDocument,
    document::Goal,
    script::{Message, OpenPage, PageMark, Setup, Target},
    style::{layout, style},
};
use crate::browser::{self, open_externally};
use leptos::prelude::*;
use model::{citation::quote, search::Place};
use std::time::Duration;
use wasm_bindgen::{JsCast, closure::Closure};

/// The pills above the page, and the bar of a window that floats.
const PILLS: f64 = 40.0;
const FLOATING_BAR: f64 = 38.0;

#[component]
pub fn Page(document: BookDocument) -> impl IntoView {
    let address = Memo::new(move |_| document.address());
    // The old chapter is gone as soon as the next one is asked for.
    Effect::new(move || {
        if address.with(Option::is_some) && document.frame.with(Option::is_some) {
            document.load();
        }
    });
    // The look, the marks and the tool can change while a chapter is open.
    Effect::new(move || {
        let setup = document.setup(None);
        document.page.with_value(|page| page.iter().for_each(|page| page.apply(&setup)));
    });
    view! {
        // Scripts are allowed for the listeners of the app only. The server forbids every one of the book.
        <iframe
            class="book-page"
            class:shown=document.is_shown
            aria-label="Chapter"
            sandbox="allow-same-origin allow-scripts"
            node_ref=document.frame
            on:load=move |_| document.loaded()
        ></iframe>
    }
}

impl BookDocument {
    /// Where the server has the open chapter.
    fn address(self) -> Option<String> {
        let href = self.book.with(|book| Some(book.as_ref()?.chapters.get(self.chapter.get())?.href.clone()))?;
        Some(self.path.with(|path| self.project.book_file_url(path, &href)))
    }

    /// Puts the open chapter into the frame.
    pub(super) fn load(self) {
        self.page.set_value(None);
        self.is_shown.set(false);
        self.is_outside.set(false);
        let window = self.frame.get_untracked().and_then(|frame| frame.content_window());
        if let (Some(window), Some(address)) = (window, untrack(|| self.address())) {
            // Without a trace in the history of the browser, whose "Back" would only turn the page.
            let _ = window.location().replace(&address);
        }
    }

    fn loaded(self) {
        let Some(frame) = self.frame.get_untracked() else { return };
        let Some(page) = frame.content_document() else { return };
        // The frame is new, or it was moved to another place in the window, which empties it. Until it is in
        // its place, browsers drop what it is asked to load.
        if page.url().is_ok_and(|address| address == "about:blank") {
            let load = move || {
                if !self.page.is_disposed() {
                    self.load();
                }
            };
            return set_timeout(load, Duration::ZERO);
        }
        let chapter = page.location().and_then(|page| self.chapter_at(&page.pathname().ok()?));
        if let Some(chapter) = chapter.filter(|chapter| *chapter != self.chapter.get_untracked()) {
            return self.go_to(chapter);
        }
        self.is_outside.set(chapter.is_none());
        send_keys_outside(&frame);
        let page = OpenPage::new(&frame, move |message| self.hear(message));
        let target = self.resumes().filter(|_| chapter.is_some());
        page.apply(&untrack(|| self.setup(target)));
        self.page.set_value(Some(page));
        if let Some(goal) = self.goal.try_update_value(Option::take).flatten() {
            self.reach(&goal);
        }
        self.is_shown.set(true);
    }

    /// The chapter that is shown at an address, or nothing for a page that is in no chapter. A file can be
    /// listed as several of them.
    fn chapter_at(self, path: &str) -> Option<usize> {
        let path = decoded(path);
        self.book.with_untracked(|book| {
            let chapters = &book.as_ref()?.chapters;
            let is_there = |chapter: &usize| {
                let address = self.path.with_untracked(|own| self.project.book_file_url(own, &chapters[*chapter].href));
                decoded(&address) == path
            };
            let open = Some(self.chapter.get_untracked()).filter(|open| *open < chapters.len());
            open.filter(is_there).or_else(|| (0..chapters.len()).find(is_there))
        })
    }

    /// The page of the open chapter.
    pub fn page(self) -> Option<web_sys::Document> {
        self.frame.get_untracked()?.content_document()
    }

    pub fn selected_text(self) -> Option<String> {
        self.page.with_value(|page| page.as_ref()?.selected_text())
    }

    /// "Copy with Source": a quote for a note, with a link that leads back to the chapter.
    pub fn copy_with_source(self) {
        let Some(text) = self.selected_text() else {
            return self.app.tell("Select text to copy it with its source");
        };
        let place = (!self.is_outside.get_untracked()).then(|| Place::Chapter(self.chapter.get_untracked()));
        browser::copy_text(&self.path.with_untracked(|path| quote(&text, path, place)));
        self.app.tell("Copied as Markdown");
    }

    /// What the page is to look like now.
    fn setup(self, target: Option<Target>) -> Setup {
        let (look, zoom) = (self.shown_look(), self.factor());
        let inset = match (self.app.is_floating(), self.app.is_full_screen()) {
            (true, _) => FLOATING_BAR,
            (_, true) => 0.0,
            _ => PILLS,
        };
        let (chapter, is_outside) = (self.chapter.get(), self.is_outside.get());
        let marks = self.marks.with(|marks| {
            let here = marks.iter().filter(|mark| mark.chapter == chapter && !is_outside);
            let on_page = here.map(|mark| PageMark {
                id: mark.id,
                kind: mark.kind,
                background: mark.color.behind_text(),
                line: mark.color.around_text(),
                start: mark.start.clone(),
                end: mark.end.clone(),
                quote: mark.quote.clone(),
            });
            on_page.collect()
        });
        Setup {
            style: style(&look, zoom, inset, self.app.is_dark.get()),
            layout: layout(&look, zoom, inset),
            inset,
            target,
            marks,
            tool: self.armed_kind().filter(|_| !is_outside),
        }
    }

    /// Returns whether the page was there to show it.
    pub(super) fn reach(self, goal: &Goal) -> bool {
        self.page.with_value(|page| {
            let Some(page) = page else { return false };
            match goal {
                Goal::Resume => {}
                Goal::Fragment(name) => page.go_to_fragment(name),
                Goal::Words(words, nth) => page.show_words(words, *nth),
                Goal::Mark(id) => drop(page.show_mark(*id)),
            }
            true
        })
    }

    /// Whether the key scrolls the chapter.
    pub(super) fn scroll_with(self, key: &str, alt: bool) -> bool {
        self.page.with_value(|page| page.as_ref().is_some_and(|page| page.scroll_with(key, alt)))
    }

    /// Something happened on the page. Returns whether it is done with that.
    fn hear(self, message: Message) -> bool {
        let is_about_chapter = !matches!(message, Message::Link { .. } | Message::Website { .. });
        if is_about_chapter && self.is_outside.get_untracked() {
            return true;
        }
        match message {
            Message::Jump => self.leave_for(self.chapter.get_untracked()),
            Message::Place { address, scrolled, ratio } => self.is_at(address, scrolled, ratio),
            Message::Passage(passage) => {
                if let Some(kind) = untrack(|| self.armed_kind()) {
                    self.mark(kind, passage);
                }
            }
            Message::Mark { id } => self.editing.set(Some(id)),
            Message::Link { path, fragment } => return self.follow(&path, fragment),
            Message::Website { address } => open_externally(&address),
        }
        true
    }

    /// Opens the chapter that a link leads to. Other pages of the book open inside the frame.
    fn follow(self, path: &str, fragment: String) -> bool {
        let chapter = self.chapter_at(path);
        if let Some(chapter) = chapter {
            self.go_to_part(chapter, (!fragment.is_empty()).then_some(Goal::Fragment(fragment)));
        }
        chapter.is_some()
    }
}

fn decoded(address: &str) -> String {
    js_sys::decode_uri_component(address).map_or_else(|_| address.to_owned(), String::from)
}

/// Whoever clicked into the chapter still wants the shortcuts of the app.
fn send_keys_outside(frame: &web_sys::HtmlIFrameElement) {
    let Some(page) = frame.content_document() else { return };
    let pressed = Closure::<dyn Fn(web_sys::KeyboardEvent)>::new(|event: web_sys::KeyboardEvent| {
        if !browser::repeat_key(&event) {
            event.prevent_default();
        }
    });
    let _ = page.add_event_listener_with_callback("keydown", pressed.as_ref().unchecked_ref());
    let _ = page.add_event_listener_with_callback("keyup", pressed.as_ref().unchecked_ref());
    // Lives as long as the page it listens to.
    pressed.forget();
}
