//! What a file says before its first letter.

use crate::style::{Color, Style};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Font {
    /// How the text refers to it.
    pub number: i32,
    /// Such as `fswiss`, for programs that do not have this font.
    pub class: String,
    /// The table for letters that are only given as a number.
    pub charset: i32,
    /// Of a family, see [`Style::font`].
    pub name: String,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Head {
    pub default_font: i32,
    pub fonts: Vec<Font>,
    /// The first one stands for "no colour".
    pub colors: Vec<Option<Color>>,
    /// Groups that are kept as they are: styles, the author and title, headers and footers.
    pub kept: Vec<String>,
    /// The size of the paper and the like, with their backslashes.
    pub page: String,
}

impl Head {
    pub(crate) fn font(&self, number: i32) -> Option<&Font> {
        self.fonts.iter().find(|font| font.number == number)
    }

    /// The number of a font, which gets one if it has none yet.
    pub(crate) fn number_of(&mut self, name: &str) -> i32 {
        if let Some(font) = self.fonts.iter().find(|font| font.name == name) {
            return font.number;
        }
        let number = self.fonts.iter().map(|font| font.number + 1).max().unwrap_or(0);
        self.fonts.push(Font { number, class: "fnil".to_owned(), charset: 0, name: name.to_owned() });
        number
    }

    pub(crate) fn index_of(&mut self, color: Color) -> usize {
        if self.colors.is_empty() {
            self.colors.push(None);
        }
        let known = self.colors.iter().position(|known| *known == Some(color));
        known.unwrap_or_else(|| {
            self.colors.push(Some(color));
            self.colors.len() - 1
        })
    }
}

/// Macs write "Helvetica-Bold" where others write "Helvetica" and that it is bold.
/// Returns the family, and whether the name says bold and italic.
pub(crate) fn base_name(name: &str) -> (&str, bool, bool) {
    let endings = [
        ("-BoldItalicMT", true, true),
        ("-BoldItalic", true, true),
        ("-BoldOblique", true, true),
        ("-BoldMT", true, false),
        ("-Bold", true, false),
        ("-ItalicMT", false, true),
        ("-Italic", false, true),
        ("-Oblique", false, true),
        ("-Regular", false, false),
        ("-Roman", false, false),
    ];
    let found = endings.iter().find_map(|(ending, bold, italic)| Some((name.strip_suffix(ending)?, *bold, *italic)));
    match found.filter(|(family, ..)| !family.is_empty()) {
        Some(("TimesNewRomanPS", bold, italic)) => ("Times New Roman", bold, italic),
        Some(("CourierNewPS", bold, italic)) => ("Courier New", bold, italic),
        Some(found) => found,
        None => match name {
            "" => (Style::DEFAULT_FONT, false, false),
            "ArialMT" => ("Arial", false, false),
            "TimesNewRomanPSMT" => ("Times New Roman", false, false),
            "CourierNewPSMT" => ("Courier New", false, false),
            _ => (name, false, false),
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_from_macs_are_taken_apart() {
        assert_eq!(base_name("Helvetica-BoldOblique"), ("Helvetica", true, true));
        assert_eq!(base_name("Arial-ItalicMT"), ("Arial", false, true));
        assert_eq!(base_name("TimesNewRomanPS-BoldMT"), ("Times New Roman", true, false));
        assert_eq!(base_name("Calibri"), ("Calibri", false, false));
        assert_eq!(base_name("HelveticaNeue-Light"), ("HelveticaNeue-Light", false, false));
    }
}
