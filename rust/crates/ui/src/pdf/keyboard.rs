use super::{tools::Tool, viewer::Viewer};
use crate::browser::{is_editable, on_window_key};
use leptos::{ev::KeyboardEvent, prelude::*};
use model::session::{PdfLayout, Zoom};

impl Viewer {
    pub fn listen_to_keys(self) {
        on_window_key(move |event| {
            let is_mine =
                untrack(|| self.app.is_focused(self.pane)) && self.app.overlay.with_untracked(Option::is_none);
            if is_mine && self.key(&event) {
                event.prevent_default();
            }
        });
    }

    /// Whether the key meant something here.
    fn key(self, event: &KeyboardEvent) -> bool {
        let ctrl = event.ctrl_key() || event.meta_key();
        let key = event.key().to_lowercase();
        if ctrl && key == "f" && !event.shift_key() {
            // Closing first moves the cursor back into an open bar.
            self.find.is_open.set(false);
            self.find.is_open.set(true);
            return true;
        }
        if is_editable(event.target()) || event.alt_key() {
            return false;
        }
        if ctrl { self.ctrl_key(&key, event.shift_key()) } else { self.plain_key(&key) }
    }

    fn ctrl_key(self, key: &str, shift: bool) -> bool {
        match key {
            "z" if shift => self.document.redo(),
            "y" => self.document.redo(),
            "z" => {
                // Strokes still waiting for company count as the last change.
                self.finish_ink();
                self.document.undo();
            }
            "c" if self.selection.with_untracked(Option::is_some) => self.copy_selection(),
            "+" | "=" => self.zoom_by(1.0),
            "-" => self.zoom_by(-1.0),
            "0" => self.set_zoom(Zoom::FitWidth),
            _ => return false,
        }
        true
    }

    fn plain_key(self, key: &str) -> bool {
        let is_single = self.view.with_untracked(|view| view.pdf_layout == PdfLayout::Single);
        match key {
            "escape" => self.step_back(),
            "delete" | "backspace" if self.selected.with_untracked(Option::is_some) => self.delete_selected(),
            "pagedown" | "arrowright" if is_single => self.step_page(1),
            "pageup" | "arrowleft" if is_single => self.step_page(-1),
            "home" => self.go_to(0),
            "end" => self.go_to(usize::MAX),
            _ => match Tool::ALL.into_iter().find(|tool| tool.key() == key) {
                Some(tool) => self.choose(tool),
                None => return false,
            },
        }
        true
    }

    /// Escape leaves the innermost thing first.
    fn step_back(self) {
        if self.tool.with_untracked(Option::is_some) {
            self.put_tool_away();
        } else if self.selection.with_untracked(Option::is_some) || self.selected.with_untracked(Option::is_some) {
            self.selection.set(None);
            self.selected.set(None);
        } else {
            self.find.close();
        }
    }
}
