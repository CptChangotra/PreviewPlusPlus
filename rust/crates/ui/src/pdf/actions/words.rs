//! Copying words, and reading them from scans.

use super::SelectedPage;
use crate::{browser, pdf::viewer::Viewer, state::Stake};
use leptos::{prelude::*, task::spawn_local};
use model::{citation::quote, search::Place};

impl Viewer {
    pub fn copy_selection(self) {
        let text = untrack(|| self.selected_text()).into_iter().map(|page| page.text).collect::<Vec<_>>().join("\n\n");
        browser::copy_text(&text);
        self.app.tell("Copied.");
    }

    /// "Copy with Source": a quote for a note, with a link that leads back to the page.
    pub fn copy_with_source(self) {
        let pages = untrack(|| self.selected_text());
        let path = self.document.path.get_untracked();
        let quote = |page: &SelectedPage| quote(&page.text, &path, Some(Place::Page(page.page)));
        browser::copy_text(&pages.iter().map(quote).collect::<Vec<_>>().join("\n\n"));
        self.app.tell("Copied as Markdown");
    }

    /// Reads scanned pages, one after the other, starting with the one in view.
    pub fn recognize_text(self) {
        let (path, count) = (self.document.path.get_untracked(), untrack(|| self.document.page_count()));
        let first = self.view.with_untracked(|view| view.page);
        self.app.tell("Reading the pages. This takes a few seconds each.");
        let hold = self.app.hold(Stake::Work, "The text of scanned pages is still being read.");
        spawn_local(async move {
            let _hold = hold;
            let mut found = 0;
            for page in (first..count).chain(0..first) {
                let has_text = match self.document.project.pdf_text(&path, page).await {
                    Ok(lines) => !lines.is_empty(),
                    Err(error) => return self.app.report(error),
                };
                if has_text {
                    continue;
                }
                match self.document.project.recognize(&path, page).await {
                    Ok(lines) => {
                        found += usize::from(!lines.is_empty());
                        self.document.texts.try_update(|texts| drop(texts.insert(page, lines)));
                    }
                    Err(error) => return self.app.report(error),
                }
                if self.document.path.try_get_untracked().is_none() {
                    return;
                }
            }
            self.app.tell(match found {
                0 => "No page needed it, or nothing was found.".to_owned(),
                1 => "The text of one page can now be selected and searched.".to_owned(),
                found => format!("The text of {found} pages can now be selected and searched."),
            });
        });
    }
}
