//! Shows where something is still missing.

use crate::{Macros, Place, formula_at, knowledge::Type, read};
use std::ops::Range;

/// What to draw as a box in the text: the empty parts of the formula at `cursor`, with their braces.
pub fn boxes(note: &str, cursor: usize) -> Vec<Range<usize>> {
    let with_braces = |range: Range<usize>| {
        let (before, after) = (&note[..range.start], &note[range.end..]);
        let has_braces = before.ends_with(['{', '[', '$']) && after.starts_with(['}', ']', '$']);
        if has_braces { range.start - 1..range.end + 1 } else { range }
    };
    empty_places(note, cursor).into_iter().map(with_braces).filter(|range| !range.is_empty()).collect()
}

/// In the order of the text, and none inside another.
fn empty_places(note: &str, cursor: usize) -> Vec<Range<usize>> {
    let formula = formula_at(note, cursor).filter(|formula| formula.is_closed && !formula.content.is_empty());
    let Some(formula) = formula else { return Vec::new() };
    let start = formula.content.start;
    let reading = read(&note[formula.content], &Macros::default());
    let is_shown = |place: &&Place| place.is_blank && matches!(place.kind, Type::Formula | Type::Lines | Type::Words);
    let shown = reading.places.iter().filter(is_shown);
    let mut empty: Vec<_> = shown.map(|place| place.range.start + start..place.range.end + start).collect();
    // The only cell of a table without content takes up the same space as the table.
    empty.dedup_by_key(|range| range.start);
    empty
}

#[cfg(test)]
#[expect(clippy::single_range_in_vec_init, reason = "a list with one box is meant")]
mod tests {
    use super::*;

    #[test]
    fn only_the_formula_at_the_cursor_has_boxes() {
        let note = r"$\frac{}{b}$ and $\sqrt{}$";
        assert_eq!(boxes(note, 7), [6..8]);
        assert_eq!(boxes(note, 14), []);
        assert_eq!(boxes(r"$\frac{a}{b}$", 7), []);
    }

    #[test]
    fn tables_and_words_have_boxes_too() {
        assert_eq!(boxes(r"$\begin{matrix}  &  \end{matrix}$", 17), [15..17, 18..20]);
        assert_eq!(boxes(r"$\text{}$", 7), [6..8]);
    }

    #[test]
    fn boxes_include_the_braces() {
        assert_eq!(boxes(r"a $\frac{}{}$", 8), [8..10, 10..12]);
        assert_eq!(boxes(r"$\left(  \right)$", 7).first(), Some(&(7..9)));
    }
}
