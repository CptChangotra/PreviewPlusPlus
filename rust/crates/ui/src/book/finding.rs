//! Finding words in the whole book (Swift: WorkspaceSessionController+Search.swift).

use super::document::{BookDocument, Goal};
use leptos::{prelude::*, task::spawn_local};
use model::app::ErrorCode;

impl BookDocument {
    /// Looks again whenever the bar asks for something else.
    pub(super) fn keep_finding(self) {
        let find = self.find;
        let wanted = Memo::new(move |_| {
            let is_there = self.book.with(Option::is_some);
            Some((self.path.get(), find.wanted().filter(|_| is_there)?))
        });
        Effect::new(move || {
            find.problem.set(None);
            self.matches.set(Vec::new());
            let Some(now) = wanted.get() else { return find.total.set(Some(0)) };
            find.total.set(None);
            spawn_local(async move {
                let (path, (query, options)) = &now;
                let result = self.project.book_search(path, query, *options).await;
                if wanted.try_with_untracked(|wanted| wanted.as_ref() == Some(&now)) != Some(true) {
                    return;
                }
                let matches = match result {
                    Ok(matches) => matches,
                    Err(error) => {
                        match error.code {
                            ErrorCode::Invalid => find.problem.set(Some(error.message)),
                            _ => self.app.report(error),
                        }
                        Vec::new()
                    }
                };
                // Starts at the chapter in view, not at the beginning of the book.
                let chapter = self.chapter.get_untracked();
                let first = matches.iter().position(|found| found.chapter >= chapter).unwrap_or(0);
                find.current.set(first);
                find.total.set(Some(matches.len()));
                self.matches.set(matches);
                self.show_match(first);
            });
        });
    }

    pub fn step_match(self, by: isize) {
        if let Some(index) = self.find.step(by) {
            self.show_match(index);
        }
    }

    /// Opens the chapter of a match and selects it there.
    fn show_match(self, index: usize) {
        if let Some(found) = self.matches.with_untracked(|matches| matches.get(index).cloned()) {
            self.go_to_part(found.chapter, Some(Goal::Words(found.words, found.nth)));
        }
    }
}
