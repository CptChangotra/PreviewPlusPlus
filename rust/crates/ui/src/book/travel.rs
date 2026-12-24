//! From one place in the book to another, and back to exactly where one was (Swift:
//! WorkspaceSessionController+Navigation.swift).

use super::document::{BookDocument, Goal};
use crate::state::Jump;
use leptos::prelude::*;
use model::{book::BookSpot, search::Place, session::Location};

impl BookDocument {
    pub(super) fn follow_jumps(self) {
        Effect::new(move || {
            if self.book.with(Option::is_none) {
                return;
            }
            match self.app.take_jump(self.pane) {
                Some(Jump::Place(Place::Chapter(chapter))) => self.enter(chapter, None),
                Some(Jump::Back(Location { place, spot, .. })) => self.return_to(place, spot.unwrap_or_default()),
                Some(Jump::Match { hit, .. }) => {
                    if let Some(Place::Chapter(chapter)) = hit.place {
                        self.enter(chapter, Some(Goal::Words(hit.matched().to_owned(), hit.nth)));
                    }
                }
                _ => {}
            }
        });
    }

    /// Something outside the book leads here. One cannot go back to what was never on screen.
    fn enter(self, chapter: usize, goal: Option<Goal>) {
        if self.page.with_value(Option::is_some) {
            return self.go_to_part(chapter, goal);
        }
        self.app.moved_to(self.pane, chapter, false);
        self.show_part(chapter, goal);
    }

    /// Jumps to a chapter, which "Back" can undo.
    pub fn go_to(self, chapter: usize) {
        self.go_to_part(chapter, None);
    }

    /// The same, to a certain part of the chapter.
    pub(super) fn go_to_part(self, chapter: usize, goal: Option<Goal>) {
        if chapter != self.chapter.get_untracked() || self.is_outside.get_untracked() {
            self.leave_for(chapter);
        }
        self.show_part(chapter, goal);
    }

    pub fn step(self, by: isize) {
        let chapter = self.chapter.get_untracked().saturating_add_signed(by);
        if chapter < untrack(|| self.chapter_count()) {
            self.go_to(chapter);
        }
    }

    /// Before the page moves, "Back" learns where it was.
    pub(super) fn leave_for(self, chapter: usize) {
        self.app.jumped(self.pane, self.location(), chapter);
    }

    /// Where the reader is, as exactly as the page can tell.
    pub fn location(self) -> Location {
        if !self.is_outside.get_untracked() {
            self.page.with_value(|page| page.iter().for_each(|page| page.tell_place()));
        }
        let place = self.chapter.get_untracked();
        let spot = self.state.with_value(|state| {
            let is_known = state.place.chapter == place;
            let (address, scrolled, ratio) = (state.address.clone(), state.scrolled, state.place.ratio);
            is_known.then_some(BookSpot { address, scrolled, ratio })
        });
        Location { path: self.path.get_untracked(), place, spot }
    }

    /// Goes back or forward to where the reader has been.
    pub fn return_to(self, chapter: usize, spot: BookSpot) {
        let is_here = chapter == self.chapter.get_untracked() && !self.is_outside.get_untracked();
        self.is_back_at(chapter, spot);
        self.goal.set_value(Some(Goal::Resume));
        if is_here {
            if let Some(target) = self.resumes() {
                self.page.with_value(|page| page.iter().for_each(|page| page.go_to(&target)));
            }
        } else {
            self.show(chapter);
        }
    }

    /// Leads back from a page of the book that is in no chapter, such as its notes. The place in the
    /// chapter was kept, so this is no step in the history. Returns whether there was such a page.
    pub fn leave_outside(self) -> bool {
        let is_outside = self.is_outside.get_untracked();
        if is_outside {
            self.goal.set_value(Some(Goal::Resume));
            self.show(self.chapter.get_untracked());
        }
        is_outside
    }

    fn show_part(self, chapter: usize, goal: Option<Goal>) {
        let chapter = chapter.min(untrack(|| self.chapter_count()).saturating_sub(1));
        let is_outside = self.is_outside.get_untracked();
        if chapter == self.chapter.get_untracked() && !is_outside {
            // While the page still loads, it finds the new goal instead of the old one.
            return match goal {
                Some(goal) if !self.reach(&goal) => self.goal.set_value(Some(goal)),
                _ => {}
            };
        }
        self.goal.set_value(goal);
        self.editing.set(None);
        self.begins(chapter);
        self.show(chapter);
    }

    fn show(self, chapter: usize) {
        if chapter == self.chapter.get_untracked() {
            self.load();
        } else {
            self.app.update_view(self.pane, |view| view.page = chapter);
        }
    }
}
