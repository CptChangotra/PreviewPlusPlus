use web_sys::KeyboardEvent;

/// A key combination. The Mac's Command key is Ctrl here.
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

    pub const fn ctrl_shift(key: &'static str) -> Self {
        Self { ctrl: true, ..Self::plain(key) }.with_shift()
    }

    pub const fn ctrl_alt(key: &'static str) -> Self {
        Self { ctrl: true, ..Self::alt(key) }
    }

    pub const fn alt_shift(key: &'static str) -> Self {
        Self::alt(key).with_shift()
    }

    pub const fn with_shift(self) -> Self {
        Self { shift: true, ..self }
    }

    pub fn matches(self, event: &KeyboardEvent) -> bool {
        let held = (event.ctrl_key() || event.meta_key(), event.alt_key());
        held == (self.ctrl, self.alt) && self.is_pressed(&event.key(), &event.code(), event.shift_key())
    }

    /// `key` is what the keyboard's layout makes of it, `code` is where the key lies.
    fn is_pressed(self, key: &str, code: &str, shift: bool) -> bool {
        match self.key {
            // Some layouts need Shift to write them, others do not.
            "+" => matches!(key, "+" | "="),
            "-" => matches!(key, "-" | "_"),
            _ if shift != self.shift => false,
            // With Shift held, a digit's key writes a sign.
            digit if digit.len() == 1 && digit.as_bytes()[0].is_ascii_digit() => {
                code.strip_prefix("Digit") == Some(digit) || key == digit
            }
            wanted => key.eq_ignore_ascii_case(wanted),
        }
    }

    /// One part for each key cap: "Ctrl", "Shift", "F".
    pub fn parts(self) -> Vec<String> {
        let held = [(self.ctrl, "Ctrl"), (self.alt, "Alt"), (self.shift, "Shift")];
        let held = held.into_iter().filter(|(is_held, _)| *is_held).map(|(_, name)| name.to_owned());
        held.chain([match self.key {
            "ArrowLeft" => "←".to_owned(),
            "ArrowRight" => "→".to_owned(),
            "ArrowUp" => "↑".to_owned(),
            "ArrowDown" => "↓".to_owned(),
            "Backspace" => "⌫".to_owned(),
            "Escape" => "Esc".to_owned(),
            key if key.len() == 1 => key.to_uppercase(),
            key => key.to_owned(),
        }])
        .collect()
    }

    /// "Ctrl+Shift+F"
    pub fn label(self) -> String {
        self.parts().join("+")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn labels_read_like_a_menu() {
        assert_eq!(Keys::ctrl_shift("f").label(), "Ctrl+Shift+F");
        assert_eq!(Keys::plain("F1").label(), "F1");
        assert_eq!(Keys::ctrl_alt("Backspace").parts(), ["Ctrl", "Alt", "⌫"]);
    }

    #[test]
    fn digits_and_signs_work_on_every_layout() {
        assert!(Keys::ctrl_shift("1").is_pressed("!", "Digit1", true));
        assert!(Keys::ctrl("1").is_pressed("1", "Numpad1", false));
        assert!(!Keys::ctrl("1").is_pressed("!", "Digit1", true));
        assert!(Keys::ctrl("+").is_pressed("+", "BracketRight", false), "German");
        assert!(Keys::ctrl("+").is_pressed("+", "Equal", true), "American");
        assert!(Keys::ctrl("z").is_pressed("z", "KeyY", false), "German again");
    }
}
