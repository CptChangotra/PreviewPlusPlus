//! Counting words (Swift: MarkdownTextStatistics).

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Count {
    pub words: usize,
    pub characters: usize,
}

impl Count {
    /// Counts a note. The properties at its top are no text.
    pub fn of(note: &str) -> Self {
        Self { characters: note.chars().count(), ..Self::of_part(without_properties(note)) }
    }

    pub fn of_part(text: &str) -> Self {
        let words = text.split_whitespace().filter(|word| word.chars().any(char::is_alphanumeric)).count();
        Self { words, characters: text.chars().count() }
    }

    /// At 200 words a minute.
    pub const fn minutes(self) -> usize {
        self.words.div_ceil(200)
    }
}

fn without_properties(note: &str) -> &str {
    let Some(rest) = note.strip_prefix("---\n") else { return note };
    match rest.find("\n---") {
        Some(end) => rest[end + 4..].trim_start_matches(['-', ' ', '\r']).trim_start_matches('\n'),
        None => note,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_words_and_not_signs() {
        let count = Count::of("# Two words\n\n- [ ] one more — done");
        assert_eq!((count.words, count.minutes()), (5, 1));
    }

    #[test]
    fn properties_do_not_count() {
        assert_eq!(Count::of("---\ntags: [a, b]\n---\nJust this").words, 2);
        assert_eq!(Count::of("---\nnever closed").words, 2);
    }
}
