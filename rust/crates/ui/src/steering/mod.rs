//! Vim's keys for everything around the text: the panes, the lists of the left island, and documents
//! without a cursor. They work wherever nothing is being typed.
//!
//! * `panes` moves the keyboard between them, with Ctrl+W.
//! * `lists` walks through the left island, `rows` through its simpler lists.
//! * `documents` scrolls.
//!
//! Swift: WorkspaceSessionController+VimNavigation.swift

mod documents;
mod lists;
mod panes;
mod rows;

pub use lists::{ListKey, use_list};
pub use rows::{show_row, use_rows};

use crate::{
    browser::{closest, is_editable},
    state::App,
};
use leptos::{ev::KeyboardEvent, prelude::*};
use model::session::MarkdownMode;

/// Behind Ctrl+W, before the key that says what to do.
const PANE: &str = "w";

#[derive(Clone, Copy)]
pub struct Steering {
    /// The start of a command: a count, "g" or [`PANE`].
    typed: StoredValue<String>,
    /// Whether the left island has the keyboard.
    pub is_in_list: RwSignal<bool>,
    /// For the list that is open, which alone knows its rows. The number tells two of the same apart.
    pressed: RwSignal<Option<(u32, ListKey)>>,
}

impl Steering {
    pub fn new() -> Self {
        Self { typed: StoredValue::default(), is_in_list: RwSignal::new(false), pressed: RwSignal::new(None) }
    }

    /// Whether the next key says what to do with the panes, also inside of a text.
    pub fn awaits_pane_key(self) -> bool {
        self.typed.with_value(|typed| typed == PANE)
    }

    pub fn leave_list(self) {
        if self.is_in_list.get_untracked() {
            self.is_in_list.set(false);
        }
    }
}

impl App {
    /// Whether the key was one of these.
    pub fn steer(self, event: &KeyboardEvent) -> bool {
        let name = event.key();
        // They are held down for the key that follows.
        if matches!(name.as_str(), "Control" | "Shift" | "Alt" | "AltGraph" | "Meta") {
            return false;
        }
        let steering = self.steering;
        let typed = steering.typed.try_update_value(std::mem::take).unwrap_or_default();
        let is_wanted = self.settings.with_untracked(|settings| settings.notes.vim);
        // With Ctrl and Shift, the letters belong to the app.
        let is_shortcut = event.meta_key() || event.ctrl_key() && event.shift_key();
        if !is_wanted || is_shortcut || self.is_busy(event) || self.is_typing(event) {
            return false;
        }
        let key = match name.as_str() {
            "ArrowDown" => "j",
            "ArrowUp" => "k",
            "ArrowLeft" => "h",
            "ArrowRight" => "l",
            other => other,
        };
        let (has_ctrl, is_plain) = (event.ctrl_key(), !event.ctrl_key() && !event.alt_key());
        if typed == PANE {
            self.pane_key(key);
            return true;
        }
        if has_ctrl && !event.alt_key() && key == "w" {
            steering.typed.set_value(PANE.to_owned());
            return true;
        }
        if steering.is_in_list.get_untracked() {
            return is_plain && self.list_key(key, &typed);
        }
        // After a change of tabs nothing has the keyboard. The text takes it, and this key.
        if let Some(editor) = untrack(|| self.focused_note())
            && !editor.has_focus()
            && name != "Escape"
            && editor.takes_commands()
            && untrack(|| editor.document.mode() == MarkdownMode::Edit)
        {
            editor.focus();
            return editor.vim_key(event);
        }
        // The arrows already do that by themselves.
        let is_arrow = key != name;
        !is_arrow && !event.alt_key() && self.document_key(key, has_ctrl, &typed)
    }

    /// Whether something lies above the window that wants the keys.
    fn is_busy(self, event: &KeyboardEvent) -> bool {
        self.overlay.with_untracked(Option::is_some)
            || self.switcher.with_untracked(Option::is_some)
            || self.countdown.with_untracked(Option::is_some)
            || self.draft.with_untracked(Option::is_some)
            || closest(event.target(), "[role=menu], [role=dialog]").is_some()
    }

    /// Whether a letter would be written. In Vim's Normal mode letters are commands.
    fn is_typing(self, event: &KeyboardEvent) -> bool {
        let is_commanded =
            || untrack(|| self.focused_note()).is_some_and(|editor| editor.has_focus() && editor.takes_commands());
        is_editable(event.target()) && !is_commanded()
    }
}
