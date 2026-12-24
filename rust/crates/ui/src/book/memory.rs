//! A book opens as it was left (Swift: WorkspaceSessionController+DocumentDisplay.swift).

use super::{
    document::{BookDocument, Goal},
    script::Target,
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    book::{BookMemory, BookSpot, BookState},
    recent::BookPlace,
    session::Zoom,
};

impl BookDocument {
    /// Takes over what is known about the book.
    pub(super) fn remember(self, BookMemory { state, marks }: BookMemory) {
        self.marks.try_set(marks);
        let Some(state) = state else { return };
        self.own_look.try_set(state.look.clone());
        self.place.try_set(state.place);
        let chapter = state.place.chapter;
        let zoom = state.zoom.map(|zoom| Zoom::Scale(zoom.clamp(0.5, 3.0)));
        self.state.try_set_value(state);
        self.app.update_view(self.pane, |view| {
            view.page = chapter;
            view.zoom = zoom.or(view.zoom);
        });
    }

    /// The reader has come to another place in the chapter.
    pub(super) fn is_at(self, address: Option<String>, scrolled: f64, ratio: f64) {
        self.state.update_value(|state| {
            state.place = BookPlace { chapter: self.chapter.get_untracked(), ratio };
            state.address = address;
            state.scrolled = Some(scrolled);
        });
        self.save_soon();
    }

    /// Another chapter begins at its start.
    pub(super) fn begins(self, chapter: usize) {
        self.state.update_value(|state| {
            state.place = BookPlace { chapter, ratio: 0.0 };
            state.address = None;
            state.scrolled = None;
        });
        self.save();
    }

    /// The reader returns to a place.
    pub(super) fn is_back_at(self, chapter: usize, BookSpot { address, scrolled, ratio }: BookSpot) {
        self.state.update_value(|state| {
            (state.place, state.address, state.scrolled) = (BookPlace { chapter, ratio }, address, scrolled);
        });
        self.save_soon();
    }

    /// Waits until the reader rests for a moment.
    pub(super) fn save_soon(self) {
        self.save_pause.run(move || self.save());
    }

    pub(super) fn save(self) {
        let state = BookState { look: self.own_look.get_untracked(), ..self.state.get_value() };
        if self.place.get_untracked() != state.place {
            self.place.set(state.place);
        }
        let path = self.path.get_untracked();
        spawn_local(async move {
            // The place in a book is not worth a message.
            let _ = self.project.save_book_state(&path, &state).await;
        });
    }

    /// Where the page is to scroll to, unless something else was asked for. A chapter that has just begun is at
    /// its start, and one whose frame had to load again is where it was.
    pub(super) fn resumes(self) -> Option<Target> {
        let state = self.state.get_value();
        let is_here = state.place.chapter == self.chapter.get_untracked();
        let target = Target { scrolled: state.scrolled, address: state.address, ratio: state.place.ratio };
        (is_here && self.goal.with_value(|goal| matches!(goal, None | Some(Goal::Resume)))).then_some(target)
    }
}
