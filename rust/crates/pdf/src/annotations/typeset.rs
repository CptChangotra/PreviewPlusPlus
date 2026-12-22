//! Line breaking and encoding for text boxes, which use Helvetica.
//!
//! Helvetica is one of the fonts every PDF viewer has, so nothing needs embedding.
//! It covers western European languages; other letters are kept in the annotation's
//! text but shown as `?` on the page.

use model::pdf::TEXT_BOX_LEADING;

/// Widths of the characters from space to `~`, in thousandths of the font size.
#[rustfmt::skip]
const WIDTHS: [u16; 95] = [
    278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278,
    556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
    1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
    667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
    333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556,
    556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584,
];

/// Characters 0x80 to 0x9F of the Windows encoding. Unassigned ones are spaces.
const WINDOWS_EXTRAS: &str = "€ ‚ƒ„…†‡ˆ‰Š‹Œ Ž  ‘’“”•–—˜™š›œ žŸ";

pub fn wrap(text: &str, width: f64, font_size: f64) -> Vec<String> {
    text.split('\n').flat_map(|paragraph| wrap_paragraph(paragraph, width, font_size)).collect()
}

pub fn height(text: &str, width: f64, font_size: f64) -> f64 {
    wrap(text, width, font_size).len() as f64 * font_size * TEXT_BOX_LEADING
}

/// The text as hexadecimal bytes in the Windows encoding.
pub fn hex(text: &str) -> String {
    text.chars().map(|char| format!("{:02X}", encode(char))).collect()
}

fn wrap_paragraph(paragraph: &str, width: f64, font_size: f64) -> Vec<String> {
    let mut lines = Vec::new();
    let mut line = String::new();
    for word in paragraph.split_inclusive(' ') {
        if !line.is_empty() && measure(&line, font_size) + measure(word.trim_end(), font_size) > width {
            lines.push(std::mem::take(&mut line));
        }
        for char in word.chars() {
            // A word longer than the whole line breaks wherever it has to.
            if !line.is_empty() && char != ' ' && measure(&line, font_size) + advance(char, font_size) > width {
                lines.push(std::mem::take(&mut line));
            }
            line.push(char);
        }
    }
    lines.push(line);
    lines
}

fn measure(text: &str, font_size: f64) -> f64 {
    text.chars().map(|char| advance(char, font_size)).sum()
}

fn advance(char: char, font_size: f64) -> f64 {
    let units = match char {
        ' '..='~' => WIDTHS[char as usize - 32],
        'À'..='Å' | 'È'..='Ë' | 'Ý' => 667,
        'Ç' | 'Ð' | 'Ñ' | 'Ù'..='Ü' => 722,
        'Ò'..='Ö' | 'Ø' => 778,
        'Ì'..='Ï' | 'ì'..='ï' | '’' | '‘' => 278,
        'Æ' | '…' | '—' | '™' | 'Œ' => 1000,
        'æ' => 889,
        'ß' => 611,
        _ => 556,
    };
    f64::from(units) * font_size / 1000.0
}

fn encode(char: char) -> u8 {
    match char {
        ' '..='~' | '\u{A0}'..='ÿ' => char as u8,
        '\t' => b' ',
        _ => WINDOWS_EXTRAS.chars().position(|extra| extra == char).map_or(b'?', |position| 0x80 + position as u8),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wraps_at_words_and_keeps_paragraphs() {
        // "aaaa" is 22.24 points wide at size 10, so two fit on a line with their space.
        assert_eq!(wrap("aaaa aaaa aaaa\n\nb", 50.0, 10.0), ["aaaa aaaa ", "aaaa", "", "b"]);
    }

    #[test]
    fn breaks_words_that_never_fit() {
        assert_eq!(wrap("aaaaaa", 12.0, 10.0), ["aa", "aa", "aa"]);
    }

    #[test]
    fn encodes_western_text_and_marks_the_rest() {
        assert_eq!(hex("Aü€–"), "41FC8096");
        assert_eq!(hex("ж"), "3F");
        assert_eq!(WINDOWS_EXTRAS.chars().count(), 32);
    }
}
