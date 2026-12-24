//! What is typed.

use crate::{browser::pasted_text, notes::editor::Editor};
use leptos::{ev, prelude::*, task::spawn_local};
use vim::{Key, Mode};

const ESCAPE: Key = Key::plain('\u{1b}');

impl Editor {
    /// Whether the key was a command.
    pub fn vim_key(self, event: &ev::KeyboardEvent) -> bool {
        // Behind Ctrl+W, the next key is for the window.
        let is_for_window = self.document.app.steering.awaits_pane_key();
        if event.meta_key() || is_for_window || !untrack(|| self.has_vim()) {
            return false;
        }
        let name = event.key();
        let types_sign = event.get_modifier_state("AltGraph");
        let has_ctrl = event.ctrl_key() && !types_sign;
        if name == "Escape" || has_ctrl && name == "[" {
            self.vim_press(ESCAPE);
            // Lists close with the same key, and tools are put away.
            return name != "Escape";
        }
        if self.vim.mode.get_untracked() == Mode::Insert && self.vim.waiting.with_value(Option::is_none) {
            return false;
        }
        if event.alt_key() && !types_sign {
            return false;
        }
        let Some(sign) = sign_of(&name) else {
            if moves(&name) {
                self.with_vim(|vim, sheet| vim.moves_otherwise(sheet));
            }
            return false;
        };
        let key = if has_ctrl { Key::ctrl(sign.to_ascii_lowercase()) } else { Key::plain(sign) };
        let is_command = key.is_command() && !(has_ctrl && event.shift_key());
        if is_command {
            self.vim_press(key);
        }
        is_command
    }

    /// Letters from the keyboard of a phone, or some that were put together, such as `^`.
    pub fn vim_type(self, text: &str) {
        text.chars().for_each(|sign| self.vim_press(Key::plain(if sign == '\n' { '\r' } else { sign })));
    }

    fn vim_press(self, key: Key) {
        let is_waiting =
            self.vim.waiting.try_update_value(|waiting| waiting.as_mut().map(|keys| keys.push(key)).is_some());
        if is_waiting != Some(false) {
            return;
        }
        if !self.vim.vim.with_value(|vim| vim.wants_clipboard(key)) {
            return self.vim_do(key);
        }
        self.vim.waiting.set_value(Some(Vec::new()));
        spawn_local(async move {
            // Without permission, what was copied in here last is pasted.
            let pasted = pasted_text().await.filter(|text| !text.is_empty());
            let Some(waiting) = self.vim.waiting.try_update_value(Option::take).flatten() else { return };
            if let Some(text) = pasted {
                self.vim.vim.update_value(|vim| vim.pastes(text.replace("\r\n", "\n")));
            }
            self.vim_do(key);
            waiting.into_iter().for_each(|key| self.vim_press(key));
        });
    }

    fn vim_do(self, key: Key) {
        if key == ESCAPE {
            self.with_vim(|vim, sheet| vim.escape(sheet));
        } else if self.vim.mode.get_untracked() == Mode::Insert {
            // Typed while the clipboard was being read.
            self.write(&if key.sign == '\r' { '\n' } else { key.sign }.to_string());
        } else {
            self.with_vim(|vim, sheet| vim.press(sheet, key));
        }
    }
}

/// The sign that a key writes.
fn sign_of(name: &str) -> Option<char> {
    let mut signs = name.chars();
    match (name, signs.next(), signs.next()) {
        ("Enter", ..) => Some('\r'),
        ("Backspace", ..) => Some('\u{8}'),
        ("Tab", ..) => Some('\t'),
        (_, Some(sign), None) => Some(sign),
        _ => None,
    }
}

/// Whether the browser moves the cursor with this key.
fn moves(name: &str) -> bool {
    name.starts_with("Arrow") || matches!(name, "Home" | "End" | "PageUp" | "PageDown")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_some_keys_write_a_sign() {
        assert_eq!(["a", "ä", "Enter", "Backspace"].map(sign_of), [Some('a'), Some('ä'), Some('\r'), Some('\u{8}')]);
        assert_eq!(["Shift", "Dead", "ArrowUp", "Delete"].map(sign_of), [None; 4]);
        assert!(moves("ArrowUp") && moves("End") && !moves("Shift"));
    }
}
