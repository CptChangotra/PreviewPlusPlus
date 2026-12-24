//! "Ask": copies the document's text with the selection and opens the chosen chat site.
//!
//! Nothing is sent anywhere. The user pastes. (Swift: WorkspaceSessionController+Ask.swift)

mod button;
mod source;

pub use button::AskButton;

use crate::{browser, state::App};
use leptos::{prelude::*, task::spawn_local};
use model::ask::{AskSite, prompt, room_beside};
use source::Source;

impl App {
    /// The site of the menus and of the button in the selection bar.
    pub fn ask_chosen(self) {
        if let Some(site) = self.settings.with_untracked(|settings| settings.ask_site) {
            self.ask_site(site);
        }
    }

    pub fn ask_site(self, site: AskSite) {
        self.stop_asking();
        let document = untrack(|| self.focused_document());
        let Some(Source { question, read, empty }) = document.and_then(Source::of) else {
            return self.tell("Open a document to ask about it.");
        };
        // A question that was given up, or replaced by another one, no longer matters.
        let number = self.asking.try_update(|asking| asking.begin()).unwrap_or_default();
        spawn_local(async move {
            let excerpt = match room_beside(&question.selection) {
                Some(room) => read.excerpt(room).await,
                None => Ok(Default::default()),
            };
            if self.asking.with_untracked(|asking| asking.current != Some(number)) {
                return;
            }
            self.stop_asking();
            let Ok(excerpt) = excerpt else { return self.fail("Could not read the text.") };
            let Some(prompt) = prompt(excerpt, &question) else { return self.tell(empty) };
            browser::copy_text(&prompt.text);
            browser::open_externally(site.url());
            self.tell(format!("Copied {}. Press Ctrl+V in {}.", prompt.copied, site.label()));
        });
    }

    pub fn is_asking(self) -> bool {
        self.asking.with(|asking| asking.current.is_some())
    }

    pub fn stop_asking(self) {
        if untrack(|| self.is_asking()) {
            self.asking.update(|asking| asking.current = None);
        }
    }
}

/// The question whose text is being read, if any.
#[derive(Default)]
pub struct Asking {
    count: u32,
    current: Option<u32>,
}

impl Asking {
    fn begin(&mut self) -> u32 {
        self.count += 1;
        self.current = Some(self.count);
        self.count
    }
}
