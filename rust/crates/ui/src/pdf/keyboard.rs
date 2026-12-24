//! Keys that only mean something inside a PDF. Everything with a menu entry is in `commands`.

use super::viewer::Viewer;
use crate::browser::{is_editable, on_window_key};
use leptos::{ev, prelude::*};
use model::pdf::AnnotationShape;

impl Viewer {
    pub fn listen_to_keys(self) {
        on_window_key(move |event| {
            if self.is_listening() && !event.default_prevented() && !is_editable(event.target()) && self.key(&event) {
                event.prevent_default();
            }
        });
        // Without an answer to this question, WebKit pastes only into text fields.
        let question = window_event_listener_untyped("beforepaste", move |event| {
            if self.is_listening() && !is_editable(event.target()) {
                event.prevent_default();
            }
        });
        let paste = window_event_listener(ev::paste, move |event| {
            if self.is_listening() && !is_editable(event.target()) && self.paste(&event) {
                event.prevent_default();
            }
        });
        on_cleanup(move || {
            question.remove();
            paste.remove();
        });
    }

    fn is_listening(self) -> bool {
        untrack(|| self.app.is_focused(self.pane)) && self.app.overlay.with_untracked(Option::is_none)
    }

    /// Whether the key meant something here.
    fn key(self, event: &ev::KeyboardEvent) -> bool {
        let key = event.key().to_lowercase();
        match (event.ctrl_key() || event.meta_key(), event.alt_key()) {
            (true, false) => match key.as_str() {
                "c" if self.selection.with_untracked(Option::is_some) => self.copy_selection(),
                "y" => self.document.redo(),
                _ => return false,
            },
            (false, true) => match key.as_str() {
                "arrowup" => return self.step_color(-1),
                "arrowdown" => return self.step_color(1),
                _ => return false,
            },
            (false, false) => return self.plain_key(&key, event.shift_key()),
            _ => return false,
        }
        true
    }

    fn plain_key(self, key: &str, has_shift: bool) -> bool {
        let is_paged = !self.is_continuous();
        let distance = if has_shift { 10.0 } else { 1.0 };
        let is_selected = self.selected.with_untracked(|selected| !selected.is_empty());
        match key {
            "escape" => self.step_back(),
            "enter" => return self.enter(),
            "delete" | "backspace" if is_selected => self.delete_selected(),
            "arrowright" if self.nudge(distance, 0.0) => {}
            "arrowleft" if self.nudge(-distance, 0.0) => {}
            "arrowdown" if self.nudge(0.0, distance) => {}
            "arrowup" if self.nudge(0.0, -distance) => {}
            "arrowright" => self.step_page(1),
            "arrowleft" => self.step_page(-1),
            "pagedown" | "arrowdown" if is_paged => self.step_page(1),
            "pageup" | "arrowup" if is_paged => self.step_page(-1),
            "home" => self.go_to(0),
            "end" => self.go_to(usize::MAX),
            _ => return false,
        }
        true
    }

    /// Starts and ends cropping, and opens the text of what has some.
    fn enter(self) -> bool {
        if self.cropping.with_untracked(Option::is_some) {
            self.finish_crop();
            return true;
        }
        let Some(selected) = untrack(|| self.selected_annotation()).filter(|_| !self.document.is_locked()) else {
            return false;
        };
        match &selected.shape {
            AnnotationShape::Picture { .. } => self.begin_crop(selected),
            AnnotationShape::TextBox { .. } | AnnotationShape::Note { .. } => self.edit(&selected, None),
            _ => return false,
        }
        true
    }
}
