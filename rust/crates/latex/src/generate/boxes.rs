//! Shows where something is still missing.

use crate::{Macros, Place, formula_at, knowledge::Type, library::BOX, read};
use std::ops::Range;

/// The note with a box in every empty part of the formula at `cursor`. Only to be looked at:
/// what is saved stays as it is.
pub fn with_boxes(note: &str, cursor: usize) -> Option<String> {
    let empty = empty_places(note, cursor);
    let mut shown = note.to_owned();
    for (range, kind) in empty.iter().rev() {
        let text = if *kind == Type::Words { format!("${BOX}$") } else { BOX.to_owned() };
        shown.replace_range(range.clone(), &text);
    }
    (!empty.is_empty()).then_some(shown)
}

/// What to draw as a box in the text: the empty parts of the formula at `cursor`, with their braces.
pub fn boxes(note: &str, cursor: usize) -> Vec<Range<usize>> {
    let empty = empty_places(note, cursor).into_iter().map(|(range, _)| range);
    let with_braces = |range: Range<usize>| {
        let (before, after) = (&note[..range.start], &note[range.end..]);
        let has_braces = before.ends_with(['{', '[', '$']) && after.starts_with(['}', ']', '$']);
        if has_braces { range.start - 1..range.end + 1 } else { range }
    };
    empty.map(with_braces).filter(|range| !range.is_empty()).collect()
}

/// In the order of the text, and none inside another.
fn empty_places(note: &str, cursor: usize) -> Vec<(Range<usize>, Type)> {
    let formula = formula_at(note, cursor).filter(|formula| formula.is_closed && !formula.content.is_empty());
    let Some(formula) = formula else { return Vec::new() };
    let start = formula.content.start;
    let reading = read(&note[formula.content], &Macros::default());
    let is_shown = |place: &&Place| place.is_blank && matches!(place.kind, Type::Formula | Type::Lines | Type::Words);
    let shown = reading.places.iter().filter(is_shown);
    let mut empty: Vec<_> =
        shown.map(|place| (place.range.start + start..place.range.end + start, place.kind)).collect();
    // The only cell of a table without content takes up the same space as the table.
    empty.dedup_by_key(|(range, _)| range.start);
    empty
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(note: &str, cursor: usize) -> Option<String> {
        with_boxes(note, cursor).map(|shown| shown.replace(BOX, "▢"))
    }

    #[test]
    fn only_the_formula_at_the_cursor_has_boxes() {
        let note = r"$\frac{}{b}$ and $\sqrt{}$";
        assert_eq!(shown(note, 7).as_deref(), Some(r"$\frac{▢}{b}$ and $\sqrt{}$"));
        assert_eq!(shown(note, 14), None);
        assert_eq!(shown(r"$\frac{a}{b}$", 7), None);
    }

    #[test]
    fn tables_and_words_have_boxes_too() {
        assert_eq!(shown(r"$\begin{matrix}  &  \end{matrix}$", 17).unwrap(), r"$\begin{matrix}▢&▢\end{matrix}$");
        assert_eq!(shown(r"$\text{}$", 7).unwrap(), r"$\text{$▢$}$");
    }

    #[test]
    fn boxes_in_the_text_include_the_braces() {
        assert_eq!(boxes(r"a $\frac{}{}$", 8), [8..10, 10..12]);
        assert_eq!(boxes(r"$\left(  \right)$", 7).first(), Some(&(7..9)));
        assert_eq!(boxes(r"$\frac{}{b}$", 13), []);
    }
}
