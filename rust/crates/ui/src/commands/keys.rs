use web_sys::KeyboardEvent;

/// A key combination. "Ctrl" is Command on a Mac.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Keys {
    ctrl: bool,
    alt: bool,
    shift: bool,
    key: &'static str,
}

impl Keys {
    pub const fn plain(key: &'static str) -> Self {
        Self { ctrl: false, alt: false, shift: false, key }
    }

    pub const fn ctrl(key: &'static str) -> Self {
        Self { ctrl: true, ..Self::plain(key) }
    }

    pub const fn alt(key: &'static str) -> Self {
        Self { alt: true, ..Self::plain(key) }
    }

    pub const fn with_shift(self) -> Self {
        Self { shift: true, ..self }
    }

    pub fn matches(self, event: &KeyboardEvent) -> bool {
        self.ctrl == (event.ctrl_key() || event.meta_key())
            && self.alt == event.alt_key()
            && self.shift == event.shift_key()
            && event.key().eq_ignore_ascii_case(self.key)
    }

    /// "Ctrl+Shift+F"
    pub fn label(self) -> String {
        let held = [(self.ctrl, "Ctrl+"), (self.alt, "Alt+"), (self.shift, "Shift+")];
        let held: String = held.into_iter().filter(|(is_held, _)| *is_held).map(|(_, name)| name).collect();
        let key = if self.key.len() == 1 { self.key.to_uppercase() } else { self.key.to_owned() };
        held + &key
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::Command;

    #[test]
    fn labels_read_like_a_menu() {
        assert_eq!(Keys::ctrl("f").with_shift().label(), "Ctrl+Shift+F");
        assert_eq!(Keys::plain("F1").label(), "F1");
    }

    #[test]
    fn no_two_commands_share_keys() {
        for (index, command) in Command::ALL.iter().enumerate() {
            assert!(Command::ALL[index + 1..].iter().all(|other| other.keys() != command.keys()), "{command:?}");
        }
    }
}
