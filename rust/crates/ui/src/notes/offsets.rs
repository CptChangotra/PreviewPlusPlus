//! Browsers count in UTF-16 units, Rust counts in bytes.

/// The byte at which the `units`-th UTF-16 unit starts.
pub fn to_bytes(text: &str, units: u32) -> usize {
    let mut seen = 0;
    for (index, char) in text.char_indices() {
        if seen >= units {
            return index;
        }
        seen += char.len_utf16() as u32;
    }
    text.len()
}

pub fn to_units(text: &str, bytes: usize) -> u32 {
    text[..bytes].encode_utf16().count() as u32
}

/// The start of the line that contains `position`.
pub fn line_start(text: &str, position: usize) -> usize {
    text[..position].rfind('\n').map_or(0, |index| index + 1)
}

/// The end of the line that contains `position`, without its line break.
pub fn line_end(text: &str, position: usize) -> usize {
    text[position..].find('\n').map_or(text.len(), |index| position + index)
}

/// Where a line starts. Lines count from zero.
pub fn start_of_line(text: &str, line: usize) -> usize {
    if line == 0 { 0 } else { text.match_indices('\n').nth(line - 1).map_or(text.len(), |(index, _)| index + 1) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_around_umlauts_and_emoji() {
        let text = "ü😀x";
        for (units, bytes) in [(0, 0), (1, 2), (3, 6), (4, 7)] {
            assert_eq!((to_bytes(text, units), to_units(text, bytes)), (bytes, units));
        }
    }

    #[test]
    fn finds_lines() {
        let text = "ab\ncd\n";
        assert_eq!((line_start(text, 4), line_end(text, 3)), (3, 5));
        assert_eq!([0, 1, 2, 9].map(|line| start_of_line(text, line)), [0, 3, 6, 6]);
    }
}
