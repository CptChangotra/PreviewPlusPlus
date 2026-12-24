//! Matches in one text, with a few of the words around them.

use find::Pattern;
use model::{
    document::DocumentKind,
    file::file_name,
    search::{MOST_HITS, Place, SearchHit},
};
use std::ops::Range;

/// How many letters are shown before and after a match.
const BEFORE: usize = 55;
const AFTER: usize = 75;

/// What a text is taken from.
pub struct Source<'a> {
    pub path: &'a str,
    pub kind: DocumentKind,
    /// `None` counts the lines.
    pub place: Option<Place>,
    pub can_copy: bool,
}

pub fn in_name(pattern: &Pattern, path: &str, kind: DocumentKind) -> Option<SearchHit> {
    let name = file_name(path);
    let highlight = pattern.ranges(name, 1).into_iter().next()?;
    Some(SearchHit {
        path: path.to_owned(),
        kind,
        place: None,
        is_name: true,
        snippet: name.to_owned(),
        range: highlight.clone(),
        highlight,
        nth: 0,
        can_copy: true,
    })
}

pub fn in_text(pattern: &Pattern, text: &str, source: &Source) -> Vec<SearchHit> {
    let mut lines = 0;
    let mut counted = 0;
    let hit = |(nth, range): (usize, Range<usize>)| {
        lines += text[counted..range.start].matches('\n').count();
        counted = range.start;
        let place = source.place.or_else(|| source.kind.is_editable_text().then_some(Place::Line(lines)));
        let (snippet, highlight) = snippet(text, &range);
        // The page of a book knows nothing of patterns. It counts the places with the very same words.
        let is_book = source.kind == DocumentKind::Epub;
        let nth = if is_book { text[..range.start].matches(&text[range.clone()]).count() } else { nth };
        let (path, kind, can_copy) = (source.path.to_owned(), source.kind, source.can_copy);
        SearchHit { path, kind, place, is_name: false, snippet, highlight, range, nth, can_copy }
    };
    ranges(pattern, text, source.kind).into_iter().enumerate().map(hit).collect()
}

/// The find bar looks through a PDF line by line. A search has to count the same matches.
fn ranges(pattern: &Pattern, text: &str, kind: DocumentKind) -> Vec<Range<usize>> {
    if kind != DocumentKind::Pdf {
        return pattern.ranges(text, MOST_HITS);
    }
    let mut found = Vec::new();
    let mut start = 0;
    for line in text.split_inclusive('\n') {
        let in_line = pattern.ranges(line.trim_end_matches('\n'), MOST_HITS);
        found.extend(in_line.into_iter().map(|range| range.start + start..range.end + start));
        start += line.len();
    }
    found
}

/// The match with what is around it on its line, and where it is in there.
fn snippet(text: &str, range: &Range<usize>) -> (String, Range<usize>) {
    let line_start = text[..range.start].rfind('\n').map_or(0, |end| end + 1);
    let line_end = text[range.end..].find('\n').map_or(text.len(), |end| range.end + end);
    let before = &text[line_start..range.start];
    let start = before.char_indices().nth_back(BEFORE - 1).map_or(line_start, |(index, _)| line_start + index);
    let after = &text[range.end..line_end];
    let end = after.char_indices().nth(AFTER).map_or(line_end, |(index, _)| range.end + index);
    // Every line break is as long as the space that takes its place.
    let snippet = text[start..end].replace(['\n', '\r'], " ");
    let indent = snippet.len() - snippet.trim_start().len();
    let indent = indent.min(range.start - start);
    let highlight = range.start - start - indent..range.end - start - indent;
    (snippet[indent..].trim_end().to_owned(), highlight)
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::search::FindOptions;

    fn found(query: &str, text: &str, kind: DocumentKind) -> Vec<SearchHit> {
        let pattern = Pattern::new(query, FindOptions::default()).unwrap().unwrap();
        in_text(&pattern, text, &Source { path: "a", kind, place: None, can_copy: true })
    }

    #[test]
    fn matches_know_their_line_and_the_words_around() {
        let hits = found("ring", "# Rings\n\n  A ring ä has\nrings.\n", DocumentKind::Markdown);
        let lines: Vec<_> = hits.iter().map(|hit| hit.place.unwrap()).collect();
        assert_eq!(lines, [Place::Line(0), Place::Line(2), Place::Line(3)]);
        assert_eq!((hits[1].snippet.as_str(), &hits[1].snippet[hits[1].highlight.clone()]), ("A ring ä has", "ring"));
        assert_eq!((hits[1].nth, hits[2].range.clone()), (1, 25..29));
    }

    #[test]
    fn books_count_the_same_words() {
        let hits = found("ring", "Ring ring rings", DocumentKind::Epub);
        assert_eq!(hits.iter().map(|hit| hit.nth).collect::<Vec<_>>(), [0, 0, 1]);
        assert_eq!(hits[0].matched(), "Ring");
    }

    #[test]
    fn long_lines_are_cut_at_whole_letters() {
        let text = format!("{}needle{}", "ü".repeat(200), "é".repeat(200));
        let hit = found("needle", &text, DocumentKind::Text).remove(0);
        assert_eq!(hit.snippet.chars().count(), BEFORE + 6 + AFTER);
        assert_eq!(&hit.snippet[hit.highlight], "needle");
    }

    #[test]
    fn names_are_searched_without_their_folder() {
        let pattern = Pattern::new("ring", FindOptions::default()).unwrap().unwrap();
        assert_eq!(in_name(&pattern, "a/My Rings.md", DocumentKind::Markdown).unwrap().highlight, 3..7);
        assert!(in_name(&pattern, "Rings/a.md", DocumentKind::Markdown).is_none());
    }
}
