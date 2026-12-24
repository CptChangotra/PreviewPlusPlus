use super::Emulator;
use crate::{Color, Flags, Style, parser::Parameters};

impl Emulator {
    pub(super) fn set_style(&mut self, parameters: &Parameters) {
        if parameters.is_empty() {
            self.style = Style::default();
        }
        let style = &mut self.style;
        let mut index = 0;
        while let Some(parts) = parameters.get(index) {
            let code = parts[0];
            match code {
                0 => *style = Style::default(),
                1 => style.flags |= Flags::BOLD,
                2 => style.flags |= Flags::FAINT,
                3 => style.flags |= Flags::ITALIC,
                4 => style.flags.set(Flags::UNDERLINE, parts.get(1) != Some(&0)),
                7 => style.flags |= Flags::INVERSE,
                8 => style.flags |= Flags::HIDDEN,
                9 => style.flags |= Flags::STRIKE,
                21 => style.flags |= Flags::UNDERLINE,
                22 => style.flags -= Flags::BOLD | Flags::FAINT,
                23 => style.flags -= Flags::ITALIC,
                24 => style.flags -= Flags::UNDERLINE,
                27 => style.flags -= Flags::INVERSE,
                28 => style.flags -= Flags::HIDDEN,
                29 => style.flags -= Flags::STRIKE,
                30..=37 => style.foreground = Color::Palette(code as u8 - 30),
                // 58 colours the underline, which is drawn like the text here.
                38 | 48 | 58 => {
                    let (color, used) = color(&parameters[index..]);
                    match (code, color) {
                        (38, Some(color)) => style.foreground = color,
                        (48, Some(color)) => style.background = color,
                        _ => {}
                    }
                    index += used;
                }
                39 => style.foreground = Color::Standard,
                40..=47 => style.background = Color::Palette(code as u8 - 40),
                49 => style.background = Color::Standard,
                90..=97 => style.foreground = Color::Palette(code as u8 - 90 + 8),
                100..=107 => style.background = Color::Palette(code as u8 - 100 + 8),
                _ => {}
            }
            index += 1;
        }
    }
}

/// `38;5;n` and `38;2;r;g;b`, with either separator. Also tells how many more parameters it took.
fn color(parameters: &Parameters) -> (Option<Color>, usize) {
    let byte = |number: usize| (number & 0xFF) as u8;
    let own = &parameters[0];
    if own.len() > 1 {
        let color = match own[1..] {
            [5, index, ..] => Some(Color::Palette(byte(index))),
            // There may be a colour space between the 2 and the red.
            [2, .., r, g, b] => Some(Color::Rgb(byte(r), byte(g), byte(b))),
            _ => None,
        };
        return (color, 0);
    }
    let at = |offset: usize| parameters.get(offset).map_or(0, |parts| parts[0]);
    match at(1) {
        5 => (Some(Color::Palette(byte(at(2)))), 2),
        2 => (Some(Color::Rgb(byte(at(2)), byte(at(3)), byte(at(4)))), 4),
        _ => (None, 0),
    }
}
