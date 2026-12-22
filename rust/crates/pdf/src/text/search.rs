//! Finding text on a page.

use model::pdf::{PageMatch, Rect, TextLine, Word};

/// Every occurrence of `query` in `lines`, ignoring case and repeated spaces.
pub fn find(lines: &[TextLine], page: usize, query: &str) -> Vec<PageMatch> {
    let needle: Vec<char> = query.split_whitespace().collect::<Vec<_>>().join(" ").chars().map(fold).collect();
    if needle.is_empty() {
        return Vec::new();
    }
    lines.iter().flat_map(|line| find_in_line(line, page, &needle)).collect()
}

/// One character in, one out, so positions in the folded text are positions in the original.
fn fold(char: char) -> char {
    char.to_lowercase().next().unwrap_or(char)
}

fn find_in_line(line: &TextLine, page: usize, needle: &[char]) -> Vec<PageMatch> {
    let text = line.text();
    let folded: Vec<char> = text.chars().map(fold).collect();
    let mut matches = Vec::new();
    let mut start = 0;
    while start + needle.len() <= folded.len() {
        if folded[start..start + needle.len()] == *needle {
            if let Some(bounds) = bounds_of(&line.words, start, start + needle.len()) {
                matches.push(PageMatch { page, bounds, snippet: text.clone() });
            }
            start += needle.len();
        } else {
            start += 1;
        }
    }
    matches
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

    fn line(words: &[&str]) -> TextLine {
        let word = |(index, text): (usize, &&str)| Word {
            text: (*text).into(),
            bounds: Rect { x: index as f64 * 100.0, y: 0.0, width: 80.0, height: 10.0 },
        };
        TextLine { words: words.iter().enumerate().map(word).collect() }
    }

    #[test]
    fn matches_across_words_in_any_case() {
        let found = find(&[line(&["Linear", "Algebra"])], 3, "ar  ALG");
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].page, 3);
        assert!(found[0].bounds.x > 50.0 && found[0].bounds.right() < 140.0);
    }

    #[test]
    fn an_empty_query_finds_nothing() {
        assert!(find(&[line(&["text"])], 0, "  ").is_empty());
    }
}
