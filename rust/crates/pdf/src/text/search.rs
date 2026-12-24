//! Finding text on a page.

use find::Pattern;
use model::pdf::{PageMatch, Rect, TextLine, Word};

/// Every occurrence in `lines`.
pub fn find(lines: &[TextLine], page: usize, pattern: &Pattern) -> Vec<PageMatch> {
    lines.iter().flat_map(|line| find_in_line(line, page, pattern)).collect()
}

fn find_in_line(line: &TextLine, page: usize, pattern: &Pattern) -> Vec<PageMatch> {
    let text = line.text();
    let ranges = pattern.ranges(&text, usize::MAX);
    let characters = |byte: usize| text[..byte].chars().count();
    let found = ranges.into_iter().filter_map(|range| {
        let bounds = bounds_of(&line.words, characters(range.start), characters(range.end))?;
        Some(PageMatch { page, bounds, snippet: text.clone() })
    });
    found.collect()
}

/// The area of characters `from..to`. Characters share a word's width evenly,
/// which is close enough to point the eye at the right spot.
fn bounds_of(words: &[Word], from: usize, to: usize) -> Option<Rect> {
    let mut word_start = 0;
    let mut area: Option<Rect> = None;
    for word in words {
        let length = word.text.chars().count();
        let (first, last) = (from.max(word_start), to.min(word_start + length));
        if first < last {
            let per_char = word.bounds.width / length as f64;
            let part = Rect {
                x: word.bounds.x + per_char * (first - word_start) as f64,
                width: per_char * (last - first) as f64,
                ..word.bounds
            };
            area = Some(area.map_or(part, |area| area.union(&part)));
        }
        word_start += length + 1;
    }
    area
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::search::FindOptions;

    fn line(words: &[&str]) -> TextLine {
        let word = |(index, text): (usize, &&str)| Word {
            text: (*text).into(),
            bounds: Rect { x: index as f64 * 100.0, y: 0.0, width: 80.0, height: 10.0 },
        };
        TextLine { words: words.iter().enumerate().map(word).collect() }
    }

    fn pattern(query: &str) -> Pattern {
        Pattern::new(query, FindOptions::default()).unwrap().unwrap()
    }

    #[test]
    fn matches_across_words_in_any_case() {
        let found = find(&[line(&["Linear", "Algebra"])], 3, &pattern("ar ALG"));
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].page, 3);
        assert!(found[0].bounds.x > 50.0 && found[0].bounds.right() < 140.0);
    }
}
