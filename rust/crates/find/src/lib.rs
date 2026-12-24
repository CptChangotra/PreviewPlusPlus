//! Finds words in a text, with the options of the find bar.
//!
//! PDFs and notes share it, so that a search means the same in both
//! (Swift: DocumentSearch.swift).

use model::search::FindOptions;
use regex::{Regex, RegexBuilder};
use std::ops::Range;
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

/// Something to look for.
#[derive(Clone, Debug)]
pub struct Pattern {
    regex: Regex,
    options: FindOptions,
}

impl Pattern {
    /// `None` if there is nothing to look for. The error says what is wrong with a regular expression.
    pub fn new(query: &str, options: FindOptions) -> Result<Option<Self>, String> {
        let folded = if options.relaxed { fold(query) } else { query.to_owned() };
        let without_spaces = || folded.chars().filter(|char| !char.is_whitespace());
        let pattern = match options {
            FindOptions { regex: true, .. } => folded,
            FindOptions { relaxed: true, whole_word: true, .. } => {
                let letters: Vec<String> = without_spaces().map(|char| regex::escape(&char.to_string())).collect();
                letters.join(r"\s*")
            }
            FindOptions { relaxed: true, .. } => regex::escape(&without_spaces().collect::<String>()),
            _ => regex::escape(&folded),
        };
        if pattern.is_empty() {
            return Ok(None);
        }
        let pattern =
            if options.whole_word { format!(r"\b{{start-half}}(?:{pattern})\b{{end-half}}") } else { pattern };
        let regex = RegexBuilder::new(&pattern).case_insensitive(!options.match_case).build();
        match regex {
            Ok(regex) => Ok(Some(Self { regex, options })),
            Err(error) => Err(error.to_string().lines().last().unwrap_or_default().to_owned()),
        }
    }

    /// Where it is, in bytes.
    pub fn ranges(&self, text: &str, limit: usize) -> Vec<Range<usize>> {
        let find = |text: &str| -> Vec<Range<usize>> {
            self.regex
                .find_iter(text)
                .map(|found| found.range())
                .filter(|range| !range.is_empty())
                .take(limit)
                .collect()
        };
        if !self.options.relaxed {
            return find(text);
        }
        let skips_spaces = !self.options.regex && !self.options.whole_word;
        let mut folded = String::with_capacity(text.len());
        // For every byte of the folded text, the letter it came from.
        let mut origins: Vec<(usize, usize)> = Vec::with_capacity(text.len());
        let mut previous = 0..0;
        for (start, char) in text.char_indices() {
            let end = start + char.len_utf8();
            // An accent of its own belongs to the letter before it.
            if is_combining_mark(char) {
                let (from, to) = (previous.start, previous.end);
                origins[from..to].iter_mut().for_each(|origin| origin.1 = end);
                continue;
            }
            if skips_spaces && char.is_whitespace() {
                continue;
            }
            let from = folded.len();
            folded.extend(char.nfd().filter(|part| !is_combining_mark(*part)));
            origins.resize(folded.len(), (start, end));
            previous = from..folded.len();
        }
        find(&folded).into_iter().map(|range| origins[range.start].0..origins[range.end - 1].1).collect()
    }
}

/// Without accents.
fn fold(text: &str) -> String {
    text.nfd().filter(|char| !is_combining_mark(*char)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found<'a>(query: &str, options: FindOptions, text: &'a str) -> Vec<&'a str> {
        let pattern = Pattern::new(query, options).unwrap().unwrap();
        pattern.ranges(text, usize::MAX).into_iter().map(|range| &text[range]).collect()
    }

    /// Swift: DocumentSearchTests.testRelaxedMatchingPreservesOriginalUTF16Range
    #[test]
    fn relaxed_matching_ignores_accents_and_spaces() {
        let mut options = FindOptions { relaxed: true, ..FindOptions::default() };
        let text = "📝 Café\t au   lait\nCAFEAULAIT cafe\u{301}aulait";
        assert_eq!(found("cafe au lait", options, text), ["Café\t au   lait", "CAFEAULAIT", "cafe\u{301}aulait"]);
        options.whole_word = true;
        assert_eq!(found("cafe au lait", options, "café au laitier; caféaulait"), ["caféaulait"]);
    }

    /// Swift: DocumentSearchTests.testRegexCaseAndWordOptions
    #[test]
    fn regular_expressions_respect_case_and_words() {
        let options = FindOptions { whole_word: true, match_case: true, regex: true, relaxed: false };
        assert_eq!(found(r"sample\d+", options, "sample12 sample123a Sample2 sample9"), ["sample12", "sample9"]);
        assert!(Pattern::new("[", options).is_err());
    }

    #[test]
    fn plain_words_match_in_any_case() {
        assert_eq!(found("ÜBER.", FindOptions::default(), "Über. überall"), ["Über."]);
        assert!(Pattern::new("", FindOptions::default()).unwrap().is_none());
    }
}
