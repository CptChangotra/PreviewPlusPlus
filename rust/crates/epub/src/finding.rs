//! Finds words in a whole book (Swift: EPUBChapterText.swift).

use super::EpubFile;
use find::Pattern;
use model::book::BookMatch;
use std::collections::HashMap;

impl EpubFile {
    /// Every match, in the order of reading. A chapter that cannot be read is left out.
    pub fn find(&mut self, pattern: &Pattern, limit: usize) -> Vec<BookMatch> {
        let mut found = Vec::new();
        for chapter in 0..self.book.chapters.len() {
            let Ok(text) = self.chapter_text(chapter) else { continue };
            found.extend(in_chapter(pattern, &text, chapter, limit - found.len()));
            if found.len() >= limit {
                break;
            }
        }
        found
    }
}

/// The page of a book knows nothing of patterns. It counts the places with the very same words.
fn in_chapter(pattern: &Pattern, text: &str, chapter: usize, limit: usize) -> Vec<BookMatch> {
    // How often some words were there up to a position.
    let mut known = HashMap::<&str, (usize, usize)>::new();
    let hit = |range: std::ops::Range<usize>| {
        let words = &text[range.clone()];
        let (nth, counted) = known.entry(words).or_default();
        *nth += text[*counted..range.start].matches(words).count();
        *counted = range.start;
        BookMatch { chapter, words: words.to_owned(), nth: *nth }
    };
    pattern.ranges(text, limit).into_iter().map(hit).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::search::FindOptions;

    #[test]
    fn counts_the_same_words_and_not_the_matches() {
        let options = FindOptions { whole_word: true, ..FindOptions::default() };
        let pattern = Pattern::new("ring", options).unwrap().unwrap();
        let found = in_chapter(&pattern, "string ring Ring, a ring", 4, 10);
        let found: Vec<_> = found.iter().map(|hit| (hit.words.as_str(), hit.nth)).collect();
        // "string" has the words as well.
        assert_eq!(found, [("ring", 1), ("Ring", 0), ("ring", 2)]);
        assert_eq!(in_chapter(&pattern, "ring ring ring", 0, 2).len(), 2);
    }
}
