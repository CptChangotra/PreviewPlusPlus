//! The fonts that every PDF viewer has. Text in them needs nothing embedded, but covers western languages only.

mod widths;

use crate::face::Height;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Standard {
    family: Family,
    is_bold: bool,
    is_italic: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
enum Family {
    Helvetica,
    Times,
    Courier,
}

/// Characters 0x80 to 0x9F of the Windows encoding. Unassigned ones are spaces.
const WINDOWS_EXTRAS: &str = "€ ‚ƒ„…†‡ˆ‰Š‹Œ Ž  ‘’“”•–—˜™š›œ žŸ";

impl Standard {
    /// By the name in a PDF, such as "Times-BoldItalic". Short names are common in forms.
    pub fn named(name: &str) -> Option<Self> {
        let (family, style) = name.split_once('-').unwrap_or((name, ""));
        let family = match family {
            "Helvetica" | "Helv" => Family::Helvetica,
            "Times" | "TiRo" => Family::Times,
            "Courier" | "Cour" => Family::Courier,
            _ => return None,
        };
        let (is_bold, is_italic) = match style {
            "" | "Roman" => (false, false),
            "Bold" => (true, false),
            "Italic" | "Oblique" => (false, true),
            "BoldItalic" | "BoldOblique" => (true, true),
            _ => return None,
        };
        Some(Self { family, is_bold, is_italic })
    }

    /// The one that looks most like a font which is not installed.
    pub fn instead_of(name: &str) -> Self {
        let name = name.to_lowercase();
        let has = |parts: &[&str]| parts.iter().any(|part| name.contains(part));
        let family = if has(&["mono", "courier", "menlo", "consolas", "code", "monaco"]) {
            Family::Courier
        } else if !has(&["sans"]) && has(&["times", "serif", "georgia", "garamond", "palatino", "book", "roman"]) {
            Family::Times
        } else {
            Family::Helvetica
        };
        Self { family, is_bold: has(&["bold", "black", "heavy"]), is_italic: has(&["italic", "oblique"]) }
    }

    pub fn name(self) -> &'static str {
        match (self.family, self.is_bold, self.is_italic) {
            (Family::Helvetica, false, false) => "Helvetica",
            (Family::Helvetica, true, false) => "Helvetica-Bold",
            (Family::Helvetica, false, true) => "Helvetica-Oblique",
            (Family::Helvetica, true, true) => "Helvetica-BoldOblique",
            (Family::Times, false, false) => "Times-Roman",
            (Family::Times, true, false) => "Times-Bold",
            (Family::Times, false, true) => "Times-Italic",
            (Family::Times, true, true) => "Times-BoldItalic",
            (Family::Courier, false, false) => "Courier",
            (Family::Courier, true, false) => "Courier-Bold",
            (Family::Courier, false, true) => "Courier-Oblique",
            (Family::Courier, true, true) => "Courier-BoldOblique",
        }
    }

    /// All of them with family and style, for lists.
    pub fn all() -> impl Iterator<Item = (Self, &'static str, &'static str)> {
        let families = [(Family::Helvetica, "Helvetica"), (Family::Times, "Times"), (Family::Courier, "Courier")];
        families.into_iter().flat_map(|(family, name)| {
            let slanted = if family == Family::Times { ["Italic", "Bold Italic"] } else { ["Oblique", "Bold Oblique"] };
            [("Regular", false, false), ("Bold", true, false), (slanted[0], false, true), (slanted[1], true, true)]
                .map(|(style, is_bold, is_italic)| (Self { family, is_bold, is_italic }, name, style))
        })
    }

    pub fn is_bold(self) -> bool {
        self.is_bold
    }

    /// The same line height that browsers and macOS give these fonts.
    pub fn height(self) -> Height {
        let (ascent, descent) = match self.family {
            Family::Helvetica => (0.905, 0.212),
            Family::Times => (0.891, 0.216),
            Family::Courier => (0.833, 0.300),
        };
        Height { ascent, descent, leading: 0.033 }
    }

    /// In thousandths of the font size.
    pub fn advance(self, char: char) -> u16 {
        let widths = match (self.family, self.is_bold, self.is_italic) {
            (Family::Courier, ..) => return 600,
            (Family::Helvetica, false, _) => &widths::HELVETICA,
            (Family::Helvetica, true, _) => &widths::HELVETICA_BOLD,
            (Family::Times, false, false) => &widths::TIMES,
            (Family::Times, true, false) => &widths::TIMES_BOLD,
            (Family::Times, false, true) => &widths::TIMES_ITALIC,
            (Family::Times, true, true) => &widths::TIMES_BOLD_ITALIC,
        };
        match char {
            ' '..='~' => widths[char as usize - 32],
            '…' | '—' | '™' | 'Æ' | 'Œ' | '‰' => 1000,
            _ => widths[base_of(char) as usize - 32],
        }
    }

    /// The byte that stands for a character in the Windows encoding.
    pub fn encode(char: char) -> Option<u8> {
        match char {
            ' '..='~' | '\u{A0}'..='ÿ' => Some(char as u8),
            '\t' => Some(b' '),
            _ => WINDOWS_EXTRAS.chars().position(|extra| extra == char).map(|position| 0x80 + position as u8),
        }
    }
}

/// A plain character that is just as wide.
fn base_of(char: char) -> char {
    match char {
        'À'..='Å' => 'A',
        'Ç' => 'C',
        'È'..='Ë' => 'E',
        'Ì'..='Ï' => 'I',
        'Ð' => 'D',
        'Ñ' => 'N',
        'Ò'..='Ö' | 'Ø' => 'O',
        'Ù'..='Ü' => 'U',
        'Ý' | 'Ÿ' => 'Y',
        'Š' | 'Þ' => 'S',
        'Ž' => 'Z',
        'à'..='å' => 'a',
        'ç' => 'c',
        'è'..='ë' => 'e',
        'ì'..='ï' => 'i',
        'ñ' => 'n',
        'ý' | 'ÿ' => 'y',
        'š' => 's',
        'ž' => 'z',
        'æ' | 'œ' => 'w',
        '‘' | '’' | '‚' => '.',
        '“' | '”' | '„' => '(',
        '¡' => '!',
        '\u{A0}' | '\t' | '·' => ' ',
        '°' | '²' | '³' | '¹' | '¨' | '¯' | '´' | '¸' => '(',
        '±' | '×' | '÷' | '¬' => '+',
        '©' | '®' => 'O',
        _ => 'o',
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_lead_there_and_back() {
        for (font, ..) in Standard::all() {
            assert_eq!(Standard::named(font.name()), Some(font));
        }
        assert_eq!(Standard::named("Helv").map(Standard::name), Some("Helvetica"));
        assert_eq!(Standard::named("Helvetica-Neue"), None);
    }

    #[test]
    fn missing_fonts_have_a_stand_in() {
        let instead = |name| Standard::instead_of(name).name();
        assert_eq!(instead("GillSans-Bold"), "Helvetica-Bold");
        assert_eq!(instead("Palatino-BoldItalic"), "Times-BoldItalic");
        assert_eq!(instead("NotoSerif"), "Times-Roman");
        assert_eq!(instead("PTSerif-Sans"), "Helvetica");
        assert_eq!(instead("Menlo-Regular"), "Courier");
    }

    #[test]
    fn western_text_can_be_written() {
        assert_eq!(['A', 'ü', '€', '–'].map(Standard::encode), [Some(0x41), Some(0xFC), Some(0x80), Some(0x96)]);
        assert_eq!(Standard::encode('ж'), None);
        assert_eq!(WINDOWS_EXTRAS.chars().count(), 32);
        let helvetica = Standard::named("Helvetica").unwrap();
        assert_eq!((helvetica.advance('Ä'), helvetica.advance('a')), (667, 556));
    }
}
