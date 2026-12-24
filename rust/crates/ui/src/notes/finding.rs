//! Finding words in a note.

use super::editor::Editor;
use crate::state::Jump;
use highlight::Mark;
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::ErrorCode,
    search::{FindRequest, Place},
    session::MarkdownMode,
};

impl Editor {
    /// Looks again whenever the bar asks for something else or the text changes.
    pub(super) fn keep_finding(self) {
        let find = self.find;
        let wanted = Memo::new(move |_| {
            let (query, options) = find.wanted()?;
            Some(FindRequest { text: self.document.text.get(), query, options })
        });
        Effect::new(move |before: Option<Option<String>>| {
            find.problem.set(None);
            let Some(request) = wanted.get() else {
                self.matches.set(Vec::new());
                find.total.set(Some(0));
                return None;
            };
            let query = Some(request.query.clone());
            // Writing on must not carry the reader away.
            let is_new = before.flatten() != query;
            if is_new {
                find.total.set(None);
            }
            spawn_local(async move {
                let result = self.document.project.find(&request).await;
                if wanted.try_with_untracked(|wanted| wanted.as_ref() == Some(&request)) != Some(true) {
                    return;
                }
                let matches = match result {
                    Ok(matches) => matches,
                    Err(error) if error.code == ErrorCode::Invalid => {
                        find.problem.set(Some(error.message));
                        Vec::new()
                    }
                    Err(error) => return self.document.app.report(error),
                };
                find.total.set(Some(matches.len()));
                let first = self.first_match(&matches);
                // A match may be gone after a change.
                let last = matches.len().saturating_sub(1);
                find.current.update(|current| *current = if is_new { first } else { (*current).min(last) });
                self.matches.set(matches);
                if is_new {
                    self.show_match(first);
                }
            });
            query
        });
    }

    /// How the matches look in the text.
    pub(super) fn match_marks(self) -> Vec<Mark> {
        let current = self.find.current.get();
        let class = |index| if index == current { "found current" } else { "found" };
        self.matches
            .with(|matches| matches.iter().enumerate().map(|(index, range)| (range.clone(), class(index))).collect())
    }

    pub(super) fn show_match(self, index: usize) {
        let Some(range) = self.matches.with_untracked(|matches| matches.get(index).cloned()) else { return };
        let line = self
            .document
            .text
            .with_untracked(|text| text.get(..range.start).map_or(0, |before| before.matches('\n').count()));
        if untrack(|| self.document.mode()) == MarkdownMode::Read {
            // Goes to the section it is in.
            let (app, pane) = (self.document.app, self.document.pane);
            app.jump.set(Some((pane, Jump::Place(Place::Line(line)))));
        } else {
            // Who closes the bar goes on from there.
            if !self.vim_shows(range.clone()) {
                self.put_cursor(range.clone(), range.end);
            }
            self.reveal_line(line);
        }
    }

    pub fn step_match(self, by: isize) {
        if let Some(index) = self.find.step(by) {
            self.show_match(index);
        }
    }
}
