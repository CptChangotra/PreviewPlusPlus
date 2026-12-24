//! Finding words in one PDF, scanned pages included.

use super::viewer::Viewer;
use leptos::{prelude::*, task::spawn_local};
use model::{app::ErrorCode, pdf::PageMatch, search::FindOptions};

type Wanted = Memo<Option<(String, FindOptions)>>;

impl Viewer {
    /// Looks again whenever the bar asks for something else.
    pub(super) fn keep_finding(self) {
        let find = self.find;
        let wanted = Memo::new(move |_| find.wanted());
        let version = Memo::new(move |_| self.document.info.with(|info| Some(info.as_ref()?.version.clone())));
        Effect::new(move || {
            // Matches in an older version of the file may be somewhere else now. A memo has to be read: it is
            // only worked out for whoever does.
            version.with(|_| ());
            find.problem.set(None);
            self.matches.set(Vec::new());
            if wanted.with(Option::is_none) {
                return find.total.set(Some(0));
            }
            find.total.set(None);
            spawn_local(self.look(wanted, wanted.get_untracked()));
        });
    }

    async fn look(self, wanted: Wanted, now: Option<(String, FindOptions)>) {
        let is_current = move |now: &Option<(String, FindOptions)>| {
            wanted.try_with_untracked(|wanted| wanted == now).unwrap_or_default()
        };
        let Some((query, options)) = now.clone() else { return };
        let (project, path) = (self.document.project, self.document.path.get_untracked());
        let found = match project.pdf_search(&path, &query, options, None).await {
            _ if !is_current(&now) => return,
            Ok(found) => found,
            Err(error) if error.code == ErrorCode::Invalid => {
                self.find.problem.set(Some(error.message));
                return self.find.total.set(Some(0));
            }
            Err(error) => return self.app.report(error),
        };
        self.show_first(found.matches, found.scans.is_empty());
        // Recognising a page takes a while, so its matches come in between the others later.
        let last = found.scans.last().copied();
        for page in found.scans {
            let found = project.pdf_search(&path, &query, options, Some(page)).await;
            if !is_current(&now) {
                return;
            }
            match found {
                Ok(found) => self.add_matches(page, found.matches, last == Some(page)),
                Err(error) => {
                    self.find.total.set(Some(self.matches.with_untracked(Vec::len)));
                    return self.app.report(error);
                }
            }
        }
    }

    fn show_first(self, matches: Vec<PageMatch>, is_all: bool) {
        // Starts at the page in view, not at the beginning of the book.
        let page = self.view.with_untracked(|view| view.page);
        let first = matches.iter().position(|found| found.page >= page).unwrap_or(0);
        if is_all || !matches.is_empty() {
            self.find.total.set(Some(matches.len()));
        }
        self.find.current.set(first);
        self.matches.set(matches);
        if !self.show_goal() {
            self.show_match(first);
        }
    }

    fn add_matches(self, page: usize, matches: Vec<PageMatch>, is_last: bool) {
        let (count, had_any) = (matches.len(), self.matches.with_untracked(|matches| !matches.is_empty()));
        if count > 0 {
            let at = self.matches.with_untracked(|matches| matches.partition_point(|found| found.page < page));
            self.matches.update(|known| drop(known.splice(at..at, matches)));
            if !had_any {
                self.show_match(0);
            } else if at <= self.find.current.get_untracked() {
                self.find.current.update(|current| *current += count);
            }
        }
        if count > 0 || is_last {
            self.find.total.set(Some(self.matches.with_untracked(Vec::len)));
        }
    }

    /// Goes to a match that a search in all files has found: the `nth` one on a page.
    pub(super) fn go_to_match(self, query: String, page: usize, nth: usize) {
        let is_known = self.find.is_open.get_untracked() && self.find.query.with_untracked(|known| *known == query);
        self.goal.set_value(Some((page, nth)));
        self.find.query.set(query);
        self.find.show();
        if is_known {
            self.show_goal();
        }
    }

    fn show_goal(self) -> bool {
        let Some((page, nth)) = self.goal.get_value() else { return false };
        let index = self.matches.with_untracked(|matches| {
            let first = matches.partition_point(|found| found.page < page);
            (first + nth < matches.len()).then_some(first + nth)
        });
        let Some(index) = index else { return false };
        self.goal.set_value(None);
        self.find.current.set(index);
        self.show_match(index);
        true
    }

    fn show_match(self, index: usize) {
        if let Some(found) = self.matches.with_untracked(|matches| matches.get(index).cloned()) {
            self.reveal(found.page, found.bounds.y);
        }
    }

    pub fn step_match(self, by: isize) {
        if let Some(index) = self.find.step(by) {
            self.show_match(index);
        }
    }
}
