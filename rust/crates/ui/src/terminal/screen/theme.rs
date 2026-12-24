//! The terminal's colours (Swift: TerminalTheme.swift).

use terminal::{Color, Flags, Style};

pub type Rgb = (u8, u8, u8);

/// The sixteen named colours, in the same muted family as the app's code blocks.
const DARK: [u32; 16] = [
    0x3B3F47, 0xD98A8A, 0x9DB585, 0xD1B98C, 0x8FB3CC, 0xB7A8D0, 0x8FC1BC, 0xCBCCC6, //
    0x7A808A, 0xE8A3A3, 0xB5CC9C, 0xE4CFA4, 0xA9CBE2, 0xCDBFE4, 0xA8D6D1, 0xF2F2EE,
];
const LIGHT: [u32; 16] = [
    0x3A3F48, 0xA84850, 0x526E35, 0x7D5F1C, 0x3A6A94, 0x72589A, 0x2F736D, 0x8A8F97, //
    0x5F6670, 0xB5434D, 0x47662A, 0x8A6410, 0x2B6196, 0x6B4A9C, 0x22706A, 0x2A2D33,
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Theme {
    pub foreground: Rgb,
    /// What is behind the text on average, for reversed text and for programs that ask.
    pub background: Rgb,
    named: &'static [u32; 16],
}

/// How one piece of text is painted.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Paint {
    pub front: Rgb,
    pub alpha: f64,
    pub back: Option<Rgb>,
}

impl Theme {
    pub const fn new(is_dark: bool) -> Self {
        if is_dark {
            Self { foreground: (219, 219, 217), background: (28, 28, 31), named: &DARK }
        } else {
            Self { foreground: (41, 43, 48), background: (245, 245, 242), named: &LIGHT }
        }
    }

    pub fn paint(&self, style: Style) -> Paint {
        let is_bold = style.flags.contains(Flags::BOLD);
        // Bold text in a named colour is drawn in its bright version, as terminals always have.
        let text = match style.foreground {
            Color::Palette(index @ 0..8) if is_bold => Color::Palette(index + 8),
            color => color,
        };
        let mut front = self.color(text).unwrap_or(self.foreground);
        let mut back = self.color(style.background);
        if style.flags.contains(Flags::INVERSE) {
            (front, back) = (back.unwrap_or(self.background), Some(front));
        }
        Paint { front, back, alpha: if style.flags.contains(Flags::FAINT) { 0.6 } else { 1.0 } }
    }

    fn color(&self, color: Color) -> Option<Rgb> {
        let Color::Palette(index @ 0..16) = color else { return color.fixed_rgb() };
        let [_, red, green, blue] = self.named[usize::from(index)].to_be_bytes();
        Some((red, green, blue))
    }
}

pub fn css((red, green, blue): Rgb, alpha: f64) -> String {
    format!("rgb({red} {green} {blue} / {alpha})")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn styles_become_colours() {
        let theme = Theme::new(true);
        let style = |foreground, flags| Style { foreground, flags, ..Style::default() };
        let paint = |style| theme.paint(style);
        assert_eq!(paint(Style::default()), Paint { front: theme.foreground, alpha: 1.0, back: None });
        assert_eq!(paint(style(Color::Palette(1), Flags::empty())).front, (0xD9, 0x8A, 0x8A));
        assert_eq!(paint(style(Color::Palette(1), Flags::BOLD)).front, (0xE8, 0xA3, 0xA3));
        assert_eq!(paint(style(Color::Palette(16), Flags::FAINT)), Paint { front: (0, 0, 0), alpha: 0.6, back: None });
        let reversed = paint(style(Color::Standard, Flags::INVERSE));
        assert_eq!((reversed.front, reversed.back), (theme.background, Some(theme.foreground)));
    }
}
