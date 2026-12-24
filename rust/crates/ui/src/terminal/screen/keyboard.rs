//! Which keys go to the shell, which act on the terminal, and which stay the app's.
//!
//! On a Mac the Command key keeps them apart. Here programs in the terminal want most combinations
//! with Ctrl and Alt for themselves, so the app keeps the ones with a second such key, as terminals
//! on Linux do.

use terminal::{
    Modes,
    keys::{self, Held},
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Press {
    /// For the shell.
    Send(Vec<u8>),
    /// It writes text, which the input method has to see first.
    Text,
    /// One of the app's shortcuts, or nothing.
    App,
    /// It would act on the document, which is not what has the focus.
    Nothing,
    Copy,
    Paste,
    SelectAll,
    Clear,
    Close,
    FontSize(Change),
    Scroll(Scroll),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Change {
    Larger,
    Smaller,
    Usual,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scroll {
    PageUp,
    PageDown,
    Top,
    Bottom,
}

/// `key` is the key's name in a browser. `is_alternate` tells that a program uses the whole screen.
pub fn press(key: &str, held: Held, modes: Modes, is_alternate: bool) -> Press {
    let letter = key.to_ascii_lowercase();
    let scroll = |to| if is_alternate { None } else { Some(Press::Scroll(to)) };
    let own = match (held.ctrl, held.alt, held.shift) {
        (false, false, true) => match key {
            "PageUp" => scroll(Scroll::PageUp),
            "PageDown" => scroll(Scroll::PageDown),
            "Home" => scroll(Scroll::Top),
            "End" => scroll(Scroll::Bottom),
            _ => None,
        },
        (true, false, _) if matches!(key, "+" | "=") => Some(Press::FontSize(Change::Larger)),
        (true, false, false) => match key {
            "-" => Some(Press::FontSize(Change::Smaller)),
            "0" => Some(Press::FontSize(Change::Usual)),
            // Tabs, settings, and the terminal itself.
            "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "Tab" | "," | "j" => Some(Press::App),
            _ => None,
        },
        (true, false, true) => match letter.as_str() {
            "c" => Some(Press::Copy),
            "v" => Some(Press::Paste),
            "a" => Some(Press::SelectAll),
            "k" => Some(Press::Clear),
            "w" => Some(Press::Close),
            "z" => Some(Press::Nothing),
            _ => Some(Press::App),
        },
        (true, true, _) if letter.len() == 1 && letter.as_bytes()[0].is_ascii_alphanumeric() => Some(Press::App),
        (false, true, true) if key != "Enter" => Some(Press::App),
        _ => None,
    };
    own.unwrap_or_else(|| keys::key(key, held, modes).map_or(Press::Text, Press::Send))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pressed(keys: &str) -> Press {
        let mut held = Held::default();
        let mut key = "";
        for part in keys.split(' ') {
            match part {
                "Ctrl" => held.ctrl = true,
                "Alt" => held.alt = true,
                "Shift" => held.shift = true,
                other => key = other,
            }
        }
        press(key, held, Modes::default(), false)
    }

    #[test]
    fn programs_get_the_simple_combinations() {
        assert_eq!(pressed("Ctrl c"), Press::Send(vec![3]));
        assert_eq!(pressed("Ctrl w"), Press::Send(vec![23]));
        assert_eq!(pressed("Alt f"), Press::Send(b"\x1Bf".to_vec()));
        assert_eq!(pressed("ArrowUp"), Press::Send(b"\x1B[A".to_vec()));
        assert_eq!(pressed("Alt Shift Enter"), Press::Send(b"\x1B\r".to_vec()));
        assert_eq!(pressed("a"), Press::Text);
        assert_eq!(pressed("Dead"), Press::Text);
    }

    #[test]
    fn the_app_keeps_the_others() {
        for keys in ["Ctrl j", "Ctrl Alt j", "Ctrl Alt t", "Ctrl Shift F", "Ctrl 2", "Ctrl Tab", "Alt Shift D"] {
            assert_eq!(pressed(keys), Press::App, "{keys}");
        }
        assert_eq!(pressed("Ctrl Alt {"), Press::Text, "AltGr writes this on some keyboards");
    }

    #[test]
    fn some_act_on_the_terminal() {
        assert_eq!(pressed("Ctrl Shift C"), Press::Copy);
        assert_eq!(pressed("Ctrl Shift W"), Press::Close);
        assert_eq!(pressed("Ctrl +"), Press::FontSize(Change::Larger));
        assert_eq!(pressed("Shift PageUp"), Press::Scroll(Scroll::PageUp));
        let shift = Held { shift: true, ..Held::default() };
        assert!(matches!(press("PageUp", shift, Modes::default(), true), Press::Send(_)), "for the program");
    }
}
