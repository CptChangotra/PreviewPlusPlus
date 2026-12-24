use unicode_width::UnicodeWidthChar;

/// Columns a character takes: 0 joins the previous one.
pub fn columns(character: char) -> u8 {
    match character {
        '\0'..='\u{2FF}' => 1,
        // Variants and skin tones belong to the emoji before them.
        '\u{200B}' | '\u{FE00}'..='\u{FE0F}' | '\u{1F3FB}'..='\u{1F3FF}' => 0,
        // Two of these make a flag.
        '\u{1F1E6}'..='\u{1F1FF}' => 2,
        _ => character.width().unwrap_or(0) as u8,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn some_characters_are_wide_and_some_are_nothing() {
        for (character, width) in [('a', 1), ('é', 1), ('漢', 2), ('👩', 2), ('\u{301}', 0), ('\u{200D}', 0), ('─', 1)]
        {
            assert_eq!(columns(character), width, "{character:?}");
        }
    }
}
