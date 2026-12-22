//! Groups loose glyphs into words and lines.
//!
//! PDFs rarely store spaces or line breaks, so both are read from the gaps.

use super::scan::PlacedGlyph;
use model::pdf::{TextLine, Word};

/// Gaps are measured in font sizes.
const WORD_GAP: f64 = 0.17;
/// A gap this wide separates columns or table cells.
const COLUMN_GAP: f64 = 2.5;
const BASELINE_DRIFT: f64 = 0.45;

pub fn lines(glyphs: &[PlacedGlyph]) -> Vec<TextLine> {
    let mut lines: Vec<TextLine> = Vec::new();
    let mut words: Vec<Word> = Vec::new();
    let mut previous: Option<&PlacedGlyph> = None;
    let mut after_space = false;

    for glyph in glyphs {
        if glyph.text.trim().is_empty() {
            after_space = true;
            continue;
        }
        let step = previous.map_or(Step::NewLine, |previous| step(previous, glyph));
        match (step, words.last_mut()) {
            (Step::SameWord, Some(word)) if !after_space => {
                word.text.push_str(&glyph.text);
                word.bounds = word.bounds.union(&glyph.bounds);
            }
            (Step::NewLine, _) => {
                finish(&mut words, &mut lines);
                words.push(Word { text: glyph.text.clone(), bounds: glyph.bounds });
            }
            _ => words.push(Word { text: glyph.text.clone(), bounds: glyph.bounds }),
        }
        previous = Some(glyph);
        after_space = false;
    }
    finish(&mut words, &mut lines);
    lines
}

fn finish(words: &mut Vec<Word>, lines: &mut Vec<TextLine>) {
    if !words.is_empty() {
        lines.push(TextLine { words: std::mem::take(words) });
    }
}

enum Step {
    SameWord,
    NewWord,
    NewLine,
}

fn step(previous: &PlacedGlyph, next: &PlacedGlyph) -> Step {
    let size = previous.size.max(next.size).max(1.0);
    let gap = (next.origin.x - previous.bounds.right()) / size;
    let drift = (next.origin.y - previous.origin.y).abs() / size;
    if drift > BASELINE_DRIFT || !(-1.0..COLUMN_GAP).contains(&gap) {
        Step::NewLine
    } else if gap > WORD_GAP {
        Step::NewWord
    } else {
        Step::SameWord
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::pdf::{Point, Rect};

    fn glyph(text: &str, x: f64, y: f64) -> PlacedGlyph {
        let bounds = Rect { x, y: y - 8.0, width: 5.0, height: 10.0 };
        PlacedGlyph { text: text.into(), origin: Point { x, y }, bounds, size: 10.0 }
    }

    #[test]
    fn gaps_become_words_and_drops_become_lines() {
        let glyphs = [
            glyph("a", 0.0, 10.0),
            glyph("b", 5.0, 10.0),
            glyph("c", 13.0, 10.0),
            glyph("d", 0.0, 24.0),
            glyph("e", 300.0, 24.0),
        ];
        let text: Vec<_> = lines(&glyphs).iter().map(TextLine::text).collect();
        assert_eq!(text, ["ab c", "d", "e"]);
    }

    #[test]
    fn a_stored_space_splits_words_however_narrow() {
        let glyphs = [glyph("a", 0.0, 10.0), glyph(" ", 5.0, 10.0), glyph("b", 5.5, 10.0)];
        assert_eq!(lines(&glyphs)[0].text(), "a b");
    }
}
