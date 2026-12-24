//! Selecting text, word by word.
//!
//! The browser's own selection cannot be used, because the text is part of a picture.
//! Whole words are what one highlights anyway, and they make the marks line up exactly.

use model::pdf::{Point, Rect, TextLine};
use std::collections::HashMap;

/// The text of the pages read so far.
pub type Texts = HashMap<usize, Vec<TextLine>>;

/// A word. The order of spots is the reading order.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Spot {
    pub page: usize,
    pub line: usize,
    pub word: usize,
}

/// Everything between two words, in whichever direction it was dragged.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Selection {
    pub anchor: Spot,
    pub focus: Spot,
}

impl Selection {
    /// Dragged on to another word. What was taken at first, a word or a whole line, stays selected.
    pub fn extended_to(self, focus: Spot) -> Self {
        let (first, last) = (self.anchor.min(self.focus), self.anchor.max(self.focus));
        if focus < first { Self { anchor: last, focus } } else { Self { anchor: first, focus: focus.max(last) } }
    }
}

/// The selected part of one page.
#[derive(Clone, Debug, PartialEq)]
pub struct SelectedPage {
    pub page: usize,
    /// One rectangle per line of text.
    pub lines: Vec<Rect>,
    pub text: String,
}

/// The word closest to `point`, no further away than `reach` points.
pub fn nearest(lines: &[TextLine], page: usize, point: Point, reach: f64) -> Option<Spot> {
    let outside = |value: f64, from: f64, to: f64| (from - value).max(value - to).max(0.0);
    let mut best: Option<(f64, Spot)> = None;
    for (line_index, line) in lines.iter().enumerate() {
        for (word_index, word) in line.words.iter().enumerate() {
            let bounds = word.bounds;
            // Going past the end of a line should stay on that line rather than jump to the next.
            let distance =
                outside(point.x, bounds.x, bounds.right()) + 3.0 * outside(point.y, bounds.y, bounds.bottom());
            if distance <= reach && best.is_none_or(|(least, _)| distance < least) {
                best = Some((distance, Spot { page, line: line_index, word: word_index }));
            }
        }
    }
    best.map(|(_, spot)| spot)
}

/// The whole line around a word, for a triple click.
pub fn line_of(texts: &Texts, spot: Spot) -> Selection {
    let words = texts.get(&spot.page).and_then(|lines| lines.get(spot.line)).map_or(1, |line| line.words.len());
    Selection { anchor: Spot { word: 0, ..spot }, focus: Spot { word: words.saturating_sub(1), ..spot } }
}

pub fn selected(texts: &Texts, selection: Selection) -> Vec<SelectedPage> {
    let (from, to) = (selection.anchor.min(selection.focus), selection.anchor.max(selection.focus));
    let on_page = |page: usize| {
        let mut rects = Vec::new();
        let mut parts = Vec::new();
        for (line_index, line) in texts.get(&page)?.iter().enumerate() {
            let is_selected = |word: usize| (from..=to).contains(&Spot { page, line: line_index, word });
            let words = line.words.iter().enumerate().filter(|(index, _)| is_selected(*index)).map(|(_, word)| word);
            let words: Vec<_> = words.collect();
            if let Some((first, rest)) = words.split_first() {
                rects.push(rest.iter().fold(first.bounds, |all, word| all.union(&word.bounds)));
                parts.push(words.iter().map(|word| word.text.as_str()).collect::<Vec<_>>().join(" "));
            }
        }
        (!rects.is_empty()).then(|| SelectedPage { page, lines: rects, text: join_lines(&parts) })
    };
    (from.page..=to.page).filter_map(on_page).collect()
}

/// Lines end where the page does, not where a thought does. Words split across lines are put back together.
fn join_lines(lines: &[String]) -> String {
    let mut text = String::new();
    for line in lines {
        let continues = line.starts_with(char::is_lowercase);
        let is_split = text.ends_with('-') && text.chars().rev().nth(1).is_some_and(char::is_alphabetic);
        if is_split && continues {
            text.pop();
        } else if !text.is_empty() {
            text.push(' ');
        }
        text.push_str(line);
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::pdf::Word;

    /// Words 40 wide and 10 high, with lines 20 apart.
    fn page(lines: &[&str]) -> Vec<TextLine> {
        let word = |line: usize, index: usize, text: &str| Word {
            text: text.into(),
            bounds: Rect { x: 50.0 * index as f64, y: 20.0 * line as f64, width: 40.0, height: 10.0 },
        };
        let line = |(index, text): (usize, &&str)| TextLine {
            words: text.split(' ').enumerate().map(|(i, text)| word(index, i, text)).collect(),
        };
        lines.iter().enumerate().map(line).collect()
    }

    fn spot(page: usize, line: usize, word: usize) -> Spot {
        Spot { page, line, word }
    }

    #[test]
    fn dragging_on_keeps_what_was_taken_first() {
        let line = Selection { anchor: spot(0, 1, 0), focus: spot(0, 1, 4) };
        assert_eq!(line.extended_to(spot(0, 1, 2)), line);
        assert_eq!(line.extended_to(spot(0, 3, 1)), Selection { anchor: spot(0, 1, 0), focus: spot(0, 3, 1) });
        assert_eq!(line.extended_to(spot(0, 0, 2)), Selection { anchor: spot(0, 1, 4), focus: spot(0, 0, 2) });
    }

    #[test]
    fn finds_the_closest_word() {
        let lines = page(&["a b c", "d e f"]);
        assert_eq!(nearest(&lines, 0, Point { x: 60.0, y: 22.0 }, 10.0), Some(spot(0, 1, 1)));
        assert_eq!(nearest(&lines, 0, Point { x: 500.0, y: 5.0 }, 10.0), None);
        assert_eq!(nearest(&lines, 0, Point { x: 500.0, y: 5.0 }, f64::MAX), Some(spot(0, 0, 2)));
    }

    #[test]
    fn selects_across_lines_and_pages_in_either_direction() {
        let texts = Texts::from([(0, page(&["a b c", "d e f"])), (1, page(&["g h"]))]);
        let forward = Selection { anchor: spot(0, 0, 1), focus: spot(1, 0, 0) };
        let found = selected(&texts, forward);
        assert_eq!(found.iter().map(|page| page.text.as_str()).collect::<Vec<_>>(), ["b c d e f", "g"]);
        assert_eq!(found[0].lines[0], Rect { x: 50.0, y: 0.0, width: 90.0, height: 10.0 });
        assert_eq!(selected(&texts, Selection { anchor: forward.focus, focus: forward.anchor }), found);
    }

    #[test]
    fn repairs_words_split_at_the_end_of_a_line() {
        let join = |lines: &[&str]| join_lines(&lines.iter().map(|line| (*line).to_owned()).collect::<Vec<_>>());
        assert_eq!(join(&["the eigen-", "values of A"]), "the eigenvalues of A");
        assert_eq!(join(&["x -", "y"]), "x - y");
        assert_eq!(join(&["Saar-", "Universität"]), "Saar- Universität");
    }
}
