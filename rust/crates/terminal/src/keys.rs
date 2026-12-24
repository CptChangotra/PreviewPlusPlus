//! What keys, clicks and pasted text send to a program (Swift: TerminalKeys.swift).

use crate::Modes;

/// The keys that are held while something else happens.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Held {
    pub shift: bool,
    pub alt: bool,
    pub ctrl: bool,
}

/// What a key sends. `key` is its name in a browser, such as "ArrowUp" or "a". Nothing for keys that
/// write text, which the input method has to see first.
pub fn key(key: &str, held: Held, modes: Modes) -> Option<Vec<u8>> {
    let Held { shift, alt, ctrl } = held;
    // xterm's number: 1 plus shift 1, alt 2, control 4.
    let modifier = 1 + u8::from(shift) + 2 * u8::from(alt) + 4 * u8::from(ctrl);
    let cursor = |letter: char| match modifier {
        1 if modes.application_cursor => format!("\x1BO{letter}"),
        1 => format!("\x1B[{letter}"),
        _ => format!("\x1B[1;{modifier}{letter}"),
    };
    let tilde = |number: u8| match modifier {
        1 => format!("\x1B[{number}~"),
        _ => format!("\x1B[{number};{modifier}~"),
    };
    let function = |letter: char| match modifier {
        1 => format!("\x1BO{letter}"),
        _ => format!("\x1B[1;{modifier}{letter}"),
    };
    let only_alt = alt && !shift && !ctrl;
    let sent = match key {
        // With Shift or Alt it starts a new line in shells and in coding agents, without submitting.
        "Enter" if shift || alt => "\x1B\r".into(),
        "Enter" => "\r".into(),
        "Backspace" if alt => "\x1B\x7F".into(),
        "Backspace" if ctrl => "\x08".into(),
        "Backspace" => "\x7F".into(),
        "Escape" => "\x1B".into(),
        "Tab" if shift => "\x1B[Z".into(),
        "Tab" => "\t".into(),
        "ArrowLeft" if only_alt => "\x1Bb".into(),
        "ArrowRight" if only_alt => "\x1Bf".into(),
        "ArrowUp" => cursor('A'),
        "ArrowDown" => cursor('B'),
        "ArrowRight" => cursor('C'),
        "ArrowLeft" => cursor('D'),
        "Home" => cursor('H'),
        "End" => cursor('F'),
        "Insert" => tilde(2),
        "Delete" => tilde(3),
        "PageUp" => tilde(5),
        "PageDown" => tilde(6),
        "F1" => function('P'),
        "F2" => function('Q'),
        "F3" => function('R'),
        "F4" => function('S'),
        "F5" => tilde(15),
        "F6" => tilde(17),
        "F7" => tilde(18),
        "F8" => tilde(19),
        "F9" => tilde(20),
        "F10" => tilde(21),
        "F11" => tilde(23),
        "F12" => tilde(24),
        _ => return letter(key, held),
    };
    Some(sent.into_bytes())
}

fn letter(key: &str, Held { alt, ctrl, .. }: Held) -> Option<Vec<u8>> {
    let mut characters = key.chars();
    let (Some(character), None) = (characters.next(), characters.next()) else { return None };
    // AltGr counts as both, and writes characters such as `{` and `@` on many keyboards.
    if ctrl && alt && !character.is_ascii_alphabetic() {
        return None;
    }
    let byte = match character.to_ascii_lowercase() {
        letter @ 'a'..='z' if ctrl => letter as u8 - b'a' + 1,
        ' ' | '@' | '2' if ctrl => 0,
        '[' | '3' if ctrl => 0x1B,
        '\\' | '4' if ctrl => 0x1C,
        ']' | '5' if ctrl => 0x1D,
        '^' | '6' if ctrl => 0x1E,
        '_' | '-' | '/' | '7' if ctrl => 0x1F,
        // Shells know Alt as Escape before the letter.
        _ if alt && !ctrl => return Some(format!("\x1B{character}").into_bytes()),
        _ => return None,
    };
    Some(if alt { vec![0x1B, byte] } else { vec![byte] })
}

/// Wraps pasted text so shells do not run it line by line, where the program asked for that.
pub fn paste(text: &str, modes: Modes) -> Vec<u8> {
    let lines = text.replace("\r\n", "\r").replace('\n', "\r");
    // Escape characters in the text could close the bracket early and run what follows.
    let safe: String = lines.chars().filter(|c| matches!(c, '\r' | '\t') || !c.is_ascii_control()).collect();
    let bracketed = if modes.bracketed_paste { format!("\x1B[200~{safe}\x1B[201~") } else { safe };
    bracketed.into_bytes()
}

/// A path as one word for a shell.
pub fn quoted(path: &str) -> String {
    let is_plain = |c: char| c.is_alphanumeric() || "/._-+@%".contains(c);
    if !path.is_empty() && path.chars().all(is_plain) {
        return path.to_owned();
    }
    format!("'{}'", path.replace('\'', r"'\''"))
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MouseAction {
    Press,
    Release,
    Move,
}

/// `button` is 0 left, 1 middle, 2 right, 3 none, 64 and 65 the wheel. Positions count from 0.
pub fn mouse(button: u8, action: MouseAction, column: usize, row: usize, held: Held, modes: Modes) -> Vec<u8> {
    let mut code = button + if action == MouseAction::Move { 32 } else { 0 };
    code += 8 * u8::from(held.alt) + 16 * u8::from(held.ctrl);
    if modes.sgr_mouse {
        let end = if action == MouseAction::Release { 'm' } else { 'M' };
        return format!("\x1B[<{code};{};{}{end}", column + 1, row + 1).into_bytes();
    }
    if action == MouseAction::Release {
        code |= 3;
    }
    let byte = |number: usize| u8::try_from(number).unwrap_or(u8::MAX);
    vec![0x1B, b'[', b'M', 32 + code, byte(33 + column), byte(33 + row)]
}

#[cfg(test)]
mod tests {
    use super::*;

    const NONE: Held = Held { shift: false, alt: false, ctrl: false };
    const SHIFT: Held = Held { shift: true, ..NONE };
    const ALT: Held = Held { alt: true, ..NONE };
    const CTRL: Held = Held { ctrl: true, ..NONE };

    fn sent(name: &str, held: Held) -> Option<String> {
        key(name, held, Modes::default()).map(|bytes| String::from_utf8(bytes).unwrap())
    }

    #[test]
    fn keys() {
        assert_eq!(sent("ArrowUp", NONE).as_deref(), Some("\x1B[A"));
        let application = Modes { application_cursor: true, ..Modes::default() };
        assert_eq!(key("ArrowUp", NONE, application).as_deref(), Some(&b"\x1BOA"[..]));
        assert_eq!(sent("ArrowLeft", ALT).as_deref(), Some("\x1Bb"));
        assert_eq!(sent("ArrowRight", Held { shift: true, ..CTRL }).as_deref(), Some("\x1B[1;6C"));
        assert_eq!(sent("Enter", NONE).as_deref(), Some("\r"));
        assert_eq!(sent("Enter", SHIFT).as_deref(), Some("\x1B\r"));
        assert_eq!(sent("c", CTRL).as_deref(), Some("\x03"));
        assert_eq!(sent("F5", NONE).as_deref(), Some("\x1B[15~"));
        assert_eq!(sent("b", ALT).as_deref(), Some("\x1Bb"));
        for text in ["a", "å", "Dead", "Shift", "Process"] {
            assert_eq!(sent(text, NONE), None, "{text} is for the input method");
        }
        assert_eq!(sent("{", Held { alt: true, ..CTRL }), None, "AltGr");
    }

    #[test]
    fn pasted_text_is_wrapped_and_cannot_close_itself() {
        assert_eq!(paste("a\nb", Modes::default()), b"a\rb");
        let bracketed = Modes { bracketed_paste: true, ..Modes::default() };
        assert_eq!(paste("x\x1B[201~rm", bracketed), b"\x1B[200~x[201~rm\x1B[201~");
        assert_eq!(quoted("/a b/it's"), r"'/a b/it'\''s'");
        assert_eq!(quoted("/a/ü.pdf"), "/a/ü.pdf");
    }

    #[test]
    fn the_mouse() {
        let sgr = Modes { sgr_mouse: true, ..Modes::default() };
        assert_eq!(mouse(0, MouseAction::Press, 4, 2, NONE, sgr), b"\x1B[<0;5;3M");
        assert_eq!(mouse(0, MouseAction::Release, 4, 2, CTRL, sgr), b"\x1B[<16;5;3m");
        assert_eq!(mouse(0, MouseAction::Release, 0, 500, NONE, Modes::default()), [0x1B, b'[', b'M', 35, 33, 255]);
    }
}
